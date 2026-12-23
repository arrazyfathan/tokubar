#!/bin/bash
set -euo pipefail

APP_NAME="TokuBar"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

VERSION=""
BUILD_NUM=""
CI_MODE=false

while [[ $# -gt 0 ]]; do
    case "$1" in
        --version)
            VERSION="${2:-}"
            shift 2
            ;;
        --build)
            BUILD_NUM="${2:-}"
            shift 2
            ;;
        --ci)
            CI_MODE=true
            shift
            ;;
        *)
            echo "Unknown option: $1" >&2
            echo "Usage: $0 [--version X.Y.Z] [--build N] [--ci]" >&2
            exit 1
            ;;
    esac
done

if [[ -z "$VERSION" ]]; then
    VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$ROOT_DIR/Info.plist")
fi
VERSION="${VERSION#v}"

BUILD_ARGS=(--local --universal --version "$VERSION")
if [[ -n "$BUILD_NUM" ]]; then
    BUILD_ARGS+=(--build "$BUILD_NUM")
fi
if $CI_MODE; then
    BUILD_ARGS+=(--ci)
fi

"$ROOT_DIR/build.sh" "${BUILD_ARGS[@]}"

APP_BUNDLE="$ROOT_DIR/build/$APP_NAME.app"
DIST_DIR="$ROOT_DIR/dist"
DMG_NAME="${APP_NAME}-v${VERSION}-universal.dmg"
DMG_PATH="$DIST_DIR/$DMG_NAME"
STAGE_DIR="$(mktemp -d)"
trap 'rm -rf "$STAGE_DIR"' EXIT

mkdir -p "$DIST_DIR"
rm -f "$DMG_PATH" "${DMG_PATH}.sha256"

# Stage drag-to-Applications DMG layout
cp -R "$APP_BUNDLE" "$STAGE_DIR/$APP_NAME.app"
ln -s /Applications "$STAGE_DIR/Applications"

# Attach custom volume icon if present
if [[ -f "$ROOT_DIR/Resources/AppIcon.icns" ]]; then
    cp "$ROOT_DIR/Resources/AppIcon.icns" "$STAGE_DIR/.VolumeIcon.icns"
    if command -v SetFile >/dev/null 2>&1; then
        SetFile -a V "$STAGE_DIR/.VolumeIcon.icns" || true
        SetFile -a C "$STAGE_DIR" || true
    fi
fi

echo "Creating $DMG_PATH..."
hdiutil create \
    -volname "$APP_NAME" \
    -srcfolder "$STAGE_DIR" \
    -ov \
    -format UDZO \
    -imagekey zlib-level=9 \
    "$DMG_PATH" >/dev/null

(
    cd "$DIST_DIR"
    shasum -a 256 "$DMG_NAME" > "${DMG_NAME}.sha256"
)

DMG_SIZE=$(du -sh "$DMG_PATH" | awk '{print $1}')
echo "Created DMG: $DMG_PATH ($DMG_SIZE)"
echo "SHA256: $(cat "${DMG_PATH}.sha256")"
