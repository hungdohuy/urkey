#!/usr/bin/env bash
# scripts/release.sh against a made-up repository: the real script and the real files it edits, with stand-ins for the
# builds, the checks, GitHub, Cloudflare and the website. Nothing leaves a temporary folder.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/../.." && pwd -P)
T=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$T"' EXIT
fail() { echo "✘ release.sh: $*" >&2; [[ ! -f "$T/out" ]] || tail -15 "$T/out" >&2; exit 1; }
export GIT_CONFIG_GLOBAL="$T/gitconfig" GIT_CONFIG_NOSYSTEM=1 GIT_TERMINAL_PROMPT=0
git config --global user.name Test; git config --global user.email owner@private.example; git config --global init.defaultBranch main

R="$T/repo" W="$T/world" # W: what the outside world has, and what the stand-ins were asked
mkdir -p "$T/bin" "$W/release" "$W/site" "$R"
for file in scripts/release.sh scripts/release/notes.md Cargo.toml Cargo.lock .nvmrc README.md PROGRESS.md docs/operations/alpha.md \
  apps/web/package.json apps/web/public/install.sh apps/web/src/landing/download.json apps/apple/Config/Base.xcconfig; do
  mkdir -p "$R/$(dirname "$file")"; cp "$ROOT/$file" "$R/$file"
done
mkdir -p "$R/cloud/workers/api"; touch "$R/cloud/workers/api/keep"
printf '/target/\n/deploy.env\n.cloudflare/\n' >"$R/.gitignore"
printf 'CLOUDFLARE_ACCOUNT_ID=acc0unt\nURKEY_API_ORIGIN=https://api.private.example\nURKEY_APP_ORIGIN=https://app.private.example\nURKEY_D1_ID=d1d1d1\n' >"$R/deploy.env"

stub() { printf '#!/usr/bin/env bash\nset -euo pipefail\nW="%s"\n%s\n' "$W" "$2" >"$1"; chmod +x "$1"; }
stub "$T/bin/uname" 'echo Darwin'
stub "$T/bin/node" 'echo v22.99.0'
stub "$T/bin/pnpm" 'exit 0'
stub "$T/bin/caffeinate" 'exit 0'
stub "$T/bin/open" 'exit 0'
stub "$T/bin/cargo" 'v=$(sed -n "s/^version = \"\(.*\)\"/\1/p" Cargo.toml | head -1); echo "# workspace $v" >>Cargo.lock'
stub "$T/bin/gh" 'case "$1 ${2:-}" in
  "auth status") ;;
  "repo view") echo me/urkey ;;
  "release view") [[ -f "$W/release/tag" ]] ;;
  "release create") echo "create $3" >>"$W/calls"; echo "$3" >"$W/release/tag"
    for a in "$@"; do case "$a" in *notes.md) cp "$a" "$W/release/notes" ;; *.dmg | *.gz | *SUMS) cp "$a" "$W/release/" ;; esac; done ;;
  "release download") cp "$W/release/$5" "$7/" ;;
  *) echo "gh $*" >&2; exit 9 ;;
esac'
stub "$T/bin/curl" '[[ "$2" == https://app.private.example/* ]] || exit 1; cat "$W/site/${2##*/}"'
stub "$R/scripts/apple.sh" 'echo "apple $1" >>"$W/calls"; [[ -z "$(git status --porcelain)" && ! -f "$W/fail-build" ]] || exit 1
v=$(sed -n "s/^MARKETING_VERSION = //p" apps/apple/Config/Base.xcconfig); mkdir -p target/release-mac; echo "app $v $(git rev-parse HEAD) $RANDOM" >"target/release-mac/UrKey-$v.dmg"'
stub "$R/scripts/release/cli.sh" 'echo "cli $1" >>"$W/calls"; sleep 0.3; mkdir -p target/release-cli; echo "urk $1 $(git rev-parse "$1")" >"target/release-cli/urk-${1#v}-macos.tar.gz"
sed -i.bak "s/^VERSION=.*/VERSION=${1#v}/" apps/web/public/install.sh; rm apps/web/public/install.sh.bak'
stub "$R/scripts/release/try.sh" 'echo try >>"$W/calls"; [[ -f "$1" && -f "$2" ]]'
stub "$R/scripts/dev.sh" 'echo "$1" >>"$W/calls"; [[ ! -f "$W/fail-check" ]]'
stub "$R/scripts/deploy.sh" 'echo "deploy $1" >>"$W/calls"; [[ ! -f "$W/fail-deploy" ]] || exit 1
o=apps/web/.cloudflare/output/v1/workers/default/assets; mkdir -p $o; echo "{\"hash\":\"$RANDOM\"}" >$o/release.json; cp $o/release.json apps/web/public/install.sh "$W/site/"'
git init -q --bare "$T/github.git"
cd "$R"
git init -q; git add -A; git commit -q -m "Start"; git remote add origin "$T/github.git"; git push -q origin main

old=$(sed -n 's/^version = "\(.*\)"/\1/p' Cargo.toml | head -1)
new="${old%.*}.$((${old##*.} + 1))"
printf -- '- A new thing.\n' >"$T/news"
release() { # release <answer> <arguments...>
  local answer=$1; shift
  : >"$W/calls"
  printf '%s\n' "$answer" | env PATH="$T/bin:$PATH" URKEY_RELEASE_PAUSE=0.1 scripts/release.sh "$@" >"$T/out" 2>&1
}
refuses() { # refuses <words> <answer> <arguments...>: stops with these words and makes nothing public
  local words=$1 before after; shift
  before=$(git ls-remote origin; ls "$W/release" "$W/site")
  ! release "$@" || fail "did not stop: $words"
  grep -qF -- "$words" "$T/out" || fail "stopped without saying: $words"
  after=$(git ls-remote origin; ls "$W/release" "$W/site")
  [[ "$before" == "$after" ]] || fail "something became public: $words"
}
called() { grep -c "^$1" "$W/calls" || true; }

# What must stop it at once
refuses "a version looks like" yes "v$new"
refuses "is older than" yes 0.0.1 --notes "$T/news"
echo x >>README.md; refuses "commit your changes first" yes "$new" --notes "$T/news"; git checkout -q README.md
[[ "$(git rev-list --count HEAD)" == 1 && -z "$(git tag)" ]] || fail "a refused run left something behind"

# A failed build leaves a clean folder
touch "$W/fail-build"; refuses "a build failed" yes "$new" --notes "$T/news"; rm "$W/fail-build"
[[ -z "$(git status --porcelain)" ]] || fail "a failed build left changes"

# Rehearsal: everything is ready, nothing is public
release "" "$new" --rehearse --notes "$T/news" || fail "the rehearsal failed"
[[ -z "$(git status --porcelain)" && "$(git ls-remote origin | wc -l | tr -d ' ')" == 2 && ! -e "$W/release/tag" ]] || fail "the rehearsal was not private"
dmg="target/release-mac/UrKey-$new.dmg"
app_sum=$(shasum -a 256 "$dmg" | cut -d ' ' -f 1)
grep -qx "APP_SHA256=$app_sum" apps/web/public/install.sh || fail "install.sh has the wrong checksum of the app"
grep -qx "URK_SHA256=$(shasum -a 256 "target/release-cli/urk-$new-macos.tar.gz" | cut -d ' ' -f 1)" apps/web/public/install.sh || fail "install.sh has the wrong checksum of urk"
grep -q "\"sha256\": \"$app_sum\"" apps/web/src/landing/download.json || fail "download.json has the wrong checksum"
for file in Cargo.toml apps/web/package.json apps/apple/Config/Base.xcconfig docs/operations/alpha.md README.md apps/web/src/landing/download.json; do
  grep -qF "$new" "$file" || fail "$file does not have the new version"
  ! grep -qE "(^|[^0-9.])${old//./\\.}([^0-9]|$)" "$file" || fail "$file still has the old version"
done
grep -q "^| Version | \`$new\`.*\`v$new\` |" PROGRESS.md || fail "PROGRESS.md has the wrong version"

# The answer is not yes: still private, and nothing was built or checked twice
refuses "Nothing is public" no "$new"
[[ "$(called apple)$(called cli)$(called check)" == 000 ]] || fail "finished steps ran again"

# A new commit makes the old downloads and checks worthless; a failed check stops it
echo fix >fix; git add fix; git commit -q -m "A fix"; fix=$(git rev-parse HEAD)
touch "$W/fail-check"; refuses "a check failed" yes "$new"; rm "$W/fail-check"
[[ "$(called apple)" == 1 && "$(git rev-parse "v$new")" == "$fix" ]] || fail "the downloads were not built again from the fix"

# Private values stop it, and are not printed
echo "see app.private.example" >note; git add note; git commit -q -m "A note"
refuses "the value of URKEY_APP_ORIGIN" yes "$new"
! grep -q "private.example" "$T/out" || fail "the private value was printed"
git rm -q note; git commit -q -m "No note"

# Publishing that stops halfway is finished by the next run, with the same files
touch "$W/fail-deploy"; ! release yes "$new" || fail "a failed deployment was not noticed"; rm "$W/fail-deploy"
grep -q "the website was not deployed" "$T/out" || fail "it does not say what is missing"
first=$(git ls-remote origin "refs/tags/v$new"); [[ -n "$first" ]] || fail "the tag was not pushed"
release yes "$new" || fail "the second run did not finish"
[[ "$(called apple)$(called create)$(called deploy)" == 001 ]] || fail "the second run did more than was left"
[[ "$first" == "$(git ls-remote origin "refs/tags/v$new")" && "$(git ls-remote origin main | cut -f 1)" == "$(git rev-parse HEAD)" ]] || fail "the wrong code is public"
cmp -s "$dmg" "$W/release/UrKey-$new.dmg" || fail "another DMG is public"
grep -q "A new thing" "$W/release/notes" && grep -q "$app_sum\|$(shasum -a 256 "$dmg" | cut -d ' ' -f 1)" "$W/release/notes" || fail "the release notes are incomplete"
! grep -q '{{' "$W/release/notes" || fail "the release notes have an empty place"
[[ "$(grep -c "— Version $new, " PROGRESS.md)" == 1 ]] || fail "PROGRESS.md names the release more than once"
[[ -z "$(git status --porcelain)" ]] || fail "changes were left behind"

# A published version cannot be made again
rm -r "target/release/$new"
refuses "is already on GitHub" yes "$new" --notes "$T/news"
echo "✔ release.sh"
