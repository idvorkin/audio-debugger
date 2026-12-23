#!/usr/bin/env bash
# Prints the deploy ledger's column for an install on device <id> (its UDID or CoreDevice id): `ipad` for an iPad,
# `phone` for the iPhone scripts/phone-udid.sh names. Any other device has no column: prints nothing, says so, exits 1.
# DEVICES_JSON=<file> reads that list instead of asking devicectl (scripts/test-ledger-column.sh).
set -uo pipefail
cd "$(dirname "$0")" || exit 2
list=${DEVICES_JSON:-}
if [ -z "$list" ]; then
  list=$(mktemp); trap 'rm -f "$list"' EXIT
  xcrun devicectl list devices --timeout 30 --json-output "$list" >/dev/null 2>&1
fi
column=$(jq -r --arg id "$1" --arg phone "$(./phone-udid.sh 2>/dev/null)" '
  .result.devices[] | [.identifier, .hardwareProperties.udid] as $ids | select($ids | index($id))
  | if .hardwareProperties.deviceType == "iPad" then "ipad"
    elif .hardwareProperties.deviceType == "iPhone" and ($ids | index($phone)) then "phone"
    else empty end' "$list" 2>/dev/null | head -1)
[ -n "$column" ] || { echo "not in the deploy ledger: the device is neither the phone nor an iPad devicectl lists" >&2; exit 1; }
echo "$column"
