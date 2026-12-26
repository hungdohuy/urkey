#!/usr/bin/env bash
# Deploys urkey to the owner's Cloudflare account (docs/operations/deploy.md). Owner only.
#
#   scripts/deploy.sh check                 build both Workers and run deploy dry runs; changes nothing
#   scripts/deploy.sh migrate               apply new D1 migrations
#   scripts/deploy.sh api [--first]         deploy the API; --first also creates PRELOGIN_SECRET
#   scripts/deploy.sh app                   build the web app for the API origin and deploy it
#   scripts/deploy.sh admin user add <email>   invite a user (also list, reissue, cancel)
#   scripts/deploy.sh admin code add --count 5 [--accounts N]   codes for any email, each for N accounts (also list, cancel <id>)
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
API="$ROOT/cloud/workers/api" WEB="$ROOT/apps/web"
die() { echo "✘ $*" >&2; exit 1; }

[[ -f "$ROOT/deploy.env" ]] || die "no deploy.env (copy deploy.env.example)"
set -a; . "$ROOT/deploy.env"; set +a
for v in CLOUDFLARE_ACCOUNT_ID URKEY_API_ORIGIN URKEY_APP_ORIGIN URKEY_D1_ID; do
  [[ -n "${!v:-}" ]] || die "$v is empty in deploy.env"
done
for o in "$URKEY_API_ORIGIN" "$URKEY_APP_ORIGIN"; do
  [[ "$o" =~ ^https://[a-z0-9.-]+$ ]] || die "not a bare https origin: $o"
done
export CF_SEND_TELEMETRY=false VITE_API_ORIGIN="$URKEY_API_ORIGIN"
cf() { pnpm -s exec cf "$@"; }

case "${1:-}" in
  check)
    (cd "$API" && cf deploy --dry-run)
    (cd "$ROOT" && pnpm wasm >/dev/null && cd "$WEB" && cf deploy --dry-run)
    ;;
  migrate) (cd "$API" && cf d1 migrations apply "$URKEY_D1_ID") ;;
  api)
    cd "$API"
    if [[ "${2:-}" == --first ]]; then
      # Made here, uploaded with the Worker, never printed. A later deploy keeps it: replacing it would
      # change the fake answers for unknown emails (T-11).
      umask 077
      secrets=$(mktemp -t urkey-deploy)
      trap 'rm -f "$secrets"' EXIT
      node -e 'process.stdout.write(JSON.stringify({PRELOGIN_SECRET:require("crypto").randomBytes(32).toString("hex")}))' >"$secrets"
      cf deploy --secrets-file "$secrets"
    else
      cf deploy
    fi
    ;;
  app)
    (cd "$ROOT" && pnpm wasm)
    cd "$WEB" && cf deploy
    grep -q "connect-src 'self' $URKEY_API_ORIGIN" .cloudflare/output/v1/workers/default/assets/_headers \
      || die "the deployed app does not point to $URKEY_API_ORIGIN"
    echo "release: $(cat .cloudflare/output/v1/workers/default/assets/release.json)"
    ;;
  admin) shift; cd "$API" && pnpm -s admin "$@" --cloudflare "$URKEY_D1_ID" ;;
  *) sed -n '2,10p' "$0" | sed 's/^# \{0,1\}//'; exit 1 ;;
esac
