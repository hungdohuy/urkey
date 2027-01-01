#!/usr/bin/env bash
# urkey Apple builds (macOS only; ADR 0019, ADR 0020).
#
#   scripts/apple.sh build [--debug]   Rust core → UrkeyFFI.xcframework + generated Swift bindings
#   scripts/apple.sh test  [--debug]   build, lint, then run the tests of every Swift package
#                                      (UrkeyCore, UrkeyKit) on macOS and on an iOS simulator
#   scripts/apple.sh lint              log hygiene: no print/dump/NSLog in package Sources or app code
#                                      (apps/apple/{Urkey,Shared,UrkeyAutoFill}) (CLAUDE.md)
#   scripts/apple.sh e2e               UrkeyKit against a real local Worker (cf dev on :8787, fresh D1):
#                                      create, sign in on a 2nd device, recovery, revocation
#   scripts/apple.sh seed [--debug]    seed a FAKE demo account (33 items) on the local API and write its sign-in
#                                      details to target/test-account.txt (git-ignored); URKEY_SEED_API=http://localhost:8787
#                                      uses an API that is already running instead of starting one
#   scripts/apple.sh demo-test         the automatic sign-in of `scripts/dev.sh mac --demo`, against the API running on :8787
#   scripts/apple.sh app               build UrKey Dev, the macOS app for hand testing: own data, ad-hoc signed, local API
#   scripts/apple.sh app --touch-id    the app for your own use, with Touch ID unlock: target/apple/app-touch-id/UrKey.app.
#                                      Needs your Apple team in Config/Local.xcconfig; a free account's build opens for 7 days
#   scripts/apple.sh app --no-touch-id the same without Touch ID unlock: target/apple/app-no-touch-id/UrKey.app. Needs no Apple
#                                      account and never expires; it is the app of the public download, built from HEAD
#   scripts/apple.sh dmg               the public download: target/release-mac/UrKey-<version>.dmg + SHA256SUMS, built from
#                                      a clean copy of HEAD, ad-hoc signed (docs/operations/release.md)
#   scripts/apple.sh ios [--debug]     build the iOS app for an iOS simulator (ad-hoc signed), and run the
#                                      app-hosted tests (Keychain + App Group) on it (docs/architecture/ios-app.md)
#   scripts/apple.sh uitest [--ios]    the app's UI tests (create → lock → unlock, vault, SSH agent) against a
#                                      local Worker; --ios runs the 3 iOS UI tests on an iPhone simulator
#   scripts/apple.sh shots [mac|ios|all]  UI screenshots, light and dark, into target/ui-shots/{mac,ios}/ (cleaned first),
#                                      test data only. mac = offscreen render of the app's own views (UrkeyTests/
#                                      ScreenshotTests, no window or screen capture); ios = ScreenshotUITests on an iPhone
#                                      simulator (simulator screen only). Never a Mac window/desktop capture or video (CLAUDE.md)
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
  # Only what this step writes: the DerivedData folders next to it hold the owner's signed build (alpha.md) and the app builds.
  rm -rf "$out/headers" "$out/macos" "$out/swift" && mkdir -p "$out/headers" "$out/macos" "$out/swift"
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

# First available plain iPhone simulator (any iOS version; not the foldable "iPhone Duo", whose
# outer screen is not a phone-sized layout).
simulator_id() {
  xcrun simctl list devices available -j | python3 -c '
import json, sys
for runtime, devs in json.load(sys.stdin)["devices"].items():
    if "iOS" in runtime:
        for d in devs:
            if d["name"].startswith("iPhone") and "Duo" not in d["name"]:
                print(d["udid"]); sys.exit(0)
sys.exit(1)'
}

# Log hygiene (CLAUDE.md security rules, design §6.1): nothing in a package's Sources may print.
# Generated bindings are skipped. Item values must never reach a log, and the simplest rule that
# guarantees it is that Sources contain no print-like call at all.
cmd_lint() {
  step "Swift log hygiene"
  local hits
  local dirs=("$ROOT"/apps/apple/*/Sources) d
  for d in Urkey Shared UrkeyAutoFill; do
    [[ -d "$ROOT/apps/apple/$d" ]] && dirs+=("$ROOT/apps/apple/$d")
  done
  hits=$(grep -rnE '(^|[^A-Za-z0-9_.])(print|debugPrint|dump|NSLog)\(' \
    "${dirs[@]}" --include='*.swift' | grep -v '/Generated/' || true)
  if [[ -n "$hits" ]]; then
    printf '%s\n' "$hits" >&2
    die "print/debugPrint/dump/NSLog is not allowed in Sources (use no logging, or an os.Logger with public codes only)"
  fi
  ok "no print-like calls in Sources or app code"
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
    # A package with several targets has an "<name>-Package" scheme that covers all of their tests.
    local scheme="$pkg"
    [[ "$pkg" == UrkeyKit ]] && scheme="UrkeyKit-Package"
    (cd "$ROOT/apps/apple/$pkg" && xcodebuild test -quiet -scheme "$scheme" -destination "id=$sim" \
      -derivedDataPath "$ROOT/target/apple/DerivedData-$pkg") || die "$pkg: iOS simulator tests failed"
  done
  ok "Swift tests passed on macOS and the iOS simulator (${PACKAGES[*]})"
}

# The e2e Worker and its log. Globals, because the EXIT trap runs after cmd_e2e has returned.
E2E_PID=""
E2E_LOG=""
E2E_PORT=8787

stop_e2e_worker() {
  [[ -n "$E2E_PID" ]] && kill "$E2E_PID" 2>/dev/null || true
  [[ -n "$E2E_PID" ]] && pkill -P "$E2E_PID" 2>/dev/null || true
  # cf dev runs vite in a child of a child: stop whatever still listens on the port we started.
  lsof -ti "tcp:$E2E_PORT" -sTCP:LISTEN 2>/dev/null | xargs kill 2>/dev/null || true
  local i
  for ((i = 0; i < 20; i++)); do lsof -ti "tcp:$E2E_PORT" -sTCP:LISTEN >/dev/null 2>&1 || break; sleep 0.5; done
  [[ -n "$E2E_LOG" ]] && rm -f "$E2E_LOG" || true
}

# Starts the local Worker (fresh D1) and waits for it; the EXIT trap stops it again.
start_worker() {
  use_xcode
  local port=$E2E_PORT api="$ROOT/cloud/workers/api" ok=1 i
  E2E_LOG=$(mktemp)
  command -v pnpm >/dev/null || die "pnpm is missing (see CLAUDE.md, Toolchain)"
  if curl -s --noproxy '*' -o /dev/null -m 2 "http://localhost:$port/"; then
    die "port $port is in use; stop that server first (scripts/dev.sh stop)"
  fi
  step "local Worker on :$port (fresh D1)"
  (cd "$api" && exec pnpm -s e2e:server >"$E2E_LOG" 2>&1) &
  E2E_PID=$!
  trap stop_e2e_worker EXIT
  for ((i = 0; i < 90; i++)); do
    curl -sf --noproxy '*' -o /dev/null -m 2 "http://localhost:$port/v1/health" && { ok=0; break; }
    sleep 1
  done
  if [[ $ok -ne 0 ]]; then cat "$E2E_LOG" >&2; die "the Worker did not start (needs the Node version in .nvmrc: nvm use)"; fi
}

# End to end against the real Worker (design §6.3). Test data only; the local D1 is wiped first.
cmd_e2e() {
  start_worker
  build_if_needed
  step "UrkeyKit end-to-end tests"
  (cd "$ROOT/apps/apple/UrkeyKit" && URKEY_E2E_API="http://localhost:$E2E_PORT" swift test --filter UrkeyE2ETests) \
    || die "end-to-end tests failed"
  ok "end-to-end tests passed against the real Worker"
}

# A FAKE demo account with a populated vault (SeedTests.swift), for signing in to the apps by hand.
# URKEY_SEED_API=<origin> seeds an already running API (e.g. scripts/dev.sh api on :8787) and never
# starts or stops a server; otherwise a throwaway Worker with a fresh D1 is started like for e2e.
cmd_seed() {
  local api="${URKEY_SEED_API:-}" out="$ROOT/target/test-account.txt"
  if [[ -n "$api" ]]; then
    use_xcode
    curl -sf --noproxy '*' -o /dev/null -m 3 "${api%/}/v1/health" || die "no API answers at $api (start it: scripts/dev.sh api)"
  else
    start_worker
    api="http://localhost:$E2E_PORT"
  fi
  build_if_needed
  mkdir -p "$ROOT/target"
  rm -f "$out"
  step "seeding a fake demo account on $api"
  (cd "$ROOT/apps/apple/UrkeyKit" && URKEY_E2E_API="${api%/}" URKEY_SEED_OUT="$out" swift test --filter SeedDemoAccount >/dev/null 2>&1) \
    || { warn "re-running to show the failure"; (cd "$ROOT/apps/apple/UrkeyKit" && URKEY_E2E_API="${api%/}" URKEY_SEED_OUT="$out" swift test --filter SeedDemoAccount 2>&1 | grep -E 'error|Issue|failed|✘' | head -20 >&2); die "seeding failed"; }
  [[ -s "$out" ]] || die "the seed test wrote no file"
  ok "fake demo account written to $out"
  echo "$out"
}

APP_PROJECT="$ROOT/apps/apple/Urkey.xcodeproj"
APP_DERIVED="$ROOT/target/apple/DerivedData-Urkey" # tests and renders
APP_DERIVED_DEV="$ROOT/target/apple/DerivedData-Dev" # the app for hand testing

# server_of_build: the server built into an app for real use, from the environment or the git-ignored deploy.env.
server_of_build() {
  local origin="${URKEY_API_ORIGIN:-}"
  [[ -n "$origin" || ! -f "$ROOT/deploy.env" ]] || origin=$(sed -n 's/^URKEY_API_ORIGIN=//p' "$ROOT/deploy.env" | tail -1 | tr -d "\"'")
  [[ "$origin" =~ ^https://[a-z0-9.-]+(:[0-9]+)?$ ]] || die "set URKEY_API_ORIGIN (or deploy.env) to the server of this app: https://host, nothing after it"
  echo "$origin"
}

# Touch ID unlock needs a Keychain that macOS gives only to an app signed with an Apple team (ADR 0021, Q-N5-9). The app finds
# out by itself which kind it is (Bootstrap.swift) and shows the matching settings.
cmd_app_touch_id() {
  use_xcode
  local config="$ROOT/apps/apple/Config/Local.xcconfig" derived="$ROOT/target/apple/DerivedData-Signed" out="$ROOT/target/apple/app-touch-id"
  local origin app expires
  grep -Eq '^DEVELOPMENT_TEAM = *[A-Z0-9]{10} *$' "$config" 2>/dev/null \
    || die "Touch ID unlock needs your Apple team: copy Config/Local.xcconfig.example to Local.xcconfig and fill it in (docs/operations/alpha.md), or use --no-touch-id"
  origin=$(server_of_build)
  cmd_build # always: a debug or older Rust core may be lying there
  step "UrKey.app with Touch ID unlock (signed with your Apple team)"
  # Release: its keys can only go to the protected Keychain. Without get-task-allow no other program can read its memory.
  env -u MACOSX_DEPLOYMENT_TARGET -u IPHONEOS_DEPLOYMENT_TARGET \
    xcodebuild build -quiet -project "$APP_PROJECT" -scheme Urkey -configuration Release \
    -destination 'platform=macOS' -derivedDataPath "$derived" -allowProvisioningUpdates -allowProvisioningDeviceRegistration \
    CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO URKEY_API_ORIGIN="$origin" || die "the app did not build"
  app="$derived/Build/Products/Release/Urkey.app"
  codesign --verify --deep --strict "$app" || die "the signature is not valid"
  [[ -n "$(plutil -extract URKEY_KEYCHAIN_GROUP raw "$app/Contents/Info.plist" 2>/dev/null)" ]] || die "Local.xcconfig sets no URKEY_KEYCHAIN_GROUP: this app could not unlock with Touch ID"
  ! codesign -d --entitlements - --xml "$app" 2>/dev/null | grep -q 'get-task-allow' || die "get-task-allow must not be in an app for real use"
  put_app "$app" "$out"
  expires=$(security cms -D -i "$app/Contents/embedded.provisionprofile" 2>/dev/null | plutil -extract ExpirationDate raw - 2>/dev/null) || expires=""
  [[ -z "$expires" ]] || ok "it opens until $expires; build it again before then (your vault stays)"
}

cmd_app_no_touch_id() {
  build_public_app
  put_app "$PUBLIC_APP" "$ROOT/target/apple/app-no-touch-id"
  ok "without Touch ID unlock; it never expires"
}

# put_app <app> <folder>: the finished app, as UrKey.app, in a folder that holds nothing else.
put_app() {
  rm -rf "$2/UrKey.app"
  mkdir -p "$2"
  ditto "$1" "$2/UrKey.app"
  ok "$2/UrKey.app"
}

# The macOS app for hand testing, "UrKey Dev". It never shares anything with the UrKey someone really uses: its own bundle id
# (so its own sandbox, settings and Keychain items, Bootstrap.swift), no shared groups whatever Local.xcconfig says, and only
# the local API. Without the groups it has no Touch ID unlock.
# UrKey Dev: own bundle id and data, ad-hoc signed, the local API. URKEY_DEV_APP compiles in the demo account
# (DemoAccount.swift); no other app may have it (check_public_app).
cmd_app() {
  case "$TOUCH_ID" in
    yes) cmd_app_touch_id; return ;;
    no) cmd_app_no_touch_id; return ;;
  esac
  use_xcode
  build_if_needed
  step "UrKey Dev (macOS, for testing, with its own data)"
  local app="$APP_DERIVED_DEV/Build/Products/Debug/Urkey.app" entitlements="$ROOT/target/apple/UrkeyDev.entitlements"
  mkdir -p "$ROOT/target/apple"
  cp "$ROOT/apps/apple/Config/Urkey.entitlements" "$entitlements"
  # The app is sandboxed: it may read this one file of the checkout.
  /usr/libexec/PlistBuddy \
    -c 'Add :com.apple.security.temporary-exception.files.absolute-path.read-only array' \
    -c "Add :com.apple.security.temporary-exception.files.absolute-path.read-only:0 string $ROOT/target/test-account.txt" "$entitlements"
  # The Rust builds export both deployment targets; xcodebuild refuses to see them together.
  env -u MACOSX_DEPLOYMENT_TARGET -u IPHONEOS_DEPLOYMENT_TARGET \
    xcodebuild build -quiet -project "$APP_PROJECT" -scheme Urkey -configuration Debug \
    -destination 'platform=macOS' -derivedDataPath "$APP_DERIVED_DEV" \
    PRODUCT_BUNDLE_IDENTIFIER=dev.urkey.app.dev INFOPLIST_KEY_CFBundleDisplayName="UrKey Dev" \
    CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= PROVISIONING_PROFILE_SPECIFIER= \
    CODE_SIGN_ENTITLEMENTS="$entitlements" SWIFT_ACTIVE_COMPILATION_CONDITIONS='DEBUG URKEY_DEV_APP' \
    URKEY_KEYCHAIN_GROUP= URKEY_APP_GROUP= URKEY_API_ORIGIN=http://localhost:8787 || die "the app did not build"
  check_dev_app "$app"
  ok "built $app"
}

# The automatic sign-in of `scripts/dev.sh mac --demo` (DemoAccountTests.swift), in memory, with the seeded account.
cmd_demo_test() {
  local f="$ROOT/target/test-account.txt"
  [[ -f "$f" ]] || die "no demo account yet: run scripts/dev.sh seed first"
  use_xcode
  build_if_needed
  step "demo account tests"
  TEST_RUNNER_URKEY_DEMO_ACCOUNT_TEXT="$(<"$f")" env -u MACOSX_DEPLOYMENT_TARGET -u IPHONEOS_DEPLOYMENT_TARGET \
    xcodebuild test -project "$APP_PROJECT" -scheme Urkey -configuration Debug \
    -only-testing:UrkeyTests/onlyASeededAccountOnTheLocalApiIsADemoAccount\(\) \
    -only-testing:UrkeyTests/theDemoAccountSignsInAndUnlocksByItself\(\) \
    -destination 'platform=macOS' -derivedDataPath "$ROOT/target/apple/DerivedData-DevTests" \
    CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= PROVISIONING_PROFILE_SPECIFIER= \
    CODE_SIGN_ENTITLEMENTS= URKEY_KEYCHAIN_GROUP= URKEY_APP_GROUP= SWIFT_ACTIVE_COMPILATION_CONDITIONS='DEBUG URKEY_DEV_APP' 2>&1 \
    | grep -E '✔|✘|error:|TEST (SUCCEEDED|FAILED)'; [[ ${PIPESTATUS[0]} -eq 0 ]] || die "the demo account tests failed"
  ok "demo account tests passed"
}

# Refuses a test app that could open the data of the real one.
check_dev_app() {
  local plist="$1/Contents/Info.plist"
  [[ "$(plutil -extract CFBundleIdentifier raw "$plist")" == dev.urkey.app.dev ]] || die "the test app has the bundle id of the real one"
  [[ -z "$(plutil -extract URKEY_APP_GROUP raw "$plist" 2>/dev/null)$(plutil -extract URKEY_KEYCHAIN_GROUP raw "$plist" 2>/dev/null)" ]] \
    || die "the test app names the shared groups of the real one"
  ! codesign -d --entitlements - --xml "$1" 2>/dev/null | grep -Eq 'application-groups|keychain-access-groups' \
    || die "the test app is allowed into the shared groups of the real one"
}

# The public Mac download (docs/operations/release.md). Built from `git archive HEAD` in a temporary folder, so
# Local.xcconfig (team id) and uncommitted work can never get into it. The app's server is URKEY_API_ORIGIN, from the
# environment or the git-ignored deploy.env; people can still choose their own server in the app.
# It is the Debug configuration: only that one can keep its keys without an Apple team id (native-apps.md §2.2; Release
# never falls back). It is optimized, universal, stripped, uses the hardened runtime and carries no get-task-allow.
DMG_TMP=""
PUBLIC_APP="" # set by build_public_app
PUBLIC_VERSION=""
build_public_app() {
  use_xcode
  local version v app origin
  origin=$(server_of_build)
  [[ -z "$(git -C "$ROOT" status --porcelain)" ]] || die "commit your changes first: this app is built from HEAD"
  version=$(sed -n 's/^MARKETING_VERSION = //p' "$ROOT/apps/apple/Config/Base.xcconfig")
  for v in "$(sed -n 's/^version = "\(.*\)"/\1/p' "$ROOT/Cargo.toml" | head -1)" \
           "$(sed -n 's/^  "version": "\(.*\)",/\1/p' "$ROOT/apps/web/package.json")"; do
    [[ "$v" == "$version" ]] || die "versions differ: the Mac app has $version, Cargo.toml or apps/web/package.json has $v"
  done
  DMG_TMP=$(cd "$(mktemp -d)" && pwd -P)
  trap 'rm -rf "$DMG_TMP"' EXIT
  mkdir -p "$DMG_TMP/src"
  git -C "$ROOT" archive HEAD | tar -x -C "$DMG_TMP/src"

  # No path of this Mac (it has the user name) in the binary.
  RUSTFLAGS="--remap-path-prefix=$HOME=/build --remap-path-prefix=$DMG_TMP=/build" "$DMG_TMP/src/scripts/apple.sh" build
  step "UrKey.app $version without an Apple account"
  env -u MACOSX_DEPLOYMENT_TARGET -u IPHONEOS_DEPLOYMENT_TARGET \
    xcodebuild build -quiet -project "$DMG_TMP/src/apps/apple/Urkey.xcodeproj" -scheme Urkey -configuration Debug \
    -destination 'generic/platform=macOS' -derivedDataPath "$DMG_TMP/dd" \
    ONLY_ACTIVE_ARCH=NO ENABLE_DEBUG_DYLIB=NO CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO SWIFT_OPTIMIZATION_LEVEL=-O \
    SWIFT_COMPILATION_MODE=wholemodule ENABLE_TESTABILITY=NO DEPLOYMENT_POSTPROCESSING=YES STRIP_STYLE=all \
    URKEY_API_ORIGIN="$origin" \
    || die "the app did not build"
  app="$DMG_TMP/dd/Build/Products/Debug/Urkey.app"
  add_licenses "$app" "$DMG_TMP/src"
  check_public_app "$app" "$version" "$origin"
  PUBLIC_APP="$app" PUBLIC_VERSION="$version"
}

cmd_dmg() {
  local version app dmg out="$ROOT/target/release-mac"
  build_public_app
  app="$PUBLIC_APP" version="$PUBLIC_VERSION"

  step "DMG"
  mkdir -p "$out"
  dmg="$out/UrKey-$version.dmg"
  rm -f "$dmg" "$out/SHA256SUMS"
  "$DMG_TMP/src/scripts/release/dmg.sh" "$app" "UrKey $version" "$dmg" || die "the DMG was not made"
  (cd "$out" && shasum -a 256 "UrKey-$version.dmg" >SHA256SUMS && cat SHA256SUMS)
  ok "$dmg, built from $(git -C "$ROOT" rev-parse --short HEAD)"
}

# add_licenses <app> <source>: the licenses travel inside the app, so they are in every copy, also the installer's. The app is
# signed again afterwards, ad-hoc and with the same entitlements and hardened runtime (check_public_app looks at the result).
add_licenses() {
  cp "$2/LICENSE" "$1/Contents/Resources/LICENSE.txt"
  python3 "$2/scripts/release/third_party_licenses.py" "$2" "$1/Contents/Resources/Third-party licenses.txt"
  codesign --force --sign - --preserve-metadata=identifier,entitlements,flags,runtime "$1" 2>/dev/null || die "the app could not be signed again"
}

# check_public_app <app> <version> <server>: what must be true of an app that strangers download.
check_public_app() {
  local app=$1 bin="$1/Contents/MacOS/Urkey" info ents
  codesign --verify --deep --strict "$app" || die "the signature is not valid"
  info=$(codesign -dvv "$app" 2>&1)
  grep -q 'Signature=adhoc' <<<"$info" || die "the app must be ad-hoc signed (a personal certificate names its owner)"
  grep -q 'flags=.*runtime' <<<"$info" || die "the hardened runtime is off"
  ents=$(codesign -d --entitlements - --xml "$app" 2>/dev/null)
  grep -q 'app-sandbox' <<<"$ents" || die "the app sandbox is off"
  ! grep -q 'get-task-allow' <<<"$ents" || die "get-task-allow must not be in a public build"
  [[ -s "$app/Contents/Resources/LICENSE.txt" && -s "$app/Contents/Resources/Third-party licenses.txt" ]] || die "the licenses are missing"
  [[ ! -e "$app/Contents/embedded.provisionprofile" ]] || die "a provisioning profile names this Mac"
  [[ "$(lipo -archs "$bin" | tr ' ' '\n' | sort | xargs)" == "arm64 x86_64" ]] || die "the app must run on Apple silicon and Intel"
  [[ "$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")" == "$2" ]] || die "wrong version in the app"
  [[ "$(plutil -extract URKEY_API_ORIGIN raw "$app/Contents/Info.plist")" == "$3" ]] || die "the app has the wrong server"
  ! grep -rqaF -e "$HOME" -e "$(id -un)/" "$app" || die "a path of this Mac is in the app: $(grep -rlaF -e "$HOME" -e "$(id -un)/" "$app" | head -3)"
  ! grep -rqaF UrkeyDemoAccount "$app" || die "the demo sign-in of UrKey Dev is in the app"
  ok "ad-hoc signed, hardened, sandboxed, universal; the right server; no profile or path of this Mac"
}

APP_DERIVED_IOS="$ROOT/target/apple/DerivedData-Urkey-iOS"

# The iOS app for a simulator, ad-hoc signed (no Apple account; the simulator honours the Keychain
# access group and App Group entitlements of an ad-hoc build, ios-app.md §4.3). Then the app-hosted
# tests (UrkeyTests) on the simulator, which check exactly that.
cmd_ios() {
  use_xcode
  build_if_needed
  local sim
  sim=$(simulator_id) || die "no iPhone simulator available (Xcode › Settings › Components)"
  step "Urkey.app (iOS simulator, ad-hoc signed)"
  env -u MACOSX_DEPLOYMENT_TARGET -u IPHONEOS_DEPLOYMENT_TARGET \
    xcodebuild build -quiet -project "$APP_PROJECT" -scheme Urkey -configuration Debug \
    -destination "id=$sim" -derivedDataPath "$APP_DERIVED_IOS" || die "the iOS app did not build"
  ok "built $APP_DERIVED_IOS/Build/Products/Debug-iphonesimulator/Urkey.app"
  step "app-hosted tests on the iOS simulator"
  local RESULT="$ROOT/target/apple/ios-hosted.xcresult"
  rm -rf "$RESULT"
  env -u MACOSX_DEPLOYMENT_TARGET -u IPHONEOS_DEPLOYMENT_TARGET \
    xcodebuild test -project "$APP_PROJECT" -scheme Urkey -configuration Debug -only-testing:UrkeyTests \
    -destination "id=$sim" -derivedDataPath "$APP_DERIVED_IOS" -resultBundlePath "$RESULT" 2>&1 \
    | grep -E 'Test (Case|Suite).*(passed|failed|skipped)|✔ Test|✘ Test|➜ Test|error:|XCTSkip|Executed [0-9]+ test|TEST (SUCCEEDED|FAILED)' \
    && [[ ${PIPESTATUS[0]} -eq 0 ]] || die "iOS app-hosted tests failed"
  ok "iOS app built and app-hosted tests passed on the simulator"
}

# UI tests drive the real app through the accessibility API. macOS asks once to let the test runner
# control the computer (System Settings › Privacy & Security › Accessibility). With --ios they run
# on an iPhone simulator instead (UrkeyUITests/iOS), with the Simulator window opened so you can watch; no screenshots are taken or attached either way.
# The Worker allows 10 new accounts an hour and the full macOS run makes 11, so its last class runs against a fresh Worker.
cmd_uitest() {
  start_worker
  build_if_needed
  local destination derived result only=() last=UrkeyUITests/VaultUITests
  if [[ $IOS -eq 1 ]]; then
    local sim
    sim=$(simulator_id) || die "no iPhone simulator available (Xcode › Settings › Components)"
    destination="id=$sim"; derived="$APP_DERIVED_IOS"; result="$ROOT/target/apple/uitest-ios.xcresult"
    only=(-only-testing:UrkeyUITests)
    step "iOS UI tests on the simulator"
    # Show the Simulator window so you can watch the tests run (set URKEY_HEADLESS=1 to skip).
    if [[ -z "${URKEY_HEADLESS:-}" ]]; then
      xcrun simctl boot "$sim" >/dev/null 2>&1 || true
      open -a Simulator --args -CurrentDeviceUDID "$sim" >/dev/null 2>&1 || true
      xcrun simctl bootstatus "$sim" -b >/dev/null 2>&1 || true
    fi
  else
    destination='platform=macOS'; derived="$APP_DERIVED"; result="$ROOT/target/apple/uitest.xcresult"
    step "app-hosted tests and UI tests"
  fi
  # URKEY_UITEST_ONLY=UrkeyUITests/IOSUITests/testName narrows the run while debugging a test.
  [[ -n "${URKEY_UITEST_ONLY:-}" ]] && only=(-only-testing:"$URKEY_UITEST_ONLY")
  if [[ $IOS -eq 0 && -z "${URKEY_UITEST_ONLY:-}" ]]; then
    run_app_tests "$destination" "$derived" "$result" "-skip-testing:$last"
    stop_e2e_worker
    start_worker
    result="${result%.xcresult}-2.xcresult"; only=("-only-testing:$last")
  fi
  run_app_tests "$destination" "$derived" "$result" ${only[@]+"${only[@]}"}
  if [[ $IOS -eq 1 ]]; then ok "iOS UI tests passed"; else ok "app-hosted tests and UI tests passed"; fi
}

# run_app_tests <destination> <derived data> <result bundle> [xcodebuild test selection...]
run_app_tests() {
  local destination=$1 derived=$2 result=$3
  shift 3
  rm -rf "$result"
  # TEST_RUNNER_ variables reach the UI test runner with the prefix removed.
  TEST_RUNNER_URKEY_UITEST_API="http://localhost:$E2E_PORT" \
    env -u MACOSX_DEPLOYMENT_TARGET -u IPHONEOS_DEPLOYMENT_TARGET \
    xcodebuild test -project "$APP_PROJECT" -scheme Urkey -configuration Debug "$@" \
    -destination "$destination" -derivedDataPath "$derived" -resultBundlePath "$result" 2>&1 \
    | grep -E 'Test (Case|Suite).*(passed|failed|skipped)|✔ Test|✘ Test|➜ Test|error:|XCTSkip|Executed [0-9]+ test|TEST (SUCCEEDED|FAILED)' \
    && [[ ${PIPESTATUS[0]} -eq 0 ]] || die "app tests failed"
}

# UI screenshots for design review (CLAUDE.md, UI verification): only the safe kinds. mac renders the
# app's own SwiftUI views offscreen (no window or screen capture; the test attaches the images to its
# result, and they are exported from there); ios drives the app on an iPhone simulator and saves
# the simulator's screen. Test data only; the outputs go to target/ui-shots/ (git-ignored).
SHOTS="$ROOT/target/ui-shots"

shots_mac() {
  use_xcode
  build_if_needed
  step "macOS offscreen renders (light and dark)"
  rm -rf "$SHOTS/mac" && mkdir -p "$SHOTS/mac"
  local log result="$ROOT/target/apple/shots-mac.xcresult" out="$ROOT/target/apple/shots-mac"
  log=$(mktemp)
  rm -rf "$result" "$out"
  TEST_RUNNER_URKEY_SCREENSHOT_DIR=1 env -u MACOSX_DEPLOYMENT_TARGET -u IPHONEOS_DEPLOYMENT_TARGET \
    xcodebuild test -project "$APP_PROJECT" -scheme Urkey -configuration Debug \
    "-only-testing:UrkeyTests/everyScreenRendersInLightAndDark()" \
    -destination 'platform=macOS' -derivedDataPath "$APP_DERIVED" -resultBundlePath "$result" >"$log" 2>&1 || { tail -30 "$log" >&2; rm -f "$log"; die "the render test failed"; }
  rm -f "$log"
  xcrun xcresulttool export attachments --path "$result" --output-path "$out" >/dev/null || die "could not export the images"
  # The manifest maps each exported file to the name the test gave it (plus an index and a UUID).
  python3 -I - "$out" "$SHOTS/mac" <<'PY' || die "the render test attached no images"
import json, re, shutil, sys
out, shots = sys.argv[1:]
files = [a for t in json.load(open(f"{out}/manifest.json")) for a in t["attachments"]]
for a in files:
    name = re.sub(r"_\d+_[0-9A-F-]{36}(?=\.png$)", "", a["suggestedHumanReadableName"])
    shutil.copy(f"{out}/{a['exportedFileName']}", f"{shots}/{name}")
sys.exit(not files)
PY
  ok "$(ls "$SHOTS/mac" | wc -l | tr -d ' ') macOS images in target/ui-shots/mac"
}

shots_ios() {
  start_worker
  build_if_needed
  local sim result="$ROOT/target/apple/shots-ios.xcresult"
  sim=$(simulator_id) || die "no iPhone simulator available (Xcode › Settings › Components)"
  step "iOS simulator screenshots (light and dark)"
  rm -rf "$SHOTS/ios" "${result%.xcresult}"-*.xcresult && mkdir -p "$SHOTS/ios"
  # Attachments are kept only for this run (explicit keepAlways in the test); the scheme stays keepNever.
  # The simulator's appearance is set here, one test per appearance.
  xcrun simctl boot "$sim" >/dev/null 2>&1 || true
  xcrun simctl bootstatus "$sim" -b >/dev/null 2>&1 || true
  local mode
  for mode in light dark; do
    xcrun simctl ui "$sim" appearance "$mode"
    local test
    [[ $mode == light ]] && test=testLight || test=testDark
    TEST_RUNNER_URKEY_UITEST_API="http://localhost:$E2E_PORT" TEST_RUNNER_URKEY_SHOTS_DIR="$SHOTS/ios" \
      env -u MACOSX_DEPLOYMENT_TARGET -u IPHONEOS_DEPLOYMENT_TARGET \
      xcodebuild test -project "$APP_PROJECT" -scheme Urkey -configuration Debug \
      -only-testing:"UrkeyUITests/ScreenshotUITests/$test" \
      -destination "id=$sim" -derivedDataPath "$APP_DERIVED_IOS" -resultBundlePath "${result%.xcresult}-$mode.xcresult" 2>&1 \
      | grep -E 'Test (Case|Suite).*(passed|failed|skipped)|✔ Test|✘ Test|error:|XCTSkip|Executed [0-9]+ test|TEST (SUCCEEDED|FAILED)' \
      && [[ ${PIPESTATUS[0]} -eq 0 ]] || { xcrun simctl ui "$sim" appearance light >/dev/null 2>&1 || true; die "the iOS screenshot test ($mode) failed"; }
  done
  xcrun simctl ui "$sim" appearance light >/dev/null 2>&1 || true
  # Fallback: the images are also attached to the result bundle; export them if none were written directly.
  if ! ls "$SHOTS/ios"/*.png >/dev/null 2>&1; then
    for mode in light dark; do
      xcrun xcresulttool export attachments --path "${result%.xcresult}-$mode.xcresult" --output-path "$SHOTS/ios" >/dev/null 2>&1 || true
    done
  fi
  ls "$SHOTS/ios"/*.png >/dev/null 2>&1 || die "no iOS images were produced"
  ok "$(ls "$SHOTS/ios"/*.png | wc -l | tr -d ' ') iOS images in target/ui-shots/ios"
}

cmd_shots() {
  case "$SHOTS_WHAT" in
    mac) shots_mac ;;
    ios) shots_ios ;;
    all) shots_mac; shots_ios ;;
    *) die "usage: apple.sh shots [mac|ios|all] [--debug]" ;;
  esac
  cat >"$SHOTS/README.txt" <<EOT
UI screenshots for design review, made by: scripts/apple.sh shots [mac|ios|all] --debug
Test data only (made-up accounts, items and kit). Git-ignored (target/).

mac/  Offscreen renders of the macOS app's own SwiftUI views in an AppKit hosting view
      (apps/apple/UrkeyTests/ScreenshotTests.swift), light and dark: NN-name-light.png / -dark.png.
      Nothing is captured from the screen: no window, desktop or video capture.
      Screens: welcome, create, sign in, recovery, Emergency Kit, lock, revoked, vault list,
      login (TOTP, revealed), note, SSH key, editor, generator, needs attention, settings
      (General, Security, Devices, Activity, About), with a toast.
ios/  Screenshots of the iPhone simulator screen (apps/apple/UrkeyUITests/iOS/ScreenshotUITests.swift),
      light and dark, a fresh account per appearance: NN-name-light.png / -dark.png.
      Screens: welcome, create, Emergency Kit, empty vault, settings list and pages, editors,
      generator, item details, toast, vault list, new-item menu, search, lock and lock error.
      AutoFill cannot be driven and is not captured.
Generated: $(date -u +%Y-%m-%dT%H:%M:%SZ)
EOT
  ok "wrote $SHOTS/README.txt"
}

# The tests need the xcframework and bindings; build them if they are missing.
build_if_needed() {
  [[ -d "$XCF" && -f "$GEN/urkey_ffi.swift" ]] || cmd_build
}

PROFILE=release
IOS=0
TOUCH_ID= # app: yes, no, or empty for the development build
SHOTS_WHAT=all
cmd=${1:-}
shift || true
for a in "$@"; do
  case "$a" in
    mac|ios|all) SHOTS_WHAT=$a ;;
    --debug) PROFILE=debug ;;
    --ios) IOS=1 ;;
    --touch-id) TOUCH_ID=yes ;;
    --no-touch-id) TOUCH_ID=no ;;
    *) die "unknown option: $a" ;;
  esac
done
[[ -z "$TOUCH_ID" || "$cmd" == app ]] || die "--touch-id and --no-touch-id belong to: scripts/apple.sh app"
case "$cmd" in
  build) cmd_build ;;
  lint) cmd_lint ;;
  e2e) cmd_e2e ;;
  seed) cmd_seed ;;
  demo-test) cmd_demo_test ;;
  app) cmd_app ;;
  dmg) cmd_dmg ;;
  ios) cmd_ios ;;
  uitest) cmd_uitest ;;
  shots) cmd_shots ;;
  test) cmd_test ;;
  *) sed -n '2,/^set /{/^#/p;}' "$0"; exit 1 ;;
esac
