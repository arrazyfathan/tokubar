#!/bin/bash
set -euo pipefail

APP_NAME="TokuBar"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

DEV_DIR="$ROOT_DIR/build/dev"
CACHE_DIR="$DEV_DIR/cache"
APP_BUNDLE="$DEV_DIR/$APP_NAME.app"
CONTENTS_DIR="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"
APP_BIN="$MACOS_DIR/$APP_NAME"
TMP_BIN="$DEV_DIR/${APP_NAME}.tmp"
OFM_PATH="$CACHE_DIR/ofm.json"
MANIFEST_PATH="$CACHE_DIR/sources.manifest"

TAB="layout"
STEAL_FOCUS=false
CLEAN=false
ONCE=false
POLL_INTERVAL="0.25"

usage() {
    cat <<EOF
Usage: $0 [options]

Fast incremental debug build + auto-reload watcher for TokuBar UI development.
Watches Sources/, Info.plist, and Resources/ and relaunches on save (~0.6s warm).

Options:
  --tab <name>    Initial tab on launch: layout, agents, appearance, general, about (default: layout)
  --focus         Steal keyboard focus when TokuBar reloads (default: keep editor focus)
  --clean         Clear incremental build cache before starting
  --once          Build and launch once without watching
  -h, --help      Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --tab)
            TAB="${2:-}"
            shift 2
            ;;
        --tab=*)
            TAB="${1#--tab=}"
            shift
            ;;
        --focus)
            STEAL_FOCUS=true
            shift
            ;;
        --clean)
            CLEAN=true
            shift
            ;;
        --once)
            ONCE=true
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

case "$TAB" in
    layout|agents|appearance|general|about) ;;
    *)
        echo "Invalid --tab value '$TAB'. Expected: layout, agents, appearance, general, or about." >&2
        exit 1
        ;;
esac

if $CLEAN; then
    rm -rf "$CACHE_DIR"
fi

mkdir -p "$CACHE_DIR" "$MACOS_DIR" "$RESOURCES_DIR"

JOBS="$(sysctl -n hw.ncpu 2>/dev/null || echo 4)"
APP_PID=""

timestamp() {
    date "+%H:%M:%S"
}

stop_dev_app() {
    if [[ -n "$APP_PID" ]] && kill -0 "$APP_PID" 2>/dev/null; then
        kill "$APP_PID" 2>/dev/null || true
        for _ in 1 2 3 4 5; do
            kill -0 "$APP_PID" 2>/dev/null || break
            sleep 0.05
        done
        kill -9 "$APP_PID" 2>/dev/null || true
    fi
    APP_PID=""
}

cleanup() {
    echo ""
    echo "[$(timestamp)] Stopping TokuBar dev watcher..."
    stop_dev_app
    rm -f "$TMP_BIN"
    exit 0
}

if ! $ONCE; then
    trap cleanup INT TERM
fi

sync_bundle_resources() {
    if [[ ! -f "$CONTENTS_DIR/Info.plist" ]] || [[ "$ROOT_DIR/Info.plist" -nt "$CONTENTS_DIR/Info.plist" ]]; then
        cp "$ROOT_DIR/Info.plist" "$CONTENTS_DIR/Info.plist"
    fi

    if [[ -f "$ROOT_DIR/Resources/AppIcon.icns" ]]; then
        if [[ ! -f "$RESOURCES_DIR/AppIcon.icns" ]] || [[ "$ROOT_DIR/Resources/AppIcon.icns" -nt "$RESOURCES_DIR/AppIcon.icns" ]]; then
            cp "$ROOT_DIR/Resources/AppIcon.icns" "$RESOURCES_DIR/AppIcon.icns"
        fi
    fi

    if [[ -d "$ROOT_DIR/Resources/Icons" ]]; then
        mkdir -p "$RESOURCES_DIR/Icons"
        for icon in "$ROOT_DIR/Resources/Icons/"*.png; do
            [[ -f "$icon" ]] || continue
            local dest="$RESOURCES_DIR/Icons/$(basename "$icon")"
            if [[ ! -f "$dest" ]] || [[ "$icon" -nt "$dest" ]]; then
                cp "$icon" "$dest"
            fi
        done
    fi
}

prepare_output_file_map() {
    local sources_list
    sources_list="$(printf '%s\n' "${SOURCES[@]}")"
    if [[ ! -f "$OFM_PATH" ]] || [[ ! -f "$MANIFEST_PATH" ]] || [[ "$(cat "$MANIFEST_PATH")" != "$sources_list" ]]; then
        # Source file set changed; reset incremental artifacts cleanly
        rm -f "$CACHE_DIR/"*.o "$CACHE_DIR/"*.d "$CACHE_DIR/"*.swiftdeps "$CACHE_DIR/"*.swiftmodule "$OFM_PATH"
        printf '%s\n' "${SOURCES[@]}" > "$MANIFEST_PATH"
        {
            printf '{\n'
            printf '  "": {"swift-dependencies": "%s/master.swiftdeps"}' "$CACHE_DIR"
            for src in "${SOURCES[@]}"; do
                local base
                base="$(basename "$src" .swift)"
                printf ',\n  "%s": {\n' "$src"
                printf '    "object": "%s/%s.o",\n' "$CACHE_DIR" "$base"
                printf '    "dependencies": "%s/%s.d",\n' "$CACHE_DIR" "$base"
                printf '    "swift-dependencies": "%s/%s.swiftdeps",\n' "$CACHE_DIR" "$base"
                printf '    "swiftmodule": "%s/%s~partial.swiftmodule"\n' "$CACHE_DIR" "$base"
                printf '  }'
            done
            printf '\n}\n'
        } > "$OFM_PATH"
    fi
}

fingerprint_tree() {
    # Fast, zero-dependency stat fingerprint across Sources/, Info.plist, and Resources/
    local files=()
    while IFS= read -r f; do
        files+=("$f")
    done < <(find "$ROOT_DIR/Sources" "$ROOT_DIR/Resources" -type f \( -name '*.swift' -o -name '*.png' -o -name '*.icns' \) 2>/dev/null | LC_ALL=C sort)
    files+=("$ROOT_DIR/Info.plist")
    stat -f '%m:%z:%N' "${files[@]}" 2>/dev/null | shasum -a 1 | awk '{print $1}'
}

build_and_relaunch() {
    SOURCES=()
    while IFS= read -r src; do
        SOURCES+=("$src")
    done < <(find "$ROOT_DIR/Sources" -maxdepth 1 -type f -name '*.swift' | LC_ALL=C sort)

    sync_bundle_resources
    prepare_output_file_map

    local start_ms end_ms elapsed_s
    start_ms="$(perl -MTime::HiRes=time -e 'printf "%.0f\n", time * 1000')"

    if swiftc \
        -Onone \
        -incremental \
        -j"$JOBS" \
        -output-file-map "$OFM_PATH" \
        -module-name "$APP_NAME" \
        -swift-version 5 \
        -framework AppKit \
        -framework Foundation \
        -framework QuartzCore \
        -lsqlite3 \
        "${SOURCES[@]}" \
        -o "$TMP_BIN"; then

        end_ms="$(perl -MTime::HiRes=time -e 'printf "%.0f\n", time * 1000')"
        elapsed_s="$(awk "BEGIN { printf \"%.2f\", ($end_ms - $start_ms) / 1000 }")"

        stop_dev_app
        # Avoid duplicate running TokuBar instances from /Applications or previous builds
        pkill -x "$APP_NAME" 2>/dev/null || true

        mv -f "$TMP_BIN" "$APP_BIN"

        local run_args=(--tab "$TAB")
        if ! $STEAL_FOCUS; then
            run_args+=(--no-focus)
        fi

        if $ONCE; then
            open "$APP_BUNDLE" --args "${run_args[@]}"
            echo "[$(timestamp)] Built in ${elapsed_s}s -> launched (tab: ${TAB})"
        else
            "$APP_BIN" "${run_args[@]}" >/dev/null 2>&1 &
            APP_PID=$!
            echo "[$(timestamp)] Built in ${elapsed_s}s -> relaunched (tab: ${TAB}, pid: ${APP_PID})"
        fi
    else
        rm -f "$TMP_BIN"
        echo "[$(timestamp)] Build failed — keeping previous window running. Waiting for next save..."
    fi
}

echo "[$(timestamp)] TokuBar dev mode (incremental -Onone, tab: ${TAB}, focus: ${STEAL_FOCUS})"
build_and_relaunch

if $ONCE; then
    exit 0
fi

echo "[$(timestamp)] Watching Sources/, Info.plist, Resources/ (Ctrl+C to stop)..."
LAST_FP="$(fingerprint_tree)"

while true; do
    sleep "$POLL_INTERVAL"
    CURR_FP="$(fingerprint_tree)"
    if [[ "$CURR_FP" != "$LAST_FP" ]]; then
        LAST_FP="$CURR_FP"
        # Brief settle window for editors that write via atomic rename/multi-save
        sleep 0.1
        CURR_FP="$(fingerprint_tree)"
        LAST_FP="$CURR_FP"
        echo "[$(timestamp)] Change detected -> rebuilding..."
        build_and_relaunch
    fi
done
