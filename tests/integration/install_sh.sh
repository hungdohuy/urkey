#!/usr/bin/env bash
# The installer that every web app serves (apps/web/public/install.sh), against a made-up release on disk: no network,
# nothing outside a temporary folder. The Mac app part needs macOS and is skipped elsewhere.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/../.." && pwd -P)
SRC="$ROOT/apps/web/public/install.sh"
T=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$T"' EXIT
fail() { echo "✘ install.sh: $*" >&2; exit 1; }
sum() { shasum -a 256 "$1" | cut -d ' ' -f 1; }
script() { sed -e "s/^URK_SHA256=.*/URK_SHA256=${1:-}/" -e "s/^APP_SHA256=.*/APP_SHA256=${2:-}/" "$SRC"; }

version=$(sed -n 's/^VERSION=//p' "$SRC")
mkdir -p "$T/release" "$T/stage" "$T/bin" "$T/home" "$T/tmp"
printf '#!/bin/sh\necho "urk %s"\n' "$version" >"$T/stage/urk"
chmod +x "$T/stage/urk"
tgz="$T/release/urk-$version-macos.tar.gz"
tar -czf "$tgz" -C "$T/stage" urk
script "$(sum "$tgz")" none >"$T/install.sh"
printf '#!/bin/sh\necho "${FAKE_OS:-Darwin}"\n' >"$T/bin/uname" # the same test on Linux
printf '#!/bin/sh\necho "${FAKE_MACOS:-26.0}"\n' >"$T/bin/sw_vers"
chmod +x "$T/bin/uname" "$T/bin/sw_vers"

shell=sh
parts=()
run() { # run <script> [VAR=value...]: like `curl | sh -s -- <parts>`, with a home of its own
  local file=$1; shift
  env HOME="$T/home" PATH="$T/bin:/usr/bin:/bin:/usr/sbin:/sbin" TMPDIR="$T/tmp" URKEY_DOWNLOAD_BASE="file://$T/release" "$@" \
    "$shell" -s -- ${parts[@]+"${parts[@]}"} <"$file" >"$T/out" 2>&1
}
refuses() { # refuses <what> <words of the message> <script> [VAR=value...]
  local what=$1 words=$2; shift 2
  ! run "$@" || fail "$what was accepted"
  grep -q "$words" "$T/out" || fail "wrong message for $what: $(cat "$T/out")"
}
urk="$T/home/.local/bin/urk"

for shell in sh $(command -v dash || true) bash; do
  rm -f "$urk"
  run "$T/install.sh" || fail "a first install failed in $shell: $(cat "$T/out")"
  [[ "$("$urk" --version)" == "urk $version" ]] || fail "wrong urk installed"
  grep -q 'export PATH=' "$T/out" || fail "no word about the PATH"
done

# Every step is named, and without a terminal there is no progress bar in the output.
for words in '==> Downloading urk-' "expected SHA-256  $(sum "$tgz")" 'the checksums match' '==> Installing urk'; do
  grep -qF -- "$words" "$T/out" || fail "the output does not say: $words"
done
! grep -q '%\|####' "$T/out" || fail "a progress bar without a terminal"

echo old >"$urk"
run "$T/install.sh" PATH="$T/home/.local/bin:$T/bin:/usr/bin:/bin" || fail "an update failed"
[[ "$("$urk" --version)" == "urk $version" ]] || fail "the update did not replace the old urk"
! grep -q 'export PATH=' "$T/out" || fail "the PATH is already right"

run "$T/install.sh" URKEY_INSTALL_DIR="$T/a folder/bin" || fail "a folder with a space failed: $(cat "$T/out")"
[[ -x "$T/a folder/bin/urk" ]] || fail "URKEY_INSTALL_DIR was ignored"

# From here on the old urk must stay.
echo old >"$urk"
script 0000 0000 >"$T/bad.sh"
refuses "a wrong checksum" 'checksum of .* is wrong' "$T/bad.sh"
refuses "a missing download" 'download failed' "$T/install.sh" URKEY_DOWNLOAD_BASE="file://$T/missing"
refuses "plain http" 'download failed' "$T/install.sh" URKEY_DOWNLOAD_BASE="http://127.0.0.1:9"
refuses "Linux" 'is for macOS' "$T/install.sh" FAKE_OS=Linux
parts=(urk other)
refuses "an unknown part" 'unknown part: other' "$T/install.sh"
parts=()
sed '$d' "$T/install.sh" >"$T/cut.sh" # a download that stopped before the last line
run "$T/cut.sh" || true
[[ "$(cat "$urk")" == old ]] || fail "a refused install replaced the old urk"

if [[ "$(uname)" == Darwin ]]; then
  parts=(app)
  apps="$T/My Apps" src="$T/dmg/UrKey.app"
  mkdir -p "$src/Contents/MacOS" "$apps"
  cp /usr/bin/true "$src/Contents/MacOS/Urkey"
  plutil -create xml1 "$src/Contents/Info.plist"
  plutil -insert CFBundleIdentifier -string dev.urkey.app "$src/Contents/Info.plist"
  plutil -insert CFBundleExecutable -string Urkey "$src/Contents/Info.plist"
  plutil -insert CFBundleShortVersionString -string "$version" "$src/Contents/Info.plist"
  codesign --force --sign - "$src" 2>/dev/null
  dmg="$T/release/UrKey-$version.dmg"
  hdiutil create -quiet -volname "UrKey test" -srcfolder "$T/dmg" -fs HFS+ -format UDZO "$dmg"
  script "$(sum "$tgz")" "$(sum "$dmg")" >"$T/install.sh"

  run "$T/install.sh" URKEY_APP_DIR="$apps" || fail "the app did not install: $(cat "$T/out")"
  codesign --verify --strict "$apps/UrKey.app" || fail "the installed app is damaged"
  touch "$apps/UrKey.app/old"
  run "$T/install.sh" URKEY_APP_DIR="$apps" || fail "the app did not update: $(cat "$T/out")"
  [[ ! -e "$apps/UrKey.app/old" ]] || fail "the old app was not replaced"

  ! grep -q "$(printf '\033')" "$T/out" || fail "colors without a terminal"
  grep -q 'Open UrKey from Applications' "$T/out" || fail "no word about how to open the app"

  # In a terminal: colors, and a question whose answer comes from the terminal and not from the piped script.
  printf '#!/bin/sh\necho "$1" >>"%s"\n' "$T/opened" >"$T/bin/open"
  chmod +x "$T/bin/open"
  in_terminal() { # in_terminal <answer> [VAR=value...]
    local answer=$1; shift
    env HOME="$T/home" PATH="$T/bin:/usr/bin:/bin:/usr/sbin:/sbin" TMPDIR="$T/tmp" TERM=xterm URKEY_DOWNLOAD_BASE="file://$T/release" \
      URKEY_APP_DIR="$apps" "$@" python3 -I "$ROOT/tests/integration/answer_in_terminal.py" "$answer" "cat '$T/install.sh' | sh -s -- app" >"$T/out" \
      || fail "the install in a terminal failed: $(cat "$T/out")"
  }
  in_terminal n
  [[ ! -e "$T/opened" ]] || fail "the app was opened after the answer no"
  grep -q "$(printf '\033')\[32m" "$T/out" || fail "no colors in a terminal"
  in_terminal "" NO_COLOR=1
  [[ "$(cat "$T/opened")" == "$apps/UrKey.app" ]] || fail "Enter did not open the app"
  ! grep -q "$(printf '\033')\[" "$T/out" || fail "NO_COLOR was ignored"

  touch "$apps/UrKey.app/old"
  refuses "a wrong checksum of the app" 'checksum of .* is wrong' "$T/bad.sh" URKEY_APP_DIR="$apps"
  refuses "an older macOS" 'needs macOS 26' "$T/install.sh" URKEY_APP_DIR="$apps" FAKE_MACOS=15.7
  [[ -e "$apps/UrKey.app/old" ]] || fail "a refused install replaced the app"
  mkdir -p "$T/other/UrKey.app/mine"
  refuses "another app with this name" 'is not UrKey' "$T/install.sh" URKEY_APP_DIR="$T/other"
  [[ -d "$T/other/UrKey.app/mine" ]] || fail "another app was removed"
  ! hdiutil info | grep -qF "$T/tmp" || fail "the DMG is still mounted"
fi

left=$(find "$T/tmp" "$T/home/.local/bin" ${apps:+"$apps"} -mindepth 1 -maxdepth 1 \( -name 'urkey-install.*' -o -name '.*-new-*' \) | head -3)
[[ -z "$left" ]] || fail "temporary files left: $left"
echo "✔ install.sh"
