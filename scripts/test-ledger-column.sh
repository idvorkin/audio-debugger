#!/usr/bin/env bash
# Which device an install is recorded as (scripts/ledger-column.sh), over a made-up device list. Run by `just test`.
set -uo pipefail
cd "$(dirname "$0")" || exit 2
list=$(mktemp); trap 'rm -f "$list"' EXIT
cat > "$list" <<'JSON'
{"result": {"devices": [
  {"identifier": "core-phone", "hardwareProperties": {"udid": "udid-phone", "deviceType": "iPhone"}},
  {"identifier": "core-other", "hardwareProperties": {"udid": "udid-other", "deviceType": "iPhone"}},
  {"identifier": "core-ipad", "hardwareProperties": {"udid": "udid-ipad", "deviceType": "iPad"}}
]}}
JSON
rc=0
check() {  # what, installed on, the phone's id, expected column (empty: not recorded)
  got=$(DEVICE="$3" DEVICES_JSON="$list" ./ledger-column.sh "$2" 2>/dev/null)
  [ "$got" = "$4" ] || { echo "error: ledger-column: $1: got '$got', want '$4'" >&2; rc=1; }
}
check "the phone" udid-phone udid-phone phone
check "the phone by its other id" core-phone udid-phone phone
check "an iPad" udid-ipad udid-phone ipad
check "an iPad named with DEVICE" udid-ipad udid-ipad ipad
check "an iPad by its other id" core-ipad udid-phone ipad
check "another iPhone" udid-other udid-phone ""
check "a device not listed" udid-gone udid-phone ""
exit $rc
