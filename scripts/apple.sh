#!/usr/bin/env bash
# urkey Apple builds (macOS only; ADR 0019, ADR 0020).
#
#   scripts/apple.sh build [--debug]   Rust core → UrkeyFFI.xcframework + generated Swift bindings
#   scripts/apple.sh test  [--debug]   build, lint, then run the tests of every Swift package
#                                      (UrkeyCore, UrkeyKit) on macOS and on an iOS simulator
#   scripts/apple.sh lint              log hygiene: no print/dump/NSLog in Sources (CLAUDE.md)
#
# Output (git-ignored): apps/apple/UrkeyCore/Frameworks/UrkeyFFI.xcframework and
# apps/apple/UrkeyCore/Sources/UrkeyCore/Generated/urkey_ffi.swift.
# Needs the full Xcode app. If `xcode-select` still points at the Command Line Tools, this script
# uses /Applications/Xcode.app through DEVELOPER_DIR (no sudo needed).
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
PKG="$ROOT/apps/apple/UrkeyCore"
XCF="$PKG/Frameworks/UrkeyFFI.xcframework"
GEN="$PKG/Sources/UrkeyCore/Generated"
# Minimum OS versions (ADR 0020). Keep in sync with Package.swift.
export MACOSX_DEPLOYMENT_TARGET=26.0
export IPHONEOS_DEPLOYMENT_TARGET=26.0
TARGETS=(aarch64-apple-darwin x86_64-apple-darwin aarch64-apple-ios aarch64-apple-ios-sim)

if [[ -t 1 ]]; then B=$'\e[1m'; G=$'\e[32m'; R=$'\e[31m'; N=$'\e[0m'; else B=; G=; R=; N=; fi
step() { printf '\n%s== %s%s\n' "$B" "$*" "$N"; }
ok() { printf '%s✔ %s%s\n' "$G" "$*" "$N"; }
die() { printf '%s✘ %s%s\n' "$R" "$*" "$N" >&2; exit 1; }

[[ "$(uname)" == Darwin ]] || die "Apple builds need macOS"

use_xcode() {
  if ! xcodebuild -version >/dev/null 2>&1; then
    [[ -d /Applications/Xcode.app ]] || die "install the full Xcode app (the Command Line Tools are not enough)"
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
  fi
  xcodebuild -version >/dev/null 2>&1 || die "xcodebuild does not work; open Xcode once to finish its setup"
}

profile_dir() { [[ "$PROFILE" == debug ]] && echo debug || echo release; }

cmd_build() {
  use_xcode
  local installed t
  installed=$(rustup target list --installed)
  for t in "${TARGETS[@]}"; do
    grep -qx "$t" <<<"$installed" || rustup target add "$t"
  done

  step "Rust core for ${TARGETS[*]} ($PROFILE)"
  local flags=(-p apple-ffi --lib)
  [[ "$PROFILE" == release ]] && flags+=(--release)
  for t in "${TARGETS[@]}"; do
    (cd "$ROOT" && cargo build "${flags[@]}" --target "$t")
  done

  step "Swift bindings (uniffi-bindgen, library mode)"
  local out="$ROOT/target/apple" dir
  dir=$(profile_dir)
  rm -rf "$out" && mkdir -p "$out/headers" "$out/macos" "$out/swift"
  (cd "$ROOT" && cargo run -q -p apple-ffi --features bindgen --bin uniffi-bindgen -- \
    generate --library "target/aarch64-apple-darwin/$dir/liburkey_ffi.dylib" \
    --language swift --out-dir "$out/swift")
  cp "$out/swift/urkey_ffiFFI.h" "$out/headers/"
  cp "$out/swift/urkey_ffiFFI.modulemap" "$out/headers/module.modulemap"

  step "UrkeyFFI.xcframework"
  lipo -create \
    "$ROOT/target/aarch64-apple-darwin/$dir/liburkey_ffi.a" \
    "$ROOT/target/x86_64-apple-darwin/$dir/liburkey_ffi.a" \
    -output "$out/macos/liburkey_ffi.a"
  rm -rf "$XCF" && mkdir -p "$(dirname "$XCF")" "$GEN"
  xcodebuild -create-xcframework \
    -library "$out/macos/liburkey_ffi.a" -headers "$out/headers" \
    -library "$ROOT/target/aarch64-apple-ios/$dir/liburkey_ffi.a" -headers "$out/headers" \
    -library "$ROOT/target/aarch64-apple-ios-sim/$dir/liburkey_ffi.a" -headers "$out/headers" \
    -output "$XCF" >/dev/null
  cp "$out/swift/urkey_ffi.swift" "$GEN/urkey_ffi.swift"
  ok "built $XCF"
}

# First available iPhone simulator (any iOS version).
simulator_id() {
  xcrun simctl list devices available -j | python3 -c '
import json, sys
for runtime, devs in json.load(sys.stdin)["devices"].items():
    if "iOS" in runtime:
        for d in devs:
            if d["name"].startswith("iPhone"):
                print(d["udid"]); sys.exit(0)
sys.exit(1)'
}

# Log hygiene (CLAUDE.md security rules, design §6.1): nothing in a package's Sources may print.
# Generated bindings are skipped. Item values must never reach a log, and the simplest rule that
# guarantees it is that Sources contain no print-like call at all.
cmd_lint() {
  step "Swift log hygiene"
  local hits
  hits=$(grep -rnE '(^|[^A-Za-z0-9_.])(print|debugPrint|dump|NSLog)\(' \
    "$ROOT"/apps/apple/*/Sources --include='*.swift' | grep -v '/Generated/' || true)
  if [[ -n "$hits" ]]; then
    printf '%s\n' "$hits" >&2
    die "print/debugPrint/dump/NSLog is not allowed in Sources (use no logging, or an os.Logger with public codes only)"
  fi
  ok "no print-like calls in Sources"
}

PACKAGES=(UrkeyCore UrkeyKit)

cmd_test() {
  cmd_build
  cmd_lint
  local sim pkg
  sim=$(simulator_id) || die "no iPhone simulator available (Xcode › Settings › Components)"
  for pkg in "${PACKAGES[@]}"; do
    step "$pkg tests on macOS"
    (cd "$ROOT/apps/apple/$pkg" && swift test) || die "$pkg: macOS Swift tests failed"
    step "$pkg tests on the iOS simulator"
    (cd "$ROOT/apps/apple/$pkg" && xcodebuild test -quiet -scheme "$pkg" -destination "id=$sim" \
      -derivedDataPath "$ROOT/target/apple/DerivedData-$pkg") || die "$pkg: iOS simulator tests failed"
  done
  ok "Swift tests passed on macOS and the iOS simulator (${PACKAGES[*]})"
}

PROFILE=release
cmd=${1:-}
shift || true
for a in "$@"; do
  case "$a" in
    --debug) PROFILE=debug ;;
    *) die "unknown option: $a" ;;
  esac
done
case "$cmd" in
  build) cmd_build ;;
  lint) cmd_lint ;;
  test) cmd_test ;;
  *) sed -n '2,13p' "$0"; exit 1 ;;
esac
