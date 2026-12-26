#!/usr/bin/env bash
# Tries the two downloads of a release before they are published:
#   scripts/release/try.sh <UrKey-x.y.z.dmg> <urk-x.y.z-macos.tar.gz>
# The app starts from the disk image in its test mode (nothing saved, no server) for a few seconds, next to a UrKey that may
# be open. Then the website's installer installs both into a temporary folder.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/../.." && pwd -P)
dmg=$(cd "$(dirname "$1")" && pwd -P)/$(basename "$1") tgz=$(cd "$(dirname "$2")" && pwd -P)/$(basename "$2")
ok() { echo "✔ $*"; }
die() { echo "✘ $*" >&2; exit 1; }
T=$(cd "$(mktemp -d)" && pwd -P)
pid="" mounted=""
cleanup() {
  [[ -z "$pid" ]] || kill "$pid" 2>/dev/null || true
  [[ -z "$mounted" ]] || hdiutil detach -quiet "$T/dmg" || hdiutil detach -quiet -force "$T/dmg" || true
  rm -rf "$T"
}
trap cleanup EXIT

mkdir "$T/dmg" "$T/files"
hdiutil attach -quiet -nobrowse -noautoopen -readonly -mountpoint "$T/dmg" "$dmg"
mounted=1
for file in UrKey.app Applications .DS_Store .background/background.tiff; do [[ -e "$T/dmg/$file" ]] || die "$file is not in the DMG"; done
"$T/dmg/UrKey.app/Contents/MacOS/Urkey" -UrkeyTestMode YES -UrkeyAPI http://localhost:9 >"$T/app.log" 2>&1 &
pid=$!
sleep 6
kill -0 "$pid" 2>/dev/null || { pid=""; tail -5 "$T/app.log"; die "the app in the DMG does not start"; }
kill "$pid"; wait "$pid" 2>/dev/null || true
pid=""
hdiutil detach -quiet "$T/dmg"
mounted=""
ok "the app in the DMG starts"

cp "$dmg" "$tgz" "$T/files/"
URKEY_DOWNLOAD_BASE="file://$T/files" URKEY_APP_DIR="$T/apps" URKEY_INSTALL_DIR="$T/bin" \
  sh -s -- app urk <"$ROOT/apps/web/public/install.sh" >"$T/install.log" 2>&1 || { tail -5 "$T/install.log"; die "the installer refuses the downloads"; }
[[ -d "$T/apps/UrKey.app" && -x "$T/bin/urk" ]] || die "the installer did not install both"
ok "the installer accepts and installs both"
