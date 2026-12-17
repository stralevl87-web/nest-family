#!/bin/bash
# Build the paired bundle separately; preserve all existing simulator data.
set -euo pipefail
cd "$(dirname "$0")/.."
LOG="$HOME/nest-test-logs"
mkdir -p "$LOG"
echo "NEST revision: $(git rev-parse --short HEAD)"
xcodegen generate --spec project-linked.yml
# XcodeGen may generate the older Watch/ embed phase; Xcode 26+ single-target
# watch apps may require PlugIns/. Change only the named watch copy phase.
python3 - <<'PY'
from pathlib import Path
import re
p = Path("NESTLinked.xcodeproj/project.pbxproj")
s = p.read_text()
pattern = r'(?m)^\s*[A-Fa-f0-9]+ /\* Embed Watch Content \*/ = \{[\s\S]*?^\s*\};'
def patch(m):
    block = m.group()
    block = block.replace('dstPath = "$(CONTENTS_FOLDER_PATH)/Watch";', 'dstPath = "";')
    block = block.replace('dstSubfolderSpec = 16;', 'dstSubfolderSpec = 13;')
    return block
s, count = re.subn(pattern, patch, s)
if count:
    p.write_text(s)
    print("Checked embedded watch copy phase:", count)
else:
    print("No legacy named watch copy phase found; checking actual product after build.")
PY
if ! xcodebuild -project NESTLinked.xcodeproj -scheme NEST -configuration Debug -destination 'generic/platform=iOS Simulator' -derivedDataPath .build-linked CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual build > "$LOG/linked.log" 2>&1; then
    tail -n 80 "$LOG/linked.log"
    exit 1
fi
grep -E 'BUILD SUCCEEDED|warning:' "$LOG/linked.log" || true
APP=".build-linked/Build/Products/Debug-iphonesimulator/NEST.app"
WATCH_APP="$(find "$APP" -type d -name NESTWatchCompanion.app -print | head -n 1)"
if [ -z "$WATCH_APP" ]; then
    echo "Embedded companion product missing. No installation performed."
    exit 1
fi
echo "Embedded watch: $WATCH_APP"
echo "Phone bundle:"
/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP/Info.plist"
echo "Watch companion identifier:"
/usr/libexec/PlistBuddy -c 'Print :WKCompanionAppBundleIdentifier' "$WATCH_APP/Info.plist"
PHONE="4F4200FA-460D-4C53-9368-1F29DDB09AC3"
WATCH="A7A06594-C3EA-49E9-9DA3-B69F9365271B"
xcrun simctl bootstatus "$PHONE" -b
xcrun simctl bootstatus "$WATCH" -b
xcrun simctl install "$PHONE" "$APP"
xcrun simctl install "$WATCH" "$WATCH_APP"
xcrun simctl launch --terminate-running-process "$PHONE" com.stralevl87.nest --modern-ui-fixture
xcrun simctl launch --terminate-running-process "$WATCH" com.stralevl87.nest.watchcompanion
xcrun simctl list pairs
echo "Linked bundle installed. Check WC status on both devices."
