#!/bin/bash
# ZoomDNZ installer: checks requirements, installs what is missing, builds the app and puts it in /Applications.
#
#   curl -fsSL https://raw.githubusercontent.com/1kenz/ZoomDNZ/main/install.sh | bash
#
# Options:  --no-open   do not launch the app afterwards
#           --uninstall remove /Applications/ZoomDNZ.app
#
# The app is built on this Mac from source, so no downloaded binary is ever run and Gatekeeper has nothing to block.
set -euo pipefail

REPO="1kenz/ZoomDNZ"
BRANCH="main"
APP_NAME="ZoomDNZ"
DEST="${ZOOMDNZ_DEST:-/Applications/$APP_NAME.app}"
MIN_MACOS=14
MIN_SWIFT_MAJOR=5; MIN_SWIFT_MINOR=9
OPEN_AFTER=1

say()  { printf '\n\033[1m==> %s\033[0m\n' "$*"; }
note() { printf '    %s\n' "$*"; }
fail() { printf '\n\033[31mError:\033[0m %s\n' "$*" >&2; exit 1; }

for arg in "$@"; do
  case "$arg" in
    --no-open) OPEN_AFTER=0 ;;
    --uninstall)
      say "Removing $DEST"
      pkill -x "$APP_NAME" 2>/dev/null || true
      if [ -e "$DEST" ]; then rm -rf "$DEST" 2>/dev/null || sudo rm -rf "$DEST"; fi
      note "Done. You can also remove ZoomDNZ from System Settings > Privacy & Security > Screen & System Audio Recording."
      exit 0 ;;
    -h|--help) sed -n '2,11p' "$0"; exit 0 ;;
    *) fail "Unknown option: $arg" ;;
  esac
done

# --- 1. This Mac ---------------------------------------------------------------------------
say "Checking this Mac"
[ "$(uname -s)" = "Darwin" ] || fail "ZoomDNZ runs on macOS only."
MACOS_VERSION="$(sw_vers -productVersion)"
MACOS_MAJOR="${MACOS_VERSION%%.*}"
[ "$MACOS_MAJOR" -ge "$MIN_MACOS" ] || fail "macOS $MIN_MACOS or later is required (this Mac has $MACOS_VERSION). Update in System Settings > General > Software Update."
note "macOS $MACOS_VERSION, $(uname -m)"

if ! ping -c 1 -t 5 github.com >/dev/null 2>&1 && ! curl -fsSI --max-time 10 https://github.com >/dev/null 2>&1; then
  fail "Cannot reach github.com. Check the internet connection and run the installer again."
fi

# --- 2. Command Line Tools (compiler) --------------------------------------------------------
swift_ok() {
  command -v swift >/dev/null 2>&1 || return 1
  local v major minor
  v="$(swift --version 2>/dev/null | sed -n 's/.*Swift version \([0-9]*\)\.\([0-9]*\).*/\1 \2/p' | head -1)"
  [ -n "$v" ] || return 1
  major="${v% *}"; minor="${v#* }"
  [ "$major" -gt "$MIN_SWIFT_MAJOR" ] || { [ "$major" -eq "$MIN_SWIFT_MAJOR" ] && [ "$minor" -ge "$MIN_SWIFT_MINOR" ]; }
}

say "Checking the Swift compiler"
if ! xcode-select -p >/dev/null 2>&1 || ! swift_ok; then
  if xcode-select -p >/dev/null 2>&1; then
    fail "The installed Command Line Tools are too old (Swift $MIN_SWIFT_MAJOR.$MIN_SWIFT_MINOR or newer is needed). Update them in System Settings > General > Software Update, or run: sudo rm -rf /Library/Developer/CommandLineTools && xcode-select --install - then run this installer again."
  fi
  note "Apple's Command Line Tools are missing. Installing them now."
  note "A window will open: click Install, accept the license and wait. This takes 5-15 minutes."
  xcode-select --install >/dev/null 2>&1 || true
  waited=0
  until xcode-select -p >/dev/null 2>&1 && swift_ok; do
    sleep 10; waited=$((waited + 10))
    [ $((waited % 120)) -eq 0 ] && note "Still waiting for the Command Line Tools... (${waited}s)"
    [ "$waited" -lt 3600 ] || fail "The Command Line Tools were not installed within an hour. Install them from Software Update or run: xcode-select --install"
  done
fi
# A leftover license prompt of a full Xcode would make every swift command fail.
if ! swift --version >/dev/null 2>&1; then
  fail "Swift does not run. If Xcode is installed, open it once and accept the license, or run: sudo xcodebuild -license accept"
fi
note "$(swift --version 2>&1 | head -1)"

# --- 3. Source -------------------------------------------------------------------------------
say "Getting the source"
SELF_DIR=""
if [ -n "${BASH_SOURCE[0]:-}" ] && [ -f "${BASH_SOURCE[0]}" ]; then SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"; fi
WORK=""
cleanup() { [ -n "$WORK" ] && rm -rf "$WORK"; return 0; }
trap cleanup EXIT

if [ -n "$SELF_DIR" ] && [ -f "$SELF_DIR/Package.swift" ] && [ -f "$SELF_DIR/build.sh" ]; then
  SRC="$SELF_DIR"
  note "Using the checkout at $SRC"
else
  WORK="$(mktemp -d "${TMPDIR:-/tmp}/zoomdnz-install.XXXXXX")"
  curl -fsSL --retry 3 "https://github.com/$REPO/archive/refs/heads/$BRANCH.tar.gz" -o "$WORK/src.tar.gz" \
    || fail "Download failed. Open https://github.com/$REPO in a browser to check the repository is reachable."
  tar -xzf "$WORK/src.tar.gz" -C "$WORK"
  SRC="$(find "$WORK" -maxdepth 2 -name Package.swift -exec dirname {} \; | head -1)"
  [ -n "$SRC" ] || fail "The downloaded archive does not contain the project."
  note "Downloaded $REPO ($BRANCH)"
fi

# --- 4. Build --------------------------------------------------------------------------------
say "Building $APP_NAME (about a minute)"
cd "$SRC"
chmod +x build.sh
LOG="${TMPDIR:-/tmp}/zoomdnz-build.log"
if ! ./build.sh >"$LOG" 2>&1; then
  tail -n 25 "$LOG" >&2
  fail "The build failed. The full log is in $LOG. Send it to the developer."
fi
{ grep -E "^(Building for|Architectures|Built):" "$LOG" || true; } | sed 's/^/    /'
[ -d "build/$APP_NAME.app" ] || fail "build/$APP_NAME.app was not created. See $LOG"

# --- 5. Install ------------------------------------------------------------------------------
say "Installing to /Applications"
pkill -x "$APP_NAME" 2>/dev/null || true
sleep 1
install_app() { rm -rf "$DEST" && cp -R "build/$APP_NAME.app" "$DEST"; }
if ! install_app 2>/dev/null; then
  note "Administrator rights are needed to write to /Applications. Enter this Mac's password if asked."
  sudo rm -rf "$DEST"
  sudo cp -R "build/$APP_NAME.app" "$DEST"
  sudo chown -R "$(id -un)":admin "$DEST" 2>/dev/null || true
fi
xattr -dr com.apple.quarantine "$DEST" 2>/dev/null || true
codesign --verify --deep --strict "$DEST" >/dev/null 2>&1 || codesign --force --deep --options runtime --sign - "$DEST" >/dev/null 2>&1 || true
note "Installed: $DEST"

# --- 6. Launch -------------------------------------------------------------------------------
if [ "$OPEN_AFTER" -eq 1 ]; then
  say "Starting $APP_NAME"
  open "$DEST" || note "Could not start the app. Open it from the Applications folder."
fi

cat <<EOF

$APP_NAME is installed. It lives in the menu bar (look for its icon at the top of the screen).

First start - one permission:
  1. Press Control + Option + A (capture) or Control + Option + Z (zoom).
  2. macOS asks for "Screen & System Audio Recording": click Open System Settings and switch ZoomDNZ on.
  3. Quit ZoomDNZ from its menu bar icon and open it again from the Applications folder.

Shortcuts:  Ctrl+Option+A  capture area   |   Ctrl+Option+Z  still zoom   |   Ctrl+Option+D  draw on screen
Remove it:  curl -fsSL https://raw.githubusercontent.com/$REPO/$BRANCH/install.sh | bash -s -- --uninstall
EOF
