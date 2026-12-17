#!/bin/bash
# Independent signed iPhone test build. Preserves all simulator data.
set -euo pipefail
cd "$(dirname "$0")/.."
LOG="$HOME/nest-test-logs"
mkdir -p "$LOG"
echo "NEST revision: $(git rev-parse --short HEAD)"
if ! swift test > "$LOG/core.log" 2>&1; then tail -n 80 "$LOG/core.log"; exit 1; fi
grep -E 'Executed .* tests|Test run with .* tests' "$LOG/core.log" | tail -n 3 || true
xcodegen generate
if ! xcodebuild -project NEST.xcodeproj -scheme NEST -configuration Debug -destination 'generic/platform=iOS Simulator' -derivedDataPath .build-ios CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual build > "$LOG/ios.log" 2>&1; then tail -n 80 "$LOG/ios.log"; exit 1; fi
grep -E 'BUILD SUCCEEDED|warning:' "$LOG/ios.log" || true
PHONE="2395A2F7-8BBB-4F1A-A154-1D2CDC8BB287"
xcrun simctl bootstatus "$PHONE" -b
xcrun simctl install "$PHONE" .build-ios/Build/Products/Debug-iphonesimulator/NEST.app
xcrun simctl launch --terminate-running-process "$PHONE" com.stralevl87.nest --modern-ui-fixture
echo "NEST iPhone demo started. Check reminders and backups in Settings."
