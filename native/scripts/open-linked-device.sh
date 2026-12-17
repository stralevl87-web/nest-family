#!/bin/bash
# Open exactly the iPhone + widget + Watch project. Preserve old signing.
set -euo pipefail
cd "$(dirname "$0")/.."
LOG="$HOME/nest-test-logs"
mkdir -p "$LOG"
if [ -d NESTLinked.xcodeproj ]; then
    BACKUP="$(mktemp -d "$LOG/linked-project-backup.XXXXXX")"
    cp -R NESTLinked.xcodeproj "$BACKUP/"
    echo "Previous linked project backed up: $BACKUP"
fi
xcodegen generate --spec project-linked.yml
xcodebuild -list -project NESTLinked.xcodeproj > "$LOG/linked-targets.log" 2>&1 || { cat "$LOG/linked-targets.log"; exit 1; }
cat "$LOG/linked-targets.log"
for target in NEST NestWidgets NESTWatchCompanion; do
    grep -Eq "^[[:space:]]+$target[[:space:]]*$" "$LOG/linked-targets.log" || { echo "Missing target: $target"; exit 1; }
done
echo "Verified target names: NEST, NestWidgets, NESTWatchCompanion"
open -a Xcode "$PWD/NESTLinked.xcodeproj"
