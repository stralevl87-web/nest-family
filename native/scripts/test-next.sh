#!/bin/bash
# Safe local simulator test package; never deletes devices or data.
set -euo pipefail
cd "$(dirname "$0")/.."
echo "NEST revision: $(git rev-parse --short HEAD)"
LOG="$HOME/nest-test-logs"
mkdir -p "$LOG"
run_logged() {
    local name="$1"
    shift
    echo "=== $name ==="
    if "$@" > "$LOG/$name.log" 2>&1; then
        grep -E 'BUILD SUCCEEDED|Executed .* tests|Test run with .* tests|warning:' "$LOG/$name.log" || true
    else
        tail -n 70 "$LOG/$name.log"
        echo "Failed: $LOG/$name.log"
        exit 1
    fi
}
run_logged core swift test
xcodegen generate
xcodegen generate --spec watch-fixture.yml
xcodegen generate --spec watch-companion.yml
run_logged ios xcodebuild -project NEST.xcodeproj -scheme NEST -configuration Debug -destination 'generic/platform=iOS Simulator' -derivedDataPath .build-ios CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual build
run_logged watch xcodebuild -project NESTWatchFixture.xcodeproj -scheme NESTWatchFixture -configuration Debug -destination 'generic/platform=watchOS Simulator' -derivedDataPath .build-watch CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual build
run_logged companion xcodebuild -project NESTWatchCompanion.xcodeproj -scheme NESTWatchCompanion -configuration Debug -destination 'generic/platform=watchOS Simulator' -derivedDataPath .build-companion CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual build

PHONE="2395A2F7-8BBB-4F1A-A154-1D2CDC8BB287"
WATCH="A7A06594-C3EA-49E9-9DA3-B69F9365271B"
xcrun simctl bootstatus "$PHONE" -b
xcrun simctl bootstatus "$WATCH" -b
xcrun simctl install "$PHONE" .build-ios/Build/Products/Debug-iphonesimulator/NEST.app
xcrun simctl install "$WATCH" .build-watch/Build/Products/Debug-watchsimulator/NESTWatchFixture.app
xcrun simctl install "$WATCH" .build-companion/Build/Products/Debug-watchsimulator/NESTWatchCompanion.app
xcrun simctl launch --terminate-running-process "$PHONE" com.stralevl87.nest --modern-ui-fixture
xcrun simctl launch --terminate-running-process "$WATCH" com.stralevl87.nest.watchcompanion
echo "=== Simulator pairs (inspection only) ==="
xcrun simctl list pairs
echo "NEST build/install completed. Logs: $LOG"
