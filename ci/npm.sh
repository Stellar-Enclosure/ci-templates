#!/bin/sh
set -efu
umask 077
cd "$CI_PROJECT_DIR"
: "${CNPL_NEXUS_USERNAME:?}" "${CNPL_NEXUS_PASSWORD:?}" "${INTERNAL_CA_CRT:?}"
test -r "$INTERNAL_CA_CRT"

work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
export NPM_CONFIG_USERCONFIG="$work/npmrc" NPM_CONFIG_CACHE="$work/cache"
export NPM_CONFIG_CAFILE="$INTERNAL_CA_CRT" NODE_EXTRA_CA_CERTS="$INTERNAL_CA_CRT"
export NPM_CONFIG_STRICT_SSL=true NPM_CONFIG_REPLACE_REGISTRY_HOST=always
export NPM_CONFIG_UPDATE_NOTIFIER=false
base=https://nexus.svc.internal.egon.top/repository
auth=$(printf '%s:%s' "$CNPL_NEXUS_USERNAME" "$CNPL_NEXUS_PASSWORD" | base64 | tr -d '\n')
printf 'registry=%s/npm-public/\nstrict-ssl=true\n//nexus.svc.internal.egon.top/repository/npm-public/:_auth=%s\n' "$base" "$auth" > "$NPM_CONFIG_USERCONFIG"
unset auth

# npm rewrites npmjs lock URLs to the configured registry. Reject other remote origins.
node --input-type=commonjs <<'NODE'
const lock = require('./package-lock.json');
for (const pkg of Object.values(lock.packages || {})) {
  if (pkg.link || !pkg.resolved) continue;
  let url;
  try { url = new URL(pkg.resolved); }
  catch { throw new Error('package-lock.json has an unsupported dependency source'); }
  if (url.protocol !== 'https:' || url.username || url.password ||
      !(url.hostname === 'registry.npmjs.org' ||
        (url.hostname === 'nexus.svc.internal.egon.top' && url.pathname.startsWith('/repository/npm-public/')))) {
    throw new Error('package-lock.json has an unsupported dependency source');
  }
}
NODE

npm ci --ignore-scripts --no-audit --no-fund --registry "$base/npm-public/"
case "$1" in
  spa)
    npm run build
    test -d dist
    if [ "${STELLAR_REQUIRE_PERMISSION_BUILD:-false}" = true ]; then
      node -e 'const x=require("./dist/permission-build.json"); if (!x || typeof x !== "object" || Array.isArray(x) || !Object.keys(x).length) process.exit(1)'
    fi
    ;;
  library)
    : "${NEXUS_PUBLISHER_USER:?}" "${NEXUS_PUBLISHER_PASSWORD:?}"
    npm test
    auth=$(printf '%s:%s' "$NEXUS_PUBLISHER_USER" "$NEXUS_PUBLISHER_PASSWORD" | base64 | tr -d '\n')
    printf '//nexus.svc.internal.egon.top/repository/npm-hosted/:_auth=%s\n' "$auth" >> "$NPM_CONFIG_USERCONFIG"
    unset auth
    if [ -n "${STELLAR_NPM_PUBLISH_WORKSPACES:-}" ]; then
      for pkg in $STELLAR_NPM_PUBLISH_WORKSPACES; do
        npm publish --workspace="$pkg" --registry "$base/npm-hosted/" --access restricted
      done
    else
      npm publish --registry "$base/npm-hosted/" --access restricted
    fi
    ;;
  *) exit 2 ;;
esac
