#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [ "$#" -ne 1 ]; then
    echo "Usage: bash scripts/install-family-iphone.sh DEVICE_ID"
    exit 2
fi
device="$1"
config="$HOME/.config/nest/development-team"
logs="$HOME/nest-test-logs"
mkdir -p "$logs" "$(dirname "$config")"
team=""
if [ -n "$(printenv DEVELOPMENT_TEAM || true)" ]; then
    team="$(printenv DEVELOPMENT_TEAM)"
elif [ -s "$config" ]; then
    team="$(tr -d '\r\n' < "$config")"
elif [ -f NEST.xcodeproj/project.pbxproj ]; then
    team="$(sed -nE 's/^[[:space:]]*DEVELOPMENT_TEAM[[:space:]]*=[[:space:]]*"?([A-Z0-9]{10})"?;.*/\1/p' NEST.xcodeproj/project.pbxproj | sort -u)"
fi
old_app=".build-family-device/Build/Products/Debug-iphoneos/NEST.app"
if [ -z "$team" ] && [ -d "$old_app" ]; then
    team="$(codesign -dv --verbose=4 "$old_app" 2>&1 | sed -n 's/^TeamIdentifier=//p' || true)"
fi
if ! [[ "$team" =~ ^[A-Z0-9]{10}$ ]]; then
    echo "Could not identify one development team. Set DEVELOPMENT_TEAM explicitly and retry."
    exit 2
fi
if [ -d "$old_app" ]; then
    old_team="$(codesign -dv --verbose=4 "$old_app" 2>&1 | sed -n 's/^TeamIdentifier=//p' || true)"
    if [[ "$old_team" =~ ^[A-Z0-9]{10}$ ]] && [ "$old_team" != "$team" ]; then
        echo "Development team differs from the previous signed build. Installation stopped."
        exit 2
    fi
fi
printf '%s\n' "$team" > "$config"
revision="$(git rev-parse --short HEAD)"
derived="$PWD/.build-family-install-$revision"
echo "NEST revision: $revision"
destination='generic/platform=iOS'
deviceFlags=()
if [ "${NEST_IPAD_TARGET:-0}" = 1 ]; then
    destination="platform=iOS,id=$device"
    deviceFlags=(-allowProvisioningDeviceRegistration)
fi
echo "Generating NEST project"
xcodegen generate
echo "Building signed NEST application"
if ! xcodebuild -project NEST.xcodeproj -scheme NEST -configuration Debug \
    -destination "$destination" ${deviceFlags[@]+"${deviceFlags[@]}"} \
    -allowProvisioningUpdates \
    -derivedDataPath "$derived" \
    "DEVELOPMENT_TEAM=$team" CODE_SIGN_STYLE=Automatic \
    build > "$logs/ios-device.log" 2>&1; then
    grep -E 'error:|BUILD FAILED' "$logs/ios-device.log" || tail -n 40 "$logs/ios-device.log"
    exit 1
fi
app="$derived/Build/Products/Debug-iphoneos/NEST.app"
test -d "$app"
echo "BUILD SUCCEEDED"
echo "Installing NEST without uninstalling the existing app"
xcrun devicectl device install app --device "$device" "$app"
echo "Launching NEST"
xcrun devicectl device process launch --device "$device" com.stralevl87.nest
echo "NEST INSTALL SUCCEEDED: $revision"
