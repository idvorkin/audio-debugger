#!/usr/bin/env bash
# Where the Cockpit's address comes from (scripts/cockpit-url.sh), over made-up addresses. Run by `just test`.
set -uo pipefail
dir=$(mktemp -d); trap 'rm -rf "$dir"' EXIT
mkdir -p "$dir/checkout/scripts" "$dir/config/bug-kit"
cp "$(dirname "$0")/cockpit-url.sh" "$dir/checkout/scripts/"
rc=0
check() {  # what, BUGKIT_COCKPIT_URL, expected output (empty: it must fail)
  got=$(BUGKIT_COCKPIT_URL="$2" XDG_CONFIG_HOME="$dir/config" "$dir/checkout/scripts/cockpit-url.sh" 2>/dev/null); code=$?
  if [ -n "$3" ]; then want=0; else want=1; fi
  [ "$got" = "$3" ] && [ "$code" = "$want" ] || { echo "error: cockpit-url: $1: got '$got' ($code), want '$3' ($want)" >&2; rc=1; }
}
check "nothing set" "" ""
echo "https://config.example" >"$dir/config/bug-kit/cockpit-url.local"
check "the config file" "" "https://config.example"
echo "https://checkout.example" >"$dir/checkout/scripts/cockpit-url.local"
check "the checkout's file before the config file" "" "https://checkout.example"
check "the environment before the files" "https://env.example" "https://env.example"
check "an address without a scheme" "env.example" ""
exit $rc
