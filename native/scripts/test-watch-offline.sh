#!/bin/bash
# Offline watch test only. No iPhone, pairing changes, cloud or real account.
set -euo pipefail
cd "$(dirname "$0")/.."
LOG="$HOME/nest-test-logs"
mkdir -p "$LOG"
echo "NEST revision: $(git rev-parse --short HEAD)"
if ! swift test > "$LOG/core.log" 2>&1; then tail -n 80 "$LOG/core.log"; exit 1; fi
grep -E 'Executed .* tests|Test run with .* tests' "$LOG/core.log" | tail -n 3 || true
xcodegen generate --spec watch-companion.yml
if ! xcodebuild -project NESTWatchCompanion.xcodeproj -scheme NESTWatchCompanion -configuration Debug -destination 'generic/platform=watchOS Simulator' -derivedDataPath .build-companion CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual build > "$LOG/companion.log" 2>&1; then tail -n 80 "$LOG/companion.log"; exit 1; fi
grep -E 'BUILD SUCCEEDED|warning:' "$LOG/companion.log" || true
WATCH="A7A06594-C3EA-49E9-9DA3-B69F9365271B"
xcrun simctl bootstatus "$WATCH" -b
xcrun simctl install "$WATCH" .build-companion/Build/Products/Debug-watchsimulator/NESTWatchCompanion.app
xcrun simctl launch --terminate-running-process "$WATCH" com.stralevl87.nest.watchcompanion --offline-companion-fixture
echo "Offline demo started; no companion connection needed."
