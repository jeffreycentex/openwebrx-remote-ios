#!/bin/bash
# Takes the App Store screenshots with the demo receiver.
#
#   tools/screenshots.sh ["iPhone 18 Pro" ...]     # default: every size below
#
# Uses its own temporary simulators, and writes PNGs without an alpha channel
# to AppReview/screenshots/<size>/.
set -euo pipefail
cd "$(dirname "$0")/.."

port=${DEMO_PORT:-18073}
work=$(mktemp -d)
device=""
server=""
cleanup() {
    [ -z "$server" ] || kill "$server" 2>/dev/null || true
    [ -z "$device" ] || { xcrun simctl shutdown "$device"; xcrun simctl delete "$device"; } >/dev/null 2>&1 || true
    rm -rf "$work"
}
trap cleanup EXIT

if [ $# -eq 0 ]; then set -- "iPhone 18 Pro Max" "iPhone 18 Pro" "iPhone Duo" "iPad Pro 13-inch (M5)"; fi

xcodegen generate --quiet
python3 tools/demo_receiver.py --port "$port" > "$work/server.log" 2>&1 &
server=$!
for _ in $(seq 60); do grep -q "Demo receiver on" "$work/server.log" && break; sleep 1; done
grep -q "Demo receiver on" "$work/server.log" || { cat "$work/server.log"; exit 1; }

xcodebuild build-for-testing -quiet -project OwrxRemote.xcodeproj -scheme OwrxRemote \
    -destination "generic/platform=iOS Simulator" -derivedDataPath "$work/dd" \
    DEMO_RECEIVER="127.0.0.1:$port"

for name in "$@"; do
    echo "== $name"
    device=$(xcrun simctl create "Screenshots $name" "$name")
    xcrun simctl bootstatus "$device" -b >/dev/null
    xcrun simctl status_bar "$device" override --time 9:41 --batteryState discharging --batteryLevel 100 \
        --wifiBars 3 --cellularBars 4 --dataNetwork wifi
    result="$work/$device"
    TEST_RUNNER_DEMO_RECEIVER="127.0.0.1:$port" xcodebuild test-without-building -quiet \
        -project OwrxRemote.xcodeproj -scheme OwrxRemote \
        -destination "id=$device" -derivedDataPath "$work/dd" -resultBundlePath "$result.xcresult" \
        -only-testing:OwrxRemoteUITests/ScreenshotTests \
        || { [ -z "${KEEP_RESULT:-}" ] || cp -R "$result.xcresult" "$KEEP_RESULT"; exit 1; }
    xcrun xcresulttool export attachments --path "$result.xcresult" --output-path "$result" >/dev/null
    python3 tools/collect_screenshots.py "$result" AppReview/screenshots
    xcrun simctl shutdown "$device"; xcrun simctl delete "$device"; device=""
done
