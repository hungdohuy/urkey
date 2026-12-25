#!/usr/bin/env bash
# Regenerates the UrKey illustrations from the owner's illustration sheet (docs/ux/brand.md §5):
# one Illustration* image set per picture in the macOS/iOS asset catalog (transparent PNG, 512 px).
# Usage: scripts/brand/illustrations.sh [illustration-sheet.png [states-catalog.png [missing.png]]]   (macOS: needs swift)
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

# The owner's catalog (2026-11-28): ten full-screen (512 px) and nine spot (256 px) pictures.
catalog="${2:-$root/docs/ux/assets/UrKey Illustration States Catalog.png}"
if [ -f "$catalog" ]; then
  cwork="$(mktemp -d)"
  swift "$root/scripts/brand/illustrations.swift" "$catalog" "$cwork" --catalog
  for f in "$cwork"/Illustration*.png; do
    name="$(basename "$f" .png)"
    set_dir="$assets/$name.imageset"
    mkdir -p "$set_dir"
    cp "$f" "$set_dir/illustration.png"
    cat > "$set_dir/Contents.json" <<'JSON'
{
  "images" : [
    { "filename" : "illustration.png", "idiom" : "universal", "scale" : "2x" }
  ],
  "info" : { "author" : "xcode", "version" : 1 }
}
JSON
  done
  rm -rf "$cwork"
fi
# The owner's "missing" sheet (2026-11-28): create vault, Recovery Key sign-in, SSH signing prompt, and
# better Generate and Import pictures (these replace the first sheet's two).
missing="${3:-$root/docs/ux/assets/UrKey Illustration missing.png}"
if [ -f "$missing" ]; then
  mwork="$(mktemp -d)"
  swift "$root/scripts/brand/illustrations.swift" "$missing" "$mwork" --missing >/dev/null
  for f in "$mwork"/Illustration*.png; do
    name="$(basename "$f" .png)"
    set_dir="$assets/$name.imageset"
    mkdir -p "$set_dir"
    cp "$f" "$set_dir/illustration.png"
    cat > "$set_dir/Contents.json" <<'JSON'
{
  "images" : [
    { "filename" : "illustration.png", "idiom" : "universal", "scale" : "2x" }
  ],
  "info" : { "author" : "xcode", "version" : 1 }
}
JSON
  done
  rm -rf "$mwork"
fi
echo "illustrations written"

# Welcome, EmptyVault, Sync, Kit and SSHPrompt have sharper vector versions (brand.md §5.2): put them back over the crops.
node "$root/scripts/brand/landing-art.mjs"
