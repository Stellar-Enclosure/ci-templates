#!/bin/sh
set -eu
umask 077

cd "$CI_PROJECT_DIR"
: "${HARBOR_REGISTRY:?}" "${HARBOR_PROJECT:?}" "${HARBOR_USER:?}" "${HARBOR_PASSWORD:?}"
: "${INTERNAL_CA_CRT:?}" "${STELLAR_IMAGE:?}"
test "$HARBOR_REGISTRY" = harbor.k8s.internal.egon.top
printf '%s\n' "$HARBOR_PROJECT" | grep -Eq '^stellar-(ziwei|tianshi|taiwei|shared|enclosure)$'
test "$CI_COMMIT_REF_PROTECTED" = true
test "$(id -u)" -eq 1000
test ! -e /var/run/secrets/kubernetes.io/serviceaccount/token
test -r "$INTERNAL_CA_CRT"
printf '%s\n' "$STELLAR_IMAGE" | grep -Eq '^[a-z0-9]+([._-][a-z0-9]+)*$'
printf '%s\n' "$CI_COMMIT_SHORT_SHA" | grep -Eq '^[a-f0-9]{8}$'
printf '%s\n' "$CI_PIPELINE_IID" | grep -Eq '^[0-9]+$'

work=$(mktemp -d)
export DOCKER_CONFIG="$work/docker"
export XDG_RUNTIME_DIR="$work/run" XDG_CONFIG_HOME="$work/config" XDG_DATA_HOME="$work/data"
mkdir -p "$DOCKER_CONFIG" "$XDG_RUNTIME_DIR" "$XDG_CONFIG_HOME/buildkit" "$XDG_DATA_HOME" "$work/context"
cleanup() {
  status=$?
  trap - EXIT
  # BuildKit creates token seed files alongside config.json in this private directory.
  # The runner Pod reclaims RootlessKit state outside of the Docker config.
  if ! rm -rf -- "$DOCKER_CONFIG"; then
    printf '%s\n' 'Could not remove the temporary Docker config' >&2
    status=1
  fi
  exit "$status"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

case "$1" in
  java)
    base="$HARBOR_REGISTRY/stage11-platform/temurin-jre@sha256:334f294a3edd3fc7c2a7b12ed0f4b3f43c2e9bd39de2867996b4ae6a652721bf"
    test -s .stellar-build/app.jar
    cp .stellar-build/app.jar "$work/context/app.jar"
    if [ "${STELLAR_GENERATE_WORKER_PROBE:-false}" = true ]; then
      test -s .stellar-build/probe
      cp .stellar-build/probe "$work/context/probe"
      chmod 0555 "$work/context/probe"
    fi
    ;;
  spa)
    base="$HARBOR_REGISTRY/stage11-platform/nginx-unprivileged@sha256:1e31c2253d7f0ff6f02ebc801a2c9d9b7dc5ecb8046816d59e25dc822e9cf0f7"
    test -d dist
    mkdir "$work/context/nginx"
    cp -R dist "$work/context/dist"
    cp "${STELLAR_NGINX_CONFIG:-nginx/default.conf}" "$work/context/nginx/default.conf"
    ;;
  *) exit 2 ;;
esac

dockerfile=${STELLAR_DOCKERFILE:-Dockerfile}
# Keep this Dockerfile to a single locked FROM, artifact COPY and image metadata.
awk -v base="$base" '
  tolower($0) ~ /^[[:space:]]*#[[:space:]]*(syntax|escape)[[:space:]]*=/ { exit 1 }
  /^[[:space:]]*($|#)/ { next }
  /\\[[:space:]]*$/ { exit 1 }
  {
    key=toupper($1)
    if (key=="FROM") { if (NF!=2 || $2!=base || ++from!=1) exit 1; next }
    if (!from) exit 1
    if (key=="COPY") { if ($0 ~ /--from|<</) exit 1; ++copy; next }
    if (key !~ /^(LABEL|WORKDIR|ENV|USER|ENTRYPOINT|CMD|EXPOSE|HEALTHCHECK|STOPSIGNAL)$/) exit 1
  }
  END { if (from!=1 || !copy) exit 1 }
' "$dockerfile"
cp "$dockerfile" "$work/context/Dockerfile"
if [ "$1" = java ] && [ "${STELLAR_BACKEND_SEAL:-false}" = true ]; then
    printf '%s\n' "$CI_COMMIT_SHA" | grep -Eq '^[a-f0-9]{40}$'
    build_id=${STELLAR_PERMISSION_BUILD_ID:-gitlab-$CI_PIPELINE_ID}
    printf '%s\n' "$build_id" | grep -Eq '^[A-Za-z0-9._-]{1,100}$'
    test -s .stellar-build/artifact-evidence.json
    test -s .stellar-build/manifest-v1.json
    jar_digest=$(sha256sum .stellar-build/app.jar | cut -d ' ' -f 1)
    manifest_digest=$(sha256sum .stellar-build/manifest-v1.json | cut -d ' ' -f 1)
    for value in "$CI_COMMIT_SHA" "$build_id" "$jar_digest" "$manifest_digest"; do
        grep -Fq "\"$value\"" .stellar-build/artifact-evidence.json
    done
    printf '\nLABEL org.opencontainers.image.revision="%s" top.egon.stellar.build-id="%s" top.egon.stellar.jar.sha256="%s" top.egon.stellar.permission-manifest.sha256="%s"\n' \
        "$CI_COMMIT_SHA" "$build_id" "$jar_digest" "$manifest_digest" >> "$work/context/Dockerfile"
fi

auth=$(printf '%s:%s' "$HARBOR_USER" "$HARBOR_PASSWORD" | base64 | tr -d '\n')
printf '{"auths":{"%s":{"auth":"%s"}}}\n' "$HARBOR_REGISTRY" "$auth" > "$DOCKER_CONFIG/config.json"
unset auth
export SSL_CERT_FILE="$INTERNAL_CA_CRT"
cat > "$XDG_CONFIG_HOME/buildkit/buildkitd.toml" <<EOF
[registry."$HARBOR_REGISTRY"]
  ca = ["$INTERNAL_CA_CRT"]
EOF
export BUILDKITD_FLAGS="--oci-worker-no-process-sandbox --oci-worker-snapshotter=native --config $XDG_CONFIG_HOME/buildkit/buildkitd.toml"

repository="$HARBOR_REGISTRY/$HARBOR_PROJECT/$STELLAR_IMAGE"
tag="$CI_COMMIT_SHORT_SHA-$CI_PIPELINE_IID"
buildctl-daemonless.sh build \
  --frontend dockerfile.v0 \
  --local "context=$work/context" --local "dockerfile=$work/context" \
  --source-policy-file "$CI_PROJECT_DIR/.stellar-ci/buildkit-source-policy.json" \
  --output "type=image,name=$repository:$tag,push=true" \
  --metadata-file "$work/image-metadata.json"
digest=$(sed -n 's/.*"containerimage\.digest"[[:space:]]*:[[:space:]]*"\(sha256:[a-f0-9]*\)".*/\1/p' "$work/image-metadata.json")
printf '%s\n' "$digest" | grep -Eq '^sha256:[a-f0-9]{64}$'
cp "$work/image-metadata.json" image-metadata.json
printf '%s@%s\n' "$repository" "$digest" > image-reference.txt
