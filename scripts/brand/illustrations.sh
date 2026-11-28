#!/usr/bin/env bash
# Regenerates the UrKey illustrations from the owner's illustration sheet (docs/ux/brand.md §5):
# one Illustration* image set per picture in the macOS/iOS asset catalog (transparent PNG, 512 px).
# Usage: scripts/brand/illustrations.sh [illustration-sheet.png]   (macOS: needs swift)
set -euo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
sheet="${1:-$root/docs/ux/assets/illustration-sheet.png}"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

swift "$root/scripts/brand/illustrations.swift" "$sheet" "$work"
# The welcome screen uses the sheet's "Empty Vault / Welcome" picture.
cp "$work/IllustrationEmptyVault.png" "$work/IllustrationWelcome.png"

assets="$root/apps/apple/Urkey/Assets.xcassets"
for name in EmptyVault NoResults Welcome Sync Locked Generate Import; do
  set_dir="$assets/Illustration$name.imageset"
  mkdir -p "$set_dir"
  cp "$work/Illustration$name.png" "$set_dir/illustration.png"
  cat > "$set_dir/Contents.json" <<'JSON'
{
  "images" : [
    { "filename" : "illustration.png", "idiom" : "universal", "scale" : "2x" }
  ],
  "info" : { "author" : "xcode", "version" : 1 }
}
JSON
done
echo "illustrations written"
