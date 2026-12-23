#!/bin/bash
set -euo pipefail

APP_NAME="TokuBar"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

LOCAL_ONLY=false
UNIVERSAL=false
CI_MODE=false
VERSION_OVERRIDE=""
BUILD_OVERRIDE=""

while [[ $# -gt 0 ]]; do
    case "$1" in
        --local)
            LOCAL_ONLY=true
            shift
            ;;
        --universal)
            UNIVERSAL=true
            shift
            ;;
        --ci)
            CI_MODE=true
            LOCAL_ONLY=true
            shift
            ;;
        --version)
            VERSION_OVERRIDE="${2:-}"
            shift 2
            ;;
        --build)
            BUILD_OVERRIDE="${2:-}"
            shift 2
            ;;
        *)
            echo "Unknown option: $1" >&2
            echo "Usage: $0 [--local] [--universal] [--ci] [--version X.Y.Z] [--build N]" >&2
            exit 1
            ;;
    esac
done

if $LOCAL_ONLY; then
    APP_BUNDLE="$SCRIPT_DIR/build/$APP_NAME.app"
else
    APP_BUNDLE="/Applications/$APP_NAME.app"
    rm -rf "/Applications/AgentBar.app" "$SCRIPT_DIR/build"
fi

CONTENTS_DIR="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

SOURCES=(
    "$SCRIPT_DIR/Sources/Models.swift"
    "$SCRIPT_DIR/Sources/Motion.swift"
    "$SCRIPT_DIR/Sources/DFRBridge.swift"
    "$SCRIPT_DIR/Sources/FileWatcher.swift"
    "$SCRIPT_DIR/Sources/ProcessAndRexMonitor.swift"
    "$SCRIPT_DIR/Sources/AgentUsageReader.swift"
    "$SCRIPT_DIR/Sources/AppUpdater.swift"
    "$SCRIPT_DIR/Sources/TouchBarController.swift"
    "$SCRIPT_DIR/Sources/TouchBarPreviewView.swift"
    "$SCRIPT_DIR/Sources/DraggableSectionListView.swift"
    "$SCRIPT_DIR/Sources/MenuPopoverPanel.swift"
    "$SCRIPT_DIR/Sources/AppDelegate.swift"
    "$SCRIPT_DIR/Sources/main.swift"
)

COMMON_FLAGS=(
    -O
    -swift-version 5
    -framework AppKit
    -framework Foundation
    -framework QuartzCore
    -lsqlite3
)

echo "Building $APP_NAME..."
if ! $CI_MODE; then
    pkill -x "$APP_NAME" 2>/dev/null || true
    pkill -x "AgentBar" 2>/dev/null || true
    sleep 0.3
fi

rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

if $UNIVERSAL; then
    TMP_DIR="$(mktemp -d)"
    trap 'rm -rf "$TMP_DIR"' EXIT
    echo "Compiling arm64 + x86_64 universal binary..."
    swiftc "${COMMON_FLAGS[@]}" -target arm64-apple-macos13.0 "${SOURCES[@]}" -o "$TMP_DIR/${APP_NAME}-arm64"
    swiftc "${COMMON_FLAGS[@]}" -target x86_64-apple-macos13.0 "${SOURCES[@]}" -o "$TMP_DIR/${APP_NAME}-x86_64"
    lipo -create -output "$MACOS_DIR/$APP_NAME" "$TMP_DIR/${APP_NAME}-arm64" "$TMP_DIR/${APP_NAME}-x86_64"
else
    swiftc "${COMMON_FLAGS[@]}" "${SOURCES[@]}" -o "$MACOS_DIR/$APP_NAME"
fi

cp "$SCRIPT_DIR/Info.plist" "$CONTENTS_DIR/Info.plist"

if [[ -n "$VERSION_OVERRIDE" ]]; then
    /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION_OVERRIDE" "$CONTENTS_DIR/Info.plist"
fi
if [[ -n "$BUILD_OVERRIDE" ]]; then
    /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD_OVERRIDE" "$CONTENTS_DIR/Info.plist"
fi

if [[ -f "$SCRIPT_DIR/Resources/AppIcon.icns" ]]; then
    cp "$SCRIPT_DIR/Resources/AppIcon.icns" "$RESOURCES_DIR/AppIcon.icns"
fi
if [[ -d "$SCRIPT_DIR/Resources/Icons" ]]; then
    mkdir -p "$RESOURCES_DIR/Icons"
    cp "$SCRIPT_DIR/Resources/Icons/"*.png "$RESOURCES_DIR/Icons/"
fi

strip -x "$MACOS_DIR/$APP_NAME" 2>/dev/null || true

if $CI_MODE; then
    codesign --force --deep --sign - "$APP_BUNDLE"
else
    SIGN_IDENTITY="${CODESIGN_IDENTITY:-$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Apple Development:/{print $2; exit}')}"
    if [[ -n "$SIGN_IDENTITY" ]]; then
        codesign --force --deep --sign "$SIGN_IDENTITY" "$APP_BUNDLE"
    else
        codesign --force --deep --sign - "$APP_BUNDLE"
    fi
fi
touch "$APP_BUNDLE"

BINARY_SIZE=$(du -sh "$MACOS_DIR/$APP_NAME" | awk '{print $1}')
ARCH_INFO=$(lipo -info "$MACOS_DIR/$APP_NAME" 2>/dev/null || true)
echo "Built $APP_BUNDLE (binary size: $BINARY_SIZE)"
[[ -n "$ARCH_INFO" ]] && echo "Architectures: $ARCH_INFO"
echo "Test parsers: \"$MACOS_DIR/$APP_NAME\" --dump"
echo "Launch with:  open \"$APP_BUNDLE\""
