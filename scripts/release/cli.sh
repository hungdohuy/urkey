#!/usr/bin/env bash
# The public download of `urk` for macOS (docs/operations/release.md):
#   scripts/release/cli.sh [<tag>]   default: v<version of Cargo.toml>
# Builds the committed code of that tag for Apple silicon and Intel, writes target/release-cli/urk-<version>-macos.tar.gz
# and puts the version and checksum into apps/web/public/install.sh. It publishes nothing.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/../.." && pwd -P)
die() { echo "✘ $*" >&2; exit 1; }
[[ "$(uname)" == Darwin ]] || die "this build needs macOS"

tag=${1:-v$(sed -n 's/^version = "\(.*\)"/\1/p' "$ROOT/Cargo.toml" | head -1)}
version=${tag#v}
git -C "$ROOT" rev-parse -q --verify "refs/tags/$tag^{commit}" >/dev/null || die "no tag $tag: tag the release first"
TMP=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/src" "$TMP/stage" "$ROOT/target/release-cli"
git -C "$ROOT" archive "$tag" | tar -x -C "$TMP/src"
[[ "$(sed -n 's/^version = "\(.*\)"/\1/p' "$TMP/src/Cargo.toml" | head -1)" == "$version" ]] || die "the code of $tag has another version"

# No path of this Mac (it has the user name) in the binary.
targets=(aarch64-apple-darwin x86_64-apple-darwin)
(cd "$TMP/src" && rustup target add "${targets[@]}" 2>/dev/null \
  && RUSTFLAGS="--remap-path-prefix=$HOME=/build --remap-path-prefix=$TMP=/build" CARGO_TARGET_DIR="$TMP/target" \
     cargo build --release --locked -p urkey-cli --target "${targets[0]}" --target "${targets[1]}")
bin="$TMP/stage/urk"
lipo -create -output "$bin" "$TMP/target/${targets[0]}/release/urk" "$TMP/target/${targets[1]}/release/urk"
codesign --force --sign - --options runtime --identifier dev.urkey.urk "$bin"

codesign --verify --strict "$bin" || die "the signature is not valid"
[[ "$(lipo -archs "$bin" | tr ' ' '\n' | sort | xargs)" == "arm64 x86_64" ]] || die "urk must run on Apple silicon and Intel"
[[ "$("$bin" --version)" == "urk $version" ]] || die "wrong version: $("$bin" --version)"
! grep -qaF -e "$HOME" -e "$(id -un)/" -e "$TMP" "$bin" || die "a path of this Mac is in urk"

cp "$ROOT/LICENSE" "$TMP/stage/LICENSE.txt"
python3 "$ROOT/scripts/release/third_party_licenses.py" "$TMP/src" "$TMP/stage/Third-party licenses.txt" urkey-cli
file="$ROOT/target/release-cli/urk-$version-macos.tar.gz"
# Fixed owner: a plain tar would name this Mac's user.
COPYFILE_DISABLE=1 tar --no-mac-metadata --uid 0 --gid 0 --uname root --gname wheel -czf "$file" -C "$TMP/stage" urk LICENSE.txt "Third-party licenses.txt"
sum=$(shasum -a 256 "$file" | cut -d ' ' -f 1)
sed -i '' -e "s/^VERSION=.*/VERSION=$version/" -e "s/^URK_SHA256=.*/URK_SHA256=$sum/" "$ROOT/apps/web/public/install.sh"
echo "✔ $file ($(du -h "$file" | cut -f 1 | xargs)), built from $tag; install.sh has its checksum $sum"
