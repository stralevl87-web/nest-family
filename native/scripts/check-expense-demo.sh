#!/bin/bash
# Local acceptance build only. No cloud writes, device installs or Watch pairing.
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
run_logged expense-core swift test
# Generate a separate disposable project in the same source directory.
# Never overwrite the signed NEST or NESTLinked project.
TEMP="$(mktemp "$PWD/.expense-check.XXXXXX")"
SPEC="$TEMP.yml"
mv "$TEMP" "$SPEC"
trap 'rm -f "$SPEC"' EXIT
sed '1s/^name: NEST$/name: NESTExpenseCheck/' project.yml > "$SPEC"
run_logged expense-generate xcodegen generate --spec "$SPEC"
run_logged expense-ios xcodebuild -project NESTExpenseCheck.xcodeproj -scheme NEST -configuration Debug -destination 'generic/platform=iOS' -derivedDataPath .build-expense-check CODE_SIGNING_ALLOWED=NO build
APP=".build-expense-check/Build/Products/Debug-iphoneos/NEST.app"
test -d "$APP/PlugIns/NestWidgets.appex" || { echo "ERROR: Widget extension missing"; exit 1; }
echo "Widget extension present"
echo "NEST EXPENSE CHECK PASSED"
echo "Logs: $LOG"
