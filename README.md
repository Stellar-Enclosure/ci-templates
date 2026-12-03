# Stellar Enclosure CI templates

Include one template from this private project in each consumer pipeline. Pin the include ref and `STELLAR_CI_TEMPLATE_REF` to the same reviewed commit to fetch the matching helper files through a group-scoped job token allowlist. With no explicit helper ref, jobs fetch `main`.

| Template | Consumer inputs |
|---|---|
| `templates/java-service.yml` | `STELLAR_IMAGE`, exact `STELLAR_JAR_PATH`; optional `STELLAR_MAVEN_POM`, `STELLAR_MAVEN_MODULES` (Maven selectors defined by the owning reactor), `STELLAR_MAVEN_SKIP_TESTS` |
| `templates/spa-web.yml` | `STELLAR_IMAGE`; optional `STELLAR_NGINX_CONFIG`, `STELLAR_REQUIRE_PERMISSION_BUILD=true` |
| `templates/maven-library.yml` | Optional `STELLAR_MAVEN_POM`, `STELLAR_MAVEN_MODULES`, `STELLAR_MAVEN_NON_RECURSIVE=true`; the selected POMs must allow Maven deploy and use the internal publishing path |
| `templates/npm-library.yml` | `STELLAR_NPM_PUBLISH_WORKSPACES` as a space-separated list in dependency order for workspaces |

The service and SPA templates accept `STELLAR_DOCKERFILE` (default `Dockerfile`). The BuildKit context contains only `app.jar` for Java or `dist/` and `nginx/default.conf` for SPA. The single `FROM` must use the Stage 11 Temurin or Nginx digest declared in `ci/build-push-image.sh`. Build steps accept artifact `COPY` and image metadata directives. Use single-line instructions. The image job emits the registry digest in `image-metadata.json` and the full immutable reference in `image-reference.txt`.

Set `STELLAR_GENERATE_WORKER_PROBE=true` for a Java image that uses `WorkerProcessProbe`. The Maven job generates an executable `probe` alongside the JAR, and the image job adds it to the build context for `COPY --chown=10001:10001 probe /opt/stellar/probe`.

Set `STELLAR_BACKEND_SEAL=true` on a protected pipeline to seal an Admin from Nexus-resolved dependencies. The selected Admin runs `permission-producer` through Maven `verify` and retains the FULL manifest and receipt alongside the executable JAR. The image includes the commit, build identity, JAR digest, and manifest digest labels. `STELLAR_PERMISSION_BUILD_ID` defaults to `gitlab-$CI_PIPELINE_ID`. Set `STELLAR_PERMISSION_STARTER_PATH` for Tianshu when the producer aggregates the prepublished Starter's permission input with the same commit and build identity.

Jobs run on protected `main` and `dev` with the `stage11-release` Runner. Library templates publish selected versions to Nexus through their protected pipeline, so include them in repositories intended for automatic publication. Projects must prepare any package-specific permission fixtures in their own CI before invoking the SDK publication job. Existing Release and npm versions are immutable.
