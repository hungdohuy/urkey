#!/usr/bin/env bash
# Releases a new version of UrKey: the Mac app (DMG), `urk` and the website. Owner only (docs/operations/release.md).
#
#   scripts/release.sh <version>       e.g. 0.1.5: build and check everything, show a summary, publish after you type "yes"
#     --rehearse                       stop after the summary; nothing leaves this Mac
#     --notes <file>                   what is new, as a Markdown list (without it, the script opens a draft for you)
#     --full                           also run the native tests: scripts/apple.sh test (several minutes more)
#     --unsigned                       commit without a signature, if your signing key is not available
#
# Work is done on `dev` and comes to `main` through a pull request; run this on `main`, after the merge. The only commits
# made on `main` itself are the two of this script: the version, and the downloads of the website.
# Before "yes" it only makes these commits and a tag on this Mac. If something fails, bring the fix to `main` the same way
# and run the same command again: finished steps are kept if they still fit the code. That also works when publishing
# stopped halfway. "yes" pushes main and the tag, takes `dev` along, publishes the GitHub release and deploys the website.
# The API is never deployed here.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd -P)"
cd "$ROOT"
SITE_FILES=(apps/web/public/install.sh apps/web/src/landing/download.json README.md PROGRESS.md)

say() { printf '%s\n' "$*"; }
step() { printf '\n== %s\n' "$*"; }
ok() { printf '✔ %s\n' "$*"; }
die() { printf '✘ %s\n' "$*" >&2; exit 1; }
sha() { shasum -a 256 "$1" | cut -d ' ' -f 1; }
bytes() { wc -c <"$1" | tr -d ' '; }
setting() { sed -n "s/^$1=//p" deploy.env | tail -1 | tr -d "\"'"; }

version="" rehearse="" notes="" full="" sign=()
while [[ $# -gt 0 ]]; do
  case "$1" in
    --rehearse) rehearse=1 ;;
    --full) full=1 ;;
    --unsigned) sign=(-c commit.gpgsign=false) ;;
    --notes) [[ -f "${2:-}" ]] || die "--notes needs a file"; notes=$2; shift ;;
    -h | --help) sed -n '2,16p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    -*) die "unknown option $1 (see --help)" ;;
    *) [[ -z "$version" ]] || die "one version only"; version=$1 ;;
  esac
  shift
done
[[ -n "$version" ]] || { sed -n '2,16p' "$0" | sed 's/^# \{0,1\}//'; exit 1; }
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "a version looks like 0.1.5, not \"$version\""

tag="v$version"
work="target/release/$version" # git-ignored: notes, logs and what was built from which commit
dmg="target/release-mac/UrKey-$version.dmg"
tgz="target/release-cli/urk-$version-macos.tar.gz"

# --- checks that cost nothing ------------------------------------------------------------------------------------------
# The Node version of .nvmrc, without asking you to run `nvm use`.
if [[ "$(node --version 2>/dev/null || true)" != "v$(cat .nvmrc)."* ]]; then
  for d in $(ls -d "${NVM_DIR:-$HOME/.nvm}"/versions/node/v"$(cat .nvmrc)".* 2>/dev/null | sort -V); do node_dir=$d; done
  [[ -z "${node_dir:-}" ]] || export PATH="$node_dir/bin:$PATH"
fi

step "Before we start"
[[ "$(uname)" == Darwin ]] || die "this needs macOS"
for tool in git gh node pnpm cargo python3 curl; do command -v "$tool" >/dev/null || die "$tool is missing"; done
[[ -f deploy.env ]] || die "no deploy.env (copy deploy.env.example)"
site=$(setting URKEY_APP_ORIGIN)
[[ "$site" =~ ^https://[a-z0-9.-]+$ ]] || die "URKEY_APP_ORIGIN in deploy.env is not a bare https address"
[[ "$(git branch --show-current)" == main ]] || die "merge dev into main with a pull request, then: git switch main"
[[ -z "$(git status --porcelain)" ]] || die "commit your changes first (git status shows them)"
git fetch -q origin </dev/null || die "GitHub did not answer. Is UrKey unlocked, so that your SSH key works?"
other=$(git log --format='%h %s' origin/main..HEAD | grep -vE '^[0-9a-f]+ (Version|Landing page and installer: release) [0-9]+\.[0-9]+\.[0-9]+$' || true)
[[ -z "$other" ]] || { say "$other"; die "these commits did not come to main through a pull request. Move them to dev first"; }
if ! git merge-base --is-ancestor origin/main HEAD; then
  # Something was merged since. Commits of an earlier run that are not public are dropped here and made again below.
  git reset -q --keep origin/main; ok "main is now what is on GitHub"
fi
gh auth status >/dev/null 2>&1 || die "sign in to GitHub first: gh auth login"
(cd cloud/workers/api && CF_SEND_TELEMETRY=false pnpm -s exec cf auth whoami </dev/null >/dev/null 2>&1) \
  || die "sign in to Cloudflare first: pnpm --filter api exec cf auth login"
[[ ! -e "/Volumes/UrKey $version" ]] || die "eject \"UrKey $version\" in Finder first"

current=$(sed -n 's/^version = "\(.*\)"/\1/p' Cargo.toml | head -1)
[[ "$(printf '%s\n%s\n' "$current" "$version" | sort -V | tail -1)" == "$version" ]] || die "$version is older than $current"
built="" app_sum="" urk_sum="" checked=""
[[ ! -f "$work/state" ]] || . "$work/state"
save() { printf 'built=%s\napp_sum=%s\nurk_sum=%s\nchecked=%s\n' "$built" "$app_sum" "$urk_sum" "$checked" >"$work/state"; }
# files_ok: both downloads are here, and are the ones made from `built`
files_ok() { [[ -n "$built" && -f "$dmg" && -f "$tgz" && "$(sha "$dmg")" == "$app_sum" && "$(sha "$tgz")" == "$urk_sum" ]]; }

public_tag=$(git ls-remote origin "refs/tags/$tag" </dev/null | cut -f 1)
if [[ -n "$public_tag" ]]; then
  # Published, or publishing stopped halfway: the public tag never moves, so only the files made from it will do.
  [[ "$public_tag" == "$built" ]] && files_ok || die "$tag is already on GitHub: choose the next version"
  say "$tag is already on GitHub. This run finishes what is left."
fi
ok "main is clean and has only merged work; GitHub and Cloudflare are signed in"
mkdir -p "$work"
caffeinate -i -w $$ & # the Mac stays awake until this is done
# Ctrl-C also stops the builds in the background, and takes back their change to install.sh.
building=""
stop() {
  if [[ -n "$building" ]]; then
    kill $building 2>/dev/null || true
    wait $building 2>/dev/null || true
    git checkout -q -- apps/web/public/install.sh
  fi
  say ""; die "stopped. Run the same command again to continue"
}
trap stop INT TERM

# --- what is new ------------------------------------------------------------------------------------------------------
last=$(git tag --list 'v*' --sort=-v:refname | grep -vx "$tag" | head -1 || true)
if [[ -n "$notes" ]]; then
  cp "$notes" "$work/whats-new.md"
elif [[ ! -s "$work/whats-new.md" ]]; then
  {
    say "<!-- What is new in $version, for the people who use UrKey. Edit the list, save, and go back to the terminal. -->"
    git log --reverse --format='- %s' ${last:+"$last..HEAD"} | grep -vE '^- (Version|Landing page and installer: release) [0-9]' || true
  } >"$work/whats-new.md"
  open -t "$work/whats-new.md" 2>/dev/null || true
  say "" ; say "Write what is new in $ROOT/$work/whats-new.md (opened for you) and save it."
  printf 'Press Enter when it is ready. '
  read -r _ || die "nobody answered: write the list and pass it with --notes <file>"
fi
new=$(grep -v '^<!--.*-->$' "$work/whats-new.md" || true)
grep -q '^- ' <<<"$new" || die "$work/whats-new.md needs at least one line that starts with \"- \""

commit() { # commit <subject> <files...>
  local subject=$1; shift
  git add -- "$@"
  git diff --cached --quiet && return 0
  git ${sign[@]+"${sign[@]}"} commit -q -m "$subject" \
    || { git reset -q; die "the commit failed. If your signing key is not available, add --unsigned"; }
  ok "committed: $subject"
}

if [[ -z "$public_tag" ]]; then
  # --- the version ----------------------------------------------------------------------------------------------------
  if [[ "$current" != "$version" ]]; then
    step "Version $current -> $version"
    python3 -I - "$current" "$version" <<'PY'
import re, sys
old, new = sys.argv[1:]
def edit(path, pattern, value):
    text = open(path, encoding="utf-8").read()
    text, count = re.subn(pattern, value, text, count=1, flags=re.M)
    if count != 1:
        sys.exit(f"✘ no version found in {path}")
    open(path, "w", encoding="utf-8").write(text)
quoted = re.escape(old)
edit("Cargo.toml", rf'^version = "{quoted}"', f'version = "{new}"')
edit("apps/web/package.json", rf'^  "version": "{quoted}"', f'  "version": "{new}"')
config = "apps/apple/Config/Base.xcconfig"
edit(config, rf"^MARKETING_VERSION = {quoted}$", f"MARKETING_VERSION = {new}")
edit(config, r"^CURRENT_PROJECT_VERSION = (\d+)$", lambda m: f"CURRENT_PROJECT_VERSION = {int(m[1]) + 1}")
path = "docs/operations/alpha.md"
text = open(path, encoding="utf-8").read()
open(path, "w", encoding="utf-8").write(re.sub(rf"(?<![\d.]){quoted}(?!\d|\.\d)", new, text))
PY
    cargo update --workspace --offline -q || die "Cargo.lock was not updated"
    commit "Version $version" Cargo.toml Cargo.lock apps/web/package.json apps/apple/Config/Base.xcconfig docs/operations/alpha.md
  fi

  # --- the downloads --------------------------------------------------------------------------------------------------
  # Kept from an earlier run only if nothing but the website's own release details changed since.
  outside=$(git diff --name-only "${built:-HEAD}" HEAD 2>/dev/null | grep -vxF "$(printf '%s\n' "${SITE_FILES[@]}")" || true)
  if files_ok && git merge-base --is-ancestor "$built" HEAD && [[ -z "$outside" ]]; then
    git -c tag.gpgsign=false tag -f "$tag" "$built" >/dev/null
    step "Downloads"; ok "kept from the last run (built from ${built:0:7})"
  else
    step "Building the Mac app and urk (about 3 minutes; logs in $work)"
    built="" app_sum="" urk_sum="" checked=""; save
    head=$(git rev-parse HEAD)
    git -c tag.gpgsign=false tag -f "$tag" "$head" >/dev/null # not on GitHub yet, so it may move
    scripts/apple.sh dmg </dev/null >"$work/dmg.log" 2>&1 & app_job=$!
    sleep "${URKEY_RELEASE_PAUSE:-5}" # the DMG build looks for uncommitted changes first; the urk build changes install.sh
    scripts/release/cli.sh "$tag" </dev/null >"$work/urk.log" 2>&1 & urk_job=$!
    building="$app_job $urk_job"
    failed=""
    wait "$app_job" || failed="$failed $work/dmg.log"
    wait "$urk_job" || failed="$failed $work/urk.log"
    building=""
    if [[ -n "$failed" ]]; then
      git checkout -q -- apps/web/public/install.sh # only cli.sh changed it: the tree was clean
      for log in $failed; do say "--- $log"; tail -15 "$log"; done
      die "a build failed; nothing is public"
    fi
    built=$head app_sum=$(sha "$dmg") urk_sum=$(sha "$tgz"); save
    ok "$dmg and $tgz"
  fi

  # --- the website, installer and README point to them -----------------------------------------------------------------
  step "Website, installer and README"
  python3 -I - "$version" "$app_sum" "$urk_sum" "$(bytes "$dmg")" "${built:0:7}" "$(date +%F)" <<'PY'
import json, re, sys
version, app_sum, urk_sum, size, built, today = sys.argv[1:]
def read(path): return open(path, encoding="utf-8").read()
def write(path, text): open(path, "w", encoding="utf-8").write(text)
path = "apps/web/src/landing/download.json"
details = json.loads(read(path))
old = details["version"]
details |= {"version": version, "file": f"UrKey-{version}.dmg", "megabytes": round(int(size) / 1e6, 1), "sha256": app_sum}
write(path, json.dumps(details, indent=2) + "\n")
path = "apps/web/public/install.sh"
text = read(path)
for name, value in (("VERSION", version), ("URK_SHA256", urk_sum), ("APP_SHA256", app_sum)):
    text, count = re.subn(rf"^{name}=.*$", f"{name}={value}", text, flags=re.M)
    if count != 1:
        sys.exit(f"✘ no {name} in {path}")
write(path, text)
exact = lambda v: re.compile(rf"(?<![\d.]){re.escape(v)}(?!\d|\.\d)")
if old != version:
    text, count = exact(old).subn(version, read("README.md"))
    if count == 0:
        sys.exit(f"✘ README.md does not name {old}")
    write("README.md", text)
path = "PROGRESS.md"
text = read(path)
text = re.sub(r"^\| Version \|.*$", lambda m: exact(old).sub(version, m[0]), text, count=1, flags=re.M)
entry = (f"- **{today}** — Version {version}, `UrKey-{version}.dmg` (SHA-256 `{app_sum[:8]}…`) and `urk-{version}-macos.tar.gz`, "
         f"both built from `{built}` (tag `v{version}`) by `scripts/release.sh`.\n")
text = re.sub(rf"^- \*\*[\d-]+\*\* — Version {re.escape(version)}, .*`scripts/release\.sh`\.\n", "", text, flags=re.M)
text, count = re.subn(r"^(?=- \*\*20)", lambda m: entry, text, count=1, flags=re.M)
if count != 1:
    sys.exit("✘ no session log in PROGRESS.md")
write(path, text)
PY
  commit "Landing page and installer: release $version" "${SITE_FILES[@]}"
fi

# --- checks -----------------------------------------------------------------------------------------------------------
scripts/release/private.sh "$work/whats-new.md" || exit 1

if [[ "$checked" == "$(git rev-parse HEAD)" && -z "$full" ]]; then
  step "Checks"; ok "passed in the last run, and nothing changed since"
else
  step "Trying the downloads (UrKey opens for a few seconds with throwaway data)"
  scripts/release/try.sh "$dmg" "$tgz" </dev/null || die "the downloads do not work; nothing new is public"
  step "All project checks (about 1 to 3 minutes; log in $work/check.log)"
  scripts/dev.sh check </dev/null >"$work/check.log" 2>&1 || { tail -25 "$work/check.log"; die "a check failed; nothing new is public"; }
  ok "all checks passed"
  if [[ -n "$full" ]]; then
    step "Native tests (log in $work/native.log)"
    scripts/apple.sh test </dev/null >"$work/native.log" 2>&1 || { tail -25 "$work/native.log"; die "a native test failed; nothing new is public"; }
    ok "native tests passed"
  fi
  [[ -z "$(git status --porcelain)" ]] || die "the checks changed files (git status shows them)"
  checked=$(git rev-parse HEAD); save
fi

python3 -I - "$version" "$app_sum" "$urk_sum" "$work/whats-new.md" "$work/notes.md" <<'PY'
import re, sys
version, app_sum, urk_sum, new, out = sys.argv[1:]
text = open("scripts/release/notes.md", encoding="utf-8").read()
news = re.sub(r"^<!--.*-->\n?", "", open(new, encoding="utf-8").read(), flags=re.M).strip()
for name, value in {"VERSION": version, "APP_SHA256": app_sum, "URK_SHA256": urk_sum, "WHATS_NEW": news}.items():
    text = text.replace("{{" + name + "}}", value)
open(out, "w", encoding="utf-8").write(text)
PY

# --- your decision ----------------------------------------------------------------------------------------------------
step "Ready: UrKey $version"
say "What is new:"; say "$new"
say ""; say "Downloads, built from ${built:0:7}:"
say "  UrKey-$version.dmg             $(bytes "$dmg") bytes  $app_sum"
say "  urk-$version-macos.tar.gz      $(bytes "$tgz") bytes  $urk_sum"
say ""; say "Commits that will be public:"
git log --format='  %h %s' origin/main..HEAD
# dev gets the release commits too, unless it already has newer work.
dev="" dev_note=""
if git rev-parse -q --verify refs/remotes/origin/dev >/dev/null; then
  if git merge-base --is-ancestor origin/dev HEAD; then dev=main:dev
  else dev_note="dev has work that is not in main, so it stays as it is. Afterwards: git switch dev && git pull && git merge main"; fi
fi
say ""; say "\"yes\" pushes main and $tag${dev:+ and the same commits for dev} to GitHub, publishes the release there, and deploys the website to $site."
[[ -z "$dev_note" ]] || say "$dev_note"
if [[ -n "$rehearse" ]]; then
  say ""; ok "Rehearsal done; nothing is public. Look at the DMG window once: open \"$ROOT/$dmg\""
  say "To publish, run it again without --rehearse. Finished steps are kept."
  exit 0
fi
printf '\nPublish it? Type yes: '
read -r answer || answer=""
[[ "$answer" == yes ]] || { say ""; say "Nothing is public. Run the same command again when you are ready."; exit 1; }

# --- publish ----------------------------------------------------------------------------------------------------------
again="Run the same command again to finish the rest"
step "GitHub"
git push -q --atomic origin main "refs/tags/$tag" $dev </dev/null || die "the push failed; nothing is public. Is UrKey unlocked?"
[[ -z "$dev" ]] || git fetch -q . main:dev 2>/dev/null || true # the dev branch of this Mac, if it has nothing newer
ok "pushed main and $tag${dev:+, and dev}"
(cd "$(dirname "$dmg")" && shasum -a 256 "UrKey-$version.dmg" >SHA256SUMS)
if ! gh release view "$tag" >/dev/null 2>&1; then
  # Not a pre-release: GitHub shows only the latest normal release on the front page. The title and the notes say alpha.
  gh release create "$tag" --verify-tag --latest --title "UrKey $version (alpha)" --notes-file "$work/notes.md" \
    "$dmg" target/release-mac/SHA256SUMS "$tgz" </dev/null || die "the code is pushed, but there is no release yet. $again"
fi
# The files people get, not the ones we meant to upload.
mkdir -p "$work/public"
for part in "UrKey-$version.dmg $app_sum" "urk-$version-macos.tar.gz $urk_sum"; do
  file=${part% *}
  rm -f "$work/public/$file"
  gh release download "$tag" --pattern "$file" --dir "$work/public" </dev/null || die "$file is not in the release. Look at it on GitHub, then: $again"
  [[ "$(sha "$work/public/$file")" == "${part#* }" ]] || die "$file on GitHub is not the one built here. The website still offers the old version. Delete the file there; $again"
done
ok "the release is public, with the right files"

step "Website (log in $work/deploy.log)"
scripts/deploy.sh app </dev/null >"$work/deploy.log" 2>&1 || { tail -15 "$work/deploy.log"; die "the release is public, but the website was not deployed. $again"; }
live=""
for _ in 1 2 3 4 5 6 7 8 9 10 11 12; do
  if curl -fsS "$site/install.sh" 2>/dev/null | cmp -s - apps/web/public/install.sh \
    && curl -fsS "$site/release.json" 2>/dev/null | cmp -s - apps/web/.cloudflare/output/v1/workers/default/assets/release.json; then live=1; break; fi
  sleep "${URKEY_RELEASE_PAUSE:-5}"
done
[[ -n "$live" ]] || die "the website was deployed, but does not show $version after a minute. Open $site and look"
ok "$site offers $version"

step "UrKey $version is released"
[[ -z "$dev_note" ]] || say "$dev_note"
say "https://github.com/$(gh repo view --json nameWithOwner --jq .nameWithOwner)/releases/tag/$tag"
