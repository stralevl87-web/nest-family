#!/bin/bash
# Local Mac expense acceptance. No cloud, simulator, device installs or Watch.
set -euo pipefail
cd "$(dirname "$0")/.."
LOG="$HOME/nest-test-logs"
mkdir -p "$LOG"
echo "NEST revision: $(git rev-parse --short HEAD)"
run_logged() {
    local name="$1"
    shift
    echo "=== $name ==="
    if "$@" > "$LOG/$name.log" 2>&1; then
        grep -E 'BUILD SUCCEEDED|Executed .* tests|Test run with .* tests' "$LOG/$name.log" | tail -n 5 || true
    else
        grep -E 'error:|failed|BUILD FAILED' "$LOG/$name.log" | tail -n 60 || true
        tail -n 35 "$LOG/$name.log"
        echo "Failed: $LOG/$name.log"
        exit 1
    fi
}
# Same Mac bundle ID and local data folder; never reset or remove user data.
run_logged mac-expense-generate xcodegen generate --spec mac-fixture.yml
run_logged mac-expense-build xcodebuild -project NESTMacFixture.xcodeproj -scheme NESTMacFixture -configuration Debug -destination 'platform=macOS' -derivedDataPath .build-mac CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual build
APP=".build-mac/Build/Products/Debug/NESTMacFixture.app"
test -d "$APP" || { echo "ERROR: Mac app missing"; exit 1; }
# Verify sandbox and user-selected file access in the built binary.
ENTITLEMENTS="$(mktemp)"
trap 'rm -f "$ENTITLEMENTS"' EXIT
codesign -d --entitlements :- "$APP" > "$ENTITLEMENTS" 2> "$LOG/mac-expense-entitlements.log"
test "$(/usr/libexec/PlistBuddy -c 'Print :com.apple.security.app-sandbox' "$ENTITLEMENTS")" = true
test "$(/usr/libexec/PlistBuddy -c 'Print :com.apple.security.files.user-selected.read-write' "$ENTITLEMENTS")" = true
echo "NEST MAC EXPENSE CHECK PASSED"
echo "Quit the previous Mac demo before opening: $APP"
echo "Logs: $LOG"
