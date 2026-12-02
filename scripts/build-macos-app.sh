#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

OUTPUT_DIR="$ROOT_DIR/dist"
SIGN_IDENTITY="-"
SKIP_RUST=0
MAKE_DMG=0
INSTALL_APP=0
REGENERATE_ICON=0
INSTALL_DIR="/Applications"

usage() {
  cat <<EOF
Usage: $(basename "$0") [options]

Builds a standalone Pith.app macOS application bundle.

Options:
  --skip-rust         Skip rebuilding Rust FFI XCFramework (requires existing build)
  --dmg               Also create a drag-and-drop Pith-<version>.dmg installer
  --install           Install Pith.app into /Applications (or --install-dir)
  --install-dir DIR   Target directory for --install (default: /Applications)
  --output DIR        Output directory for Pith.app and DMG (default: dist)
  --sign IDENTITY     Codesign identity (default: "-" for ad-hoc signing)
  --regenerate-icon   Regenerate AppIcon.icns via scripts/generate-icon.swift
  -h, --help          Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --skip-rust)
      SKIP_RUST=1
      shift
      ;;
    --dmg)
      MAKE_DMG=1
      shift
      ;;
    --install)
      INSTALL_APP=1
      shift
      ;;
    --install-dir)
      INSTALL_DIR="${2:?--install-dir requires a path}"
      shift 2
      ;;
    --output)
      OUTPUT_DIR="${2:?--output requires a path}"
      shift 2
      ;;
    --sign)
      SIGN_IDENTITY="${2:?--sign requires an identity}"
      shift 2
      ;;
    --regenerate-icon)
      REGENERATE_ICON=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      usage >&2
      exit 1
      ;;
  esac
done

VERSION="$(awk -F'"' '/^version = "/ { print $2; exit }' "$ROOT_DIR/Cargo.toml")"
if [[ -z "$VERSION" ]]; then
  VERSION="0.1.0"
fi
BUILD_NUMBER="${PITH_BUILD_NUMBER:-1}"

if [[ "$REGENERATE_ICON" -eq 1 || ! -f "$ROOT_DIR/apps/macos/Resources/AppIcon.icns" ]]; then
  echo "Generating app icon..."
  swift "$ROOT_DIR/scripts/generate-icon.swift" "$ROOT_DIR/apps/macos/Resources"
fi

if [[ "$SKIP_RUST" -eq 0 ]]; then
  echo "Building Rust FFI XCFramework..."
  "$ROOT_DIR/scripts/build-swift.sh"
fi

echo "Building PithMacApp (release)..."
export MACOSX_DEPLOYMENT_TARGET="${MACOSX_DEPLOYMENT_TARGET:-13.0}"
SWIFT_FLAGS=()
if [[ -n "${SWIFT_BUILD_FLAGS:-}" ]]; then
  read -r -a SWIFT_FLAGS <<< "$SWIFT_BUILD_FLAGS"
fi
(
  cd "$ROOT_DIR/apps/macos"
  swift build -c release ${SWIFT_FLAGS[@]+"${SWIFT_FLAGS[@]}"} --product PithMacApp
)

BIN_DIR="$(cd "$ROOT_DIR/apps/macos" && swift build -c release ${SWIFT_FLAGS[@]+"${SWIFT_FLAGS[@]}"} --show-bin-path)"
EXECUTABLE="$BIN_DIR/PithMacApp"
RESOURCE_BUNDLE="$BIN_DIR/PithMac_PithMacCore.bundle"

if [[ ! -x "$EXECUTABLE" ]]; then
  echo "Missing release executable at $EXECUTABLE" >&2
  exit 1
fi
if [[ ! -d "$RESOURCE_BUNDLE" ]]; then
  echo "Missing resource bundle at $RESOURCE_BUNDLE" >&2
  exit 1
fi

APP_DIR="$OUTPUT_DIR/Pith.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

cp "$EXECUTABLE" "$MACOS_DIR/Pith"
chmod 755 "$MACOS_DIR/Pith"
cp -R "$RESOURCE_BUNDLE" "$RESOURCES_DIR/PithMac_PithMacCore.bundle"
cp "$ROOT_DIR/apps/macos/Resources/AppIcon.icns" "$RESOURCES_DIR/AppIcon.icns"

sed \
  -e "s/__VERSION__/$VERSION/g" \
  -e "s/__BUILD__/$BUILD_NUMBER/g" \
  "$ROOT_DIR/apps/macos/Resources/Info.plist" > "$CONTENTS_DIR/Info.plist"

printf 'APPL????' > "$CONTENTS_DIR/PkgInfo"

plutil -lint "$CONTENTS_DIR/Info.plist" >/dev/null

echo "Signing $APP_DIR (identity: $SIGN_IDENTITY)..."
if [[ "$SIGN_IDENTITY" == "-" ]]; then
  codesign --force --deep --sign - "$APP_DIR"
else
  codesign --force --deep --options runtime --timestamp --sign "$SIGN_IDENTITY" "$APP_DIR"
fi
codesign --verify --deep --strict "$APP_DIR"

echo "Built $APP_DIR (v$VERSION, build $BUILD_NUMBER)"

if [[ "$MAKE_DMG" -eq 1 ]]; then
  DMG_PATH="$OUTPUT_DIR/Pith-$VERSION.dmg"
  STAGING_DIR="$(mktemp -d "${TMPDIR:-/tmp}/pith-dmg.XXXXXX")"
  trap 'rm -rf "$STAGING_DIR"' EXIT
  cp -R "$APP_DIR" "$STAGING_DIR/Pith.app"
  ln -s /Applications "$STAGING_DIR/Applications"
  rm -f "$DMG_PATH"
  echo "Creating $DMG_PATH..."
  hdiutil create \
    -volname "Pith" \
    -srcfolder "$STAGING_DIR" \
    -ov \
    -format UDZO \
    "$DMG_PATH" >/dev/null
  echo "Built $DMG_PATH"
fi

if [[ "$INSTALL_APP" -eq 1 ]]; then
  TARGET_APP="$INSTALL_DIR/Pith.app"
  echo "Installing to $TARGET_APP..."
  rm -rf "$TARGET_APP"
  ditto "$APP_DIR" "$TARGET_APP"
  touch "$TARGET_APP"
  echo "Installed $TARGET_APP"
fi
