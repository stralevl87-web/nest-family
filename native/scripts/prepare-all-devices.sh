#!/bin/bash
# One physical-device acceptance preparation. No production SQL or login,
# no device erasure, no provisioning changes made on the user's behalf.
set -euo pipefail
cd "$(dirname "$0")/.."
LOG="$HOME/nest-test-logs"
mkdir -p "$LOG"
echo "NEST revision: $(git rev-parse --short HEAD)"
if ! swift test > "$LOG/core.log" 2>&1; then tail -n 100 "$LOG/core.log"; exit 1; fi
grep -E 'Executed .* tests|Test run with .* tests' "$LOG/core.log" | tail -n 4 || true
# Preserve existing generated project/signing settings before regeneration.
if [ -d NEST.xcodeproj ]; then
    BACKUP="$(mktemp -d "$LOG/xcode-project-backup.XXXXXX")"
    cp -R NEST.xcodeproj "$BACKUP/"
    echo "Previous signed project backed up: $BACKUP"
fi
xcodegen generate
xcodegen generate --spec project-linked.yml
xcodegen generate --spec mac-fixture.yml
if ! xcodebuild -project NESTMacFixture.xcodeproj -scheme NESTMacFixture -configuration Debug -destination 'platform=macOS' -derivedDataPath .build-mac CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual build > "$LOG/mac.log" 2>&1; then tail -n 100 "$LOG/mac.log"; exit 1; fi
grep -E 'BUILD SUCCEEDED|warning:' "$LOG/mac.log" || true
open .build-mac/Build/Products/Debug/NESTMacFixture.app
open NESTLinked.xcodeproj
echo "Select the same Personal Team for NEST, NestWidgets, NESTWatchCompanion and run on the physical iPhone. If watch signing fails, use NEST.xcodeproj to test the phone independently."
echo "Use --test-hub as the only launch override, or remove all old launch arguments."
