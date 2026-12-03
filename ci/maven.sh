#!/usr/bin/env bash
set -euo pipefail
umask 077
cd "$CI_PROJECT_DIR"
: "${CNPL_NEXUS_USERNAME:?}" "${CNPL_NEXUS_PASSWORD:?}" "${INTERNAL_CA_CRT:?}"
test -r "$INTERNAL_CA_CRT"

work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
keytool -importcert -noprompt -alias cnpl-root -file "$INTERNAL_CA_CRT" \
  -keystore "$work/cnpl.p12" -storetype PKCS12 -storepass changeit >/dev/null
export MAVEN_OPTS="-Djavax.net.ssl.trustStore=$work/cnpl.p12 -Djavax.net.ssl.trustStoreType=PKCS12 -Djavax.net.ssl.trustStorePassword=changeit"

mode=$1
seal=${STELLAR_BACKEND_SEAL:-false}
args=(-B --no-transfer-progress --settings "$CI_PROJECT_DIR/.stellar-ci/nexus-maven.xml"
      "-Dmaven.repo.local=$work/repository" -f "${STELLAR_MAVEN_POM:-pom.xml}")
if [[ -n "${STELLAR_MAVEN_MODULES:-}" ]]; then
  args+=(-pl "$STELLAR_MAVEN_MODULES")
  if [[ "$mode" == java && "$seal" != true ]]; then
    args+=(-am)
  fi
fi
if [[ "${STELLAR_MAVEN_NON_RECURSIVE:-false}" == true ]]; then
  [[ -z "${STELLAR_MAVEN_MODULES:-}" ]]
  args+=(-N)
fi
if [[ "${STELLAR_MAVEN_SKIP_TESTS:-false}" == true ]]; then
  args+=(-DskipTests)
fi

case "$mode" in
  java)
    : "${STELLAR_JAR_PATH:?Set an exact path to the executable JAR, relative to the checkout}"
    phase=package
    if [[ "$seal" == true ]]; then
      test "$CI_COMMIT_REF_PROTECTED" = true
      [[ "${STELLAR_MAVEN_MODULES:-}" =~ ^:stellar-enclosure-[a-z0-9-]+-admin$ ]]
      [[ "$CI_COMMIT_SHA" =~ ^[a-f0-9]{40}$ ]]
      build_id=${STELLAR_PERMISSION_BUILD_ID:-gitlab-$CI_PIPELINE_ID}
      [[ "$build_id" =~ ^[A-Za-z0-9._-]{1,100}$ ]]
      if [[ -n "${STELLAR_PERMISSION_STARTER_PATH:-}" ]]; then
        [[ "$STELLAR_PERMISSION_STARTER_PATH" =~ ^top/egon/stellar-enclosure-tianshu-starter/[0-9.]+/stellar-enclosure-tianshu-starter-[0-9.]+\.jar$ ]]
        args+=("-Dpermission.tianshuStarterArtifact=$work/repository/$STELLAR_PERMISSION_STARTER_PATH")
      fi
      args+=(-Ppermission-producer "-Dpermission.commit=$CI_COMMIT_SHA" "-Dpermission.buildId=$build_id")
      phase=verify
    fi
    mvn "${args[@]}" clean "$phase"
    test -s "$STELLAR_JAR_PATH"
    mkdir -p .stellar-build
    cp -- "$STELLAR_JAR_PATH" .stellar-build/app.jar
    if [[ "$seal" == true ]]; then
      receipt_dir=$(dirname -- "$STELLAR_JAR_PATH")/permissions
      for receipt in artifact-evidence.json manifest-v1.json; do
        test -s "$receipt_dir/$receipt"
        cp -- "$receipt_dir/$receipt" ".stellar-build/$receipt"
      done
    fi
    if [[ "${STELLAR_GENERATE_WORKER_PROBE:-false}" == true ]]; then
      java -Dloader.main=top.egon.cola.component.common.id.probe.WorkerProcessProbe \
        -cp .stellar-build/app.jar org.springframework.boot.loader.launch.PropertiesLauncher write-script > .stellar-build/probe
      test -s .stellar-build/probe
      chmod 0555 .stellar-build/probe
    fi
    ;;
  library)
    : "${NEXUS_PUBLISHER_USER:?}" "${NEXUS_PUBLISHER_PASSWORD:?}"
    base=https://nexus.svc.internal.egon.top/repository
    mvn "${args[@]}" -Pnexus-internal -Dgpg.skip=true -DskipPublishing=true \
      -Dmaven.deploy.skip=false -DdeployAtEnd=true \
      "-DaltReleaseDeploymentRepository=nexus-releases::$base/maven-releases/" \
      "-DaltSnapshotDeploymentRepository=nexus-snapshots::$base/maven-snapshots/" \
      clean deploy | tee "$work/deploy.log"
    if grep -q 'Skipping artifact deployment' "$work/deploy.log"; then
      printf '%s\n' 'Maven skipped deployment for a selected module' >&2
      exit 1
    fi
    grep -Eq 'Using alternate deployment repository nexus-(releases|snapshots)::' "$work/deploy.log"
    ;;
  *) exit 2 ;;
esac
