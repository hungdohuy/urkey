#!/bin/sh
# Installs UrKey on a Mac. Every UrKey web app serves this file at /install.sh:
#
#   curl -fsSL https://YOUR_URKEY_SITE/install.sh | sh               the terminal command, urk
#   curl -fsSL https://YOUR_URKEY_SITE/install.sh | sh -s -- app     the Mac app
#   curl -fsSL https://YOUR_URKEY_SITE/install.sh | sh -s -- app urk both
#
# It downloads the files of one GitHub release and checks them against the checksums below. It never uses sudo and writes only
# UrKey.app and urk. In a terminal it asks at the end whether to open UrKey. Settings (environment):
#   URKEY_APP_DIR        folder for UrKey.app (default: /Applications, or ~/Applications if that is not writable)
#   URKEY_INSTALL_DIR    folder for urk (default: ~/.local/bin)
#   NO_COLOR             any value: no colors (there are none outside a terminal)
#   URKEY_DOWNLOAD_BASE  another place for the downloads, e.g. a mirror; the checksums stay the same
#
# The version and checksums are set with each release (docs/operations/release.md in the source code).
VERSION=0.1.4
URK_SHA256=2e79471f78726185c6481191c073bc7899fad0f8474f5a72069d1541fff06566
APP_SHA256=5823398b7563e3f101a4a2d8e2092627cf6851a70e3bc16fb594133114a8b628

set -eu

say() { printf '%s\n' "$@"; }

# Colors for people only, never in a log.
bold='' dim='' blue='' green='' red='' off=''
if [ -t 1 ] && [ -t 2 ] && [ -z "${NO_COLOR:-}" ] && [ "${TERM:-dumb}" != dumb ]; then
  esc=$(printf '\033')
  bold="${esc}[1m" dim="${esc}[2m" blue="${esc}[1;34m" green="${esc}[32m" red="${esc}[1;31m" off="${esc}[0m"
fi
step() { say "" "$blue==>$off $bold$*$off"; }
ok() { say "    ${green}✓$off $*"; }
note() { say "    $dim$*$off"; }
die() { printf '%s\n' "$off${red}UrKey:$off $*" >&2; exit 1; }

cleanup() {
  [ -z "${mounted:-}" ] || hdiutil detach -quiet "$tmp/dmg" || hdiutil detach -quiet -force "$tmp/dmg" || true
  [ -z "${new:-}" ] || rm -rf "$new"
  [ -z "${tmp:-}" ] || { rm -f "$tmp/urk" "$tmp"/*.tar.gz "$tmp"/*.dmg; rmdir "$tmp/dmg" "$tmp" 2>/dev/null || true; }
}

# fetch <file> <sha256>: into $tmp, or stop
fetch() {
  step "Downloading $1"
  note "from $base"
  # A progress bar for people; nothing but errors in a log or for an AI agent.
  if [ -t 2 ]; then bar=--progress-bar; else bar=-sS; fi
  printf %s "$green" >&2 # the bar's color
  curl -fL "$bar" --proto '=https,file' --proto-redir '=https' --tlsv1.2 -o "$tmp/$1" "$base/$1" || die "the download failed: $base/$1"
  printf %s "$off" >&2
  ok "$(wc -c <"$tmp/$1" | awk '{ printf "%.1f MB", $1 / 1000000 }') downloaded"

  step "Checking the download"
  note "expected SHA-256  $2"
  got=$(shasum -a 256 "$tmp/$1" | cut -d ' ' -f 1)
  [ "$got" = "$2" ] || die "the checksum of $1 is wrong, so it was not installed. Expected $2, got $got"
  note "received SHA-256  $got"
  ok "the checksums match"
}

bundle() { plutil -extract "$2" raw "$1/Contents/Info.plist" 2>/dev/null || true; }

install_app() {
  step "Checking this Mac"
  major=$(sw_vers -productVersion | cut -d . -f 1)
  [ "$major" -ge 26 ] || die "the Mac app needs macOS 26 or newer"
  ok "macOS $(sw_vers -productVersion)"
  dir="${URKEY_APP_DIR:-/Applications}"
  [ -n "${URKEY_APP_DIR:-}" ] || [ -w "$dir" ] || dir="$HOME/Applications"
  case "$dir" in /*) ;; *) die "URKEY_APP_DIR must be a full path" ;; esac
  app="$dir/UrKey.app"
  if [ -e "$app" ] || [ -L "$app" ]; then
    # Replace UrKey only, never something else with its name.
    [ ! -L "$app" ] && [ "$(bundle "$app" CFBundleIdentifier)" = dev.urkey.app ] || die "$app is not UrKey; move it away first"
    ! pgrep -qf "^$app/Contents/MacOS/" || die "UrKey is open. Quit it (also from the menu bar) and run this again"
    old=$(bundle "$app" CFBundleShortVersionString)
    ok "UrKey $old is installed and not open; it will be replaced. Your vault stays"
  else
    old=
    ok "UrKey is not in $dir yet"
  fi

  fetch "UrKey-$VERSION.dmg" "$APP_SHA256"

  step "Checking the app"
  mkdir "$tmp/dmg"
  hdiutil attach -quiet -nobrowse -readonly -mountpoint "$tmp/dmg" "$tmp/UrKey-$VERSION.dmg" </dev/null || die "the DMG does not open"
  mounted=1
  ok "disk image opened"
  codesign --verify --deep --strict "$tmp/dmg/UrKey.app" 2>/dev/null || die "the app in the DMG is damaged"
  ok "the app is complete and unchanged"
  [ "$(bundle "$tmp/dmg/UrKey.app" CFBundleShortVersionString)" = "$VERSION" ] || die "the DMG has another version"
  ok "it is version $VERSION"

  step "Installing UrKey $VERSION"
  mkdir -p "$dir" || die "cannot create $dir"
  new="$dir/.UrKey-new-$$.app"
  ditto "$tmp/dmg/UrKey.app" "$new" || die "cannot write to $dir"
  ok "copied to $dir"
  if [ -e "$app" ]; then
    # The vault is not in the app, so it stays.
    rm -rf "$app" || die "macOS did not let this terminal replace $app. Move it to the Trash yourself and run this again"
    ok "removed version $old"
  fi
  mv "$new" "$app"
  new=
  hdiutil detach -quiet "$tmp/dmg" && mounted=
  ok "${bold}Installed UrKey $VERSION$off: $app"
  say "" "This alpha is not notarized by Apple. If macOS blocks it: System Settings › Privacy & Security › Open Anyway."
}

install_urk() {
  dir="${URKEY_INSTALL_DIR:-$HOME/.local/bin}"
  case "$dir" in /*) ;; *) die "URKEY_INSTALL_DIR must be a full path" ;; esac
  [ ! -d "$dir/urk" ] || die "$dir/urk is a folder; choose another place with URKEY_INSTALL_DIR"

  fetch "urk-$VERSION-macos.tar.gz" "$URK_SHA256"

  step "Checking urk"
  tar -xzf "$tmp/urk-$VERSION-macos.tar.gz" -C "$tmp" urk
  [ "$("$tmp/urk" --version)" = "urk $VERSION" ] || die "the downloaded urk does not start on this Mac; it was not installed"
  ok "it starts on this Mac and is version $VERSION"

  step "Installing urk $VERSION"
  if [ -e "$dir/urk" ]; then note "replacing the urk that is there"; fi
  mkdir -p "$dir" || die "cannot create $dir"
  new="$dir/.urk-new-$$"
  cp "$tmp/urk" "$new" || die "cannot write to $dir"
  chmod 755 "$new"
  mv -f "$new" "$dir/urk" # in one step: an urk that is running is not disturbed
  new=
  ok "${bold}Installed urk $VERSION$off: $dir/urk"

  found=$(command -v urk || true)
  if [ -z "$found" ]; then
    say ""
    say "Your shell does not look in that folder yet. Add this line to ~/.zshrc and open a new terminal:"
    say "  export PATH=\"$dir:\$PATH\""
  elif [ "$found" != "$dir/urk" ]; then
    say ""
    say "Note: your shell finds another urk first: $found"
  fi
  if [ -f "$HOME/Library/LaunchAgents/dev.urkey.agent.plist" ]; then
    say ""
    say "If your SSH agent runs from this urk, restart it to use the new version:"
    say "  launchctl kickstart -k gui/$(id -u)/dev.urkey.agent"
  fi
  say ""
  say "${bold}Next, to use urk:$off"
  say "  urk init --server https://YOUR_SERVER        the address of its API"
  say "  urk login --email you@example.com            if you have an account"
  say "  urk account create --email you@example.com   if you have a setup code"
}

# The script itself comes in on stdin (`curl | sh`), so the answer is read from the terminal.
offer_to_open() {
  if [ -t 1 ] && (: </dev/tty) 2>/dev/null; then
    say ""
    printf %s "${bold}Open UrKey now?$off [Y/n] "
    read -r answer </dev/tty || answer=n
    case "$answer" in
      '' | [Yy]*)
        open "$app" || die "UrKey is installed but did not open: $app"
        ok "UrKey is opening"
        return
        ;;
    esac
  fi
  say "" "Open UrKey from Applications, or with:" "  open \"$app\""
}

# Everything is in functions that the last line calls, so a download that stops halfway runs nothing.
main() {
  [ $# -gt 0 ] || set -- urk
  for part; do
    case "$part" in app | urk) ;; *) die "unknown part: $part. Use app, urk or both" ;; esac
  done
  # Elsewhere urk keeps its keys in a plain file, which is for development only.
  [ "$(uname -s)" = Darwin ] || die "this installer is for macOS. On Linux urk is for development only: build it from source, see https://github.com/hungdohuy/urkey#command-line"
  : "${HOME:?HOME is not set}"
  base="${URKEY_DOWNLOAD_BASE:-https://github.com/hungdohuy/urkey/releases/download/v$VERSION}"
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/urkey-install.XXXXXX")
  trap cleanup EXIT
  trap 'exit 1' HUP INT TERM PIPE

  say "${bold}UrKey installer$off, version $VERSION"
  app=
  for part; do
    "install_$part"
  done
  [ -z "$app" ] || offer_to_open
}

main "$@"
