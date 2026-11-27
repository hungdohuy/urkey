#!/usr/bin/env bash
# Regenerates the UrKey icons from the owner's brand sheet (docs/ux/brand.md §2):
# the macOS AppIcon and BrandMark asset sets and the web favicons.
# Usage: scripts/brand/icons.sh [brand-sheet.png]   (macOS: needs swift and sips)
set -euo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
sheet="${1:-$root/docs/ux/assets/brand-sheet.png}"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

swift "$root/scripts/brand/icon-master.swift" "$sheet" "$work/master.png"

resize() { sips -s format png -z "$2" "$2" "$work/master.png" --out "$1" >/dev/null; }

assets="$root/apps/apple/Urkey/Assets.xcassets"
icon="$assets/AppIcon.appiconset"
mark="$assets/BrandMark.imageset"
mkdir -p "$icon" "$mark" "$root/apps/web/public"
printf '{\n  "info" : { "author" : "xcode", "version" : 1 }\n}\n' > "$assets/Contents.json"

entries=()
for size in 16 32 128 256 512; do
  for scale in 1 2; do
    px=$((size * scale))
    file="icon_${size}x${size}@${scale}x.png"
    resize "$icon/$file" "$px"
    entries+=("    { \"filename\" : \"$file\", \"idiom\" : \"mac\", \"scale\" : \"${scale}x\", \"size\" : \"${size}x${size}\" }")
  done
done
{
  printf '{\n  "images" : [\n'
  (IFS=$'\n'; echo "${entries[*]}") | sed '$!s/$/,/'
  printf '  ],\n  "info" : { "author" : "xcode", "version" : 1 }\n}\n'
} > "$icon/Contents.json"

resize "$mark/brandmark.png" 256
resize "$mark/brandmark@2x.png" 512
cat > "$mark/Contents.json" <<'JSON'
{
  "images" : [
    { "filename" : "brandmark.png", "idiom" : "universal", "scale" : "1x" },
    { "filename" : "brandmark@2x.png", "idiom" : "universal", "scale" : "2x" }
  ],
  "info" : { "author" : "xcode", "version" : 1 }
}
JSON

resize "$root/apps/web/public/favicon.png" 64
resize "$root/apps/web/public/apple-touch-icon.png" 180
echo "icons written"
