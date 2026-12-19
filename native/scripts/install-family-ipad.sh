#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [ "$#" -gt 1 ]; then echo "Usage: bash scripts/install-family-ipad.sh [UDID]" >&2; exit 2; fi
device="$(xcrun xcdevice list --timeout 10 | python3 -c '
import json, sys, re
wanted = sys.argv[1]
devices = {}
for item in json.load(sys.stdin):
    if item.get("simulator") is not False or not item.get("modelCode", "").startswith("iPad"):
        continue
    uid = item.get("identifier","")
    if not re.fullmatch(r"[0-9A-Fa-f-]{20,40}", uid):
        continue
    if wanted and uid.lower() != wanted.lower():
        continue
    if not item.get("available"):
        print(item.get("error") or "iPad недоступен", file=sys.stderr)
        continue
    devices[uid] = item
if len(devices) != 1:
    for uid, item in devices.items():
        print(item.get("name"), uid, file=sys.stderr)
    sys.exit("Подключите и разблокируйте один iPad или укажите его UDID после команды.")
uid, ipad = next(iter(devices.items()))
version = ipad.get("operatingSystemVersion","")
if version and version.split(".")[0].isdigit() and int(version.split(".")[0]) < 17:
    sys.exit("Для NEST нужна iPadOS 17 или новее.")
print("iPad:", ipad.get("name"), version, file=sys.stderr)
print(uid)
' "${1:-}")"
NEST_IPAD_TARGET=1 bash scripts/install-family-iphone.sh "$device"
