#!/usr/bin/env bash
set -uo pipefail
cd "$(dirname "$0")/.."
logs="$HOME/nest-test-logs"
mkdir -p "$logs"
failed=0
run() {
  local name="$1"
  shift
  echo "=== $name ==="
  if "$@" > "$logs/$name.log" 2>&1; then
    echo "PASS: $name"
    grep -E 'Executed [0-9]+ tests|BUILD SUCCEEDED' "$logs/$name.log" | tail -n 4 || true
  else
    echo "FAIL: $name"
    if ! grep -nE "error:|fatal error:|failed:|Assertion failed" "$logs/$name.log" | cut -c1-500 | head -n 60; then
      tail -n 15 "$logs/$name.log" | cut -c1-500
    fi
    failed=1
  fi
}
git log -1 --oneline
run core swift test
run generate-ios xcodegen generate
if [ "$failed" -eq 0 ]; then
  run ios-release xcodebuild -project NEST.xcodeproj -scheme NEST -configuration Release -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
  run ios-debug xcodebuild -project NEST.xcodeproj -scheme NEST -configuration Debug -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
fi
if xcodegen generate --spec mac-fixture.yml > "$logs/generate-mac.log" 2>&1; then
  run mac-release xcodebuild -project NESTMacFixture.xcodeproj -scheme NESTMacFixture -configuration Release -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO build
  run mac-debug xcodebuild -project NESTMacFixture.xcodeproj -scheme NESTMacFixture -configuration Debug -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO build
else
  failed=1
  cat "$logs/generate-mac.log"
fi
echo "Logs: $logs"
if [ "$failed" -eq 0 ]; then echo "NEST FAMILY CHECK PASSED"; else echo "NEST FAMILY CHECK FAILED"; fi
exit "$failed"
