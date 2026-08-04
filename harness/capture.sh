#!/usr/bin/env bash
#
# harness/capture.sh <deckIndex> <p> <out.png>
#
# Captures the transition frame between deck <deckIndex> and its forward
# neighbour at drag progress <p> (negative = backward). Builds the app if the
# sources moved, reuses the booted simulator, poses the frame through the
# DEBUG `--scrub` launch hook and screenshots it once the frame is provably
# settled.
#
# Every xcodebuild/xcodegen call is synchronous — no background jobs.
#
# Environment overrides:
#   SCRUB_DEVICE   simulator device name           (default "iPhone 17")
#   SCRUB_RUNTIME  simulator runtime identifier    (default iOS 26.5)
#   SCRUB_FORCE_BUILD=1  rebuild even if nothing changed

set -euo pipefail

if [[ $# -ne 3 ]]; then
    echo "usage: $(basename "$0") <deckIndex> <p> <out.png>" >&2
    exit 2
fi

DECK_INDEX=$1
PROGRESS=$2
OUT=$3

HARNESS_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
ROOT=$(cd "$HARNESS_DIR/.." && pwd)

DEVICE_NAME=${SCRUB_DEVICE:-iPhone 17}
RUNTIME_ID=${SCRUB_RUNTIME:-com.apple.CoreSimulator.SimRuntime.iOS-26-5}
BUNDLE_ID=com.postcards.Postcards
SCHEME=Postcards
DERIVED_DATA="$ROOT/build/dd"
APP="$DERIVED_DATA/Build/Products/Debug-iphonesimulator/Postcards.app"
BUILD_LOG="$ROOT/build/capture-build.log"

# How many identical consecutive screenshots make a frame "settled", and how
# long we are willing to wait for that.
STABLE_POLLS=3
STABLE_POLLS_WITHOUT_CHANGE=12
POLL_INTERVAL=0.15
POLL_TIMEOUT=60

log() { printf '[capture] %s\n' "$*" >&2; }

# MARK: - Project and build

generate_project_if_needed() {
    local project="$ROOT/Postcards.xcodeproj/project.pbxproj"
    local newer=""
    if [[ -f $project ]]; then
        # A source file added since generation never lands in the stale
        # pbxproj — regenerate on any source change, not only project.yml.
        newer=$(cd "$ROOT" && find Postcards PostcardsTests project.yml -type f -newer "$project" -print -quit)
    fi
    if [[ ! -f $project || -n $newer ]]; then
        log "xcodegen generate"
        (cd "$ROOT" && xcodegen generate >/dev/null)
    fi
}

sources_changed() {
    if [[ ! -x "$APP/Postcards" ]]; then
        return 0
    fi
    local newer
    newer=$(cd "$ROOT" && find Postcards project.yml -type f -newer "$APP/Postcards" -print -quit)
    [[ -n $newer ]]
}

build_if_needed() {
    if [[ ${SCRUB_FORCE_BUILD:-0} != 1 ]] && ! sources_changed; then
        return 1
    fi
    mkdir -p "$(dirname "$BUILD_LOG")"
    log "xcodebuild (synchronous) -> $BUILD_LOG"
    if ! (cd "$ROOT" && xcodebuild \
        -project Postcards.xcodeproj \
        -scheme "$SCHEME" \
        -configuration Debug \
        -destination "platform=iOS Simulator,name=$DEVICE_NAME,OS=26.5" \
        -derivedDataPath "$DERIVED_DATA" \
        build >"$BUILD_LOG" 2>&1); then
        tail -40 "$BUILD_LOG" >&2
        exit 1
    fi
    return 0
}

# MARK: - Simulator

device_udid() {
    xcrun simctl list devices available -j | python3 -c '
import json, sys
wanted_name, wanted_runtime = sys.argv[1], sys.argv[2]
devices = json.load(sys.stdin)["devices"]
for runtime, entries in devices.items():
    if runtime != wanted_runtime:
        continue
    for entry in entries:
        if entry["name"] == wanted_name:
            print(entry["udid"])
            sys.exit(0)
sys.exit("no available device named %r on %s" % (wanted_name, wanted_runtime))
' "$DEVICE_NAME" "$RUNTIME_ID"
}

# MARK: - Frame capture

screenshot_sha() {
    xcrun simctl io "$UDID" screenshot --type=png "$1" >/dev/null 2>&1 || return 1
    shasum -a 256 "$1" | cut -d' ' -f1
}

# Polls until the screen holds still on a frame that actually shows app
# content. Both halves matter: the launch screen is a stable frame too (it
# survives several polls), and the cross-fade into the app is content that is
# not yet still.
wait_for_settled_frame() {
    local target=$1 shot=$2
    local first="" previous="" sha=""
    local stable=0 changed=0
    local deadline=$((SECONDS + POLL_TIMEOUT))

    while ((SECONDS < deadline)); do
        if ! sha=$(screenshot_sha "$shot"); then
            sleep "$POLL_INTERVAL"
            continue
        fi
        if [[ -z $first ]]; then
            first=$sha
        elif [[ $sha != "$first" ]]; then
            changed=1
        fi
        if [[ $sha == "$previous" ]]; then
            stable=$((stable + 1))
        else
            stable=0
            previous=$sha
        fi
        if ((stable + 1 >= STABLE_POLLS && changed == 1)) ||
            ((stable + 1 >= STABLE_POLLS_WITHOUT_CHANGE)); then
            if python3 "$HARNESS_DIR/pngframe.py" content-check "$shot"; then
                cp "$shot" "$target"
                return 0
            fi
            stable=0
            previous=""
        fi
        sleep "$POLL_INTERVAL"
    done

    log "timed out waiting for a settled frame"
    return 1
}

# MARK: - Run

generate_project_if_needed
rebuilt=0
build_if_needed && rebuilt=1

UDID=$(device_udid)
xcrun simctl bootstatus "$UDID" -b >/dev/null

if ((rebuilt == 1)) || ! xcrun simctl get_app_container "$UDID" "$BUNDLE_ID" >/dev/null 2>&1; then
    log "install $APP"
    xcrun simctl install "$UDID" "$APP"
fi

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

xcrun simctl terminate "$UDID" "$BUNDLE_ID" >/dev/null 2>&1 || true
xcrun simctl launch "$UDID" "$BUNDLE_ID" --scrub "$DECK_INDEX" "$PROGRESS" >/dev/null

mkdir -p "$(dirname "$OUT")"
status=0
wait_for_settled_frame "$OUT" "$WORK/poll.png" || status=$?
xcrun simctl terminate "$UDID" "$BUNDLE_ID" >/dev/null 2>&1 || true

if ((status == 0)); then
    log "deck=$DECK_INDEX p=$PROGRESS -> $OUT"
fi
exit $status
