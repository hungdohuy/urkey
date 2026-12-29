#!/usr/bin/env bash
# Values that must never be in the public repository, looked for in everything origin/main does not have yet: the
# changes of each commit, the commit messages and an optional file. Run it before you push `dev`; scripts/release.sh
# runs it too. A message names the kind of value, never the value.
#   scripts/release/private.sh [<file>]
set -euo pipefail
cd "$(dirname "$0")/../.."
die() { printf '✘ %s\n' "$*" >&2; exit 1; }
[[ -f deploy.env ]] || die "no deploy.env, so there is nothing to compare with"
setting() { sed -n "s/^$1=//p" deploy.env | tail -1 | tr -d "\"'"; }

# Each commit by itself: a value that a later commit takes out again is still public in the history.
added=$( (git log -p -m --format= origin/main..HEAD; git diff origin/main HEAD) | grep '^+' || true
  git log --format=%B origin/main..HEAD; [[ -z "${1:-}" ]] || cat "$1")
where="is in your commits or notes (also if a later commit removed it: the history is public)"
for name in CLOUDFLARE_ACCOUNT_ID URKEY_API_ORIGIN URKEY_APP_ORIGIN URKEY_D1_ID; do
  value=$(setting "$name"); value=${value#https://}
  [[ -z "$value" ]] || ! grep -qF -- "$value" <<<"$added" || die "the value of $name (deploy.env) $where"
done
team=$(sed -n 's/^DEVELOPMENT_TEAM = //p' apps/apple/Config/Local.xcconfig 2>/dev/null | head -1 || true)
[[ -z "$team" ]] || ! grep -qF -- "$team" <<<"$added" || die "your Apple team id $where"
email=$(git config user.email || true)
[[ -z "$email" ]] || ! grep -qF -- "$email" <<<"$(sed '/^Co-Authored-By:/d' <<<"$added")" || die "your email address $where"
printf '✔ no private setting in what will be public\n'
