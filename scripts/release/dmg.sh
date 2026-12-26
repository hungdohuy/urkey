#!/usr/bin/env bash
# Packs an app into the disk image people download, with the window of scripts/release/dmg/.
#   scripts/release/dmg.sh <UrKey app> <volume name> <output.dmg>
# `scripts/apple.sh dmg` calls it with the checked public app. It shows nothing on screen.
set -euo pipefail

app=$1 name=$2 out=$3
here="$(cd "$(dirname "$0")" && pwd)/dmg"
die() { echo "✘ $*" >&2; exit 1; }
# The picture is found through the volume's name, so the image must be mounted under exactly that one.
[[ ! -e "/Volumes/$name" ]] || die "\"$name\" is open: eject it in Finder and run this again"

tmp=$(mktemp -d)
volume=""
cleanup() {
  [[ -z "$volume" ]] || hdiutil detach -quiet "$volume" || hdiutil detach -quiet -force "$volume" || true
  rm -rf "$tmp"
}
trap cleanup EXIT

mkdir -p "$tmp/stage/.background"
ditto "$app" "$tmp/stage/UrKey.app"
ln -s /Applications "$tmp/stage/Applications"
cp "$here/background.tiff" "$tmp/stage/.background/background.tiff"

size=$(($(du -sm "$tmp/stage" | cut -f1) * 12 / 10 + 10))
hdiutil create -quiet -volname "$name" -srcfolder "$tmp/stage" -fs HFS+ -format UDRW -size "${size}m" "$tmp/rw.dmg"
hdiutil attach -quiet -nobrowse -noautoopen -readwrite "$tmp/rw.dmg"
volume="/Volumes/$name"
[[ -d "$volume/UrKey.app" ]] || die "the disk image was not mounted as $volume"
python3 "$here/window.py" "$volume"
rm -rf "$volume/.fseventsd" "$volume/.Trashes"
sync
hdiutil detach -quiet "$volume"
volume=""

rm -f "$out"
hdiutil convert -quiet "$tmp/rw.dmg" -format UDZO -imagekey zlib-level=9 -o "$out"
hdiutil verify -quiet "$out" || die "the DMG is damaged"
