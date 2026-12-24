#!/usr/bin/env bash
# Where the Cockpit's address comes from (scripts/cockpit-url.sh), over example addresses and a temporary HOME.
# Run by `just test`.
set -uo pipefail
script="$(cd "$(dirname "$0")" && pwd)/cockpit-url.sh"
home=$(mktemp -d) || exit 1
trap 'rm -rf "$home"' EXIT
file="$home/.config/bug-kit/cockpit-url.local"
mkdir -p "$(dirname "$file")"
rc=0
fail() { echo "error: cockpit-url: $*" >&2; rc=1; }
lookup() { out=$(HOME="$home" BUGKIT_COCKPIT_URL="$1" "$script" 2>"$home/stderr"); code=$?; err=$(cat "$home/stderr"); }
prints() {  # what, BUGKIT_COCKPIT_URL, the address
  lookup "$2"
  [ "$code" = 0 ] && [ "$out" = "$3" ] || fail "$1: got '$out' ($code), want '$3' (0)"
}
refuses() {  # what, BUGKIT_COCKPIT_URL, then each text the message must name
  local what=$1 text; lookup "$2"; shift 2
  [ "$code" != 0 ] && [ -z "$out" ] || fail "$what: got '$out' ($code), want no address and a non-zero exit"
  for text in "$@"; do [[ "$err" == *"$text"* ]] || fail "$what: the message does not name $text: '$err'"; done
}
refuses "neither set" "" "no Cockpit address" BUGKIT_COCKPIT_URL "~/.config/bug-kit/cockpit-url.local"
echo "https://file.example" >"$file"
prints "the file without the variable" "" "https://file.example"
prints "the variable before the file" "https://env.example" "https://env.example"
refuses "a variable without a scheme" "env.example" BUGKIT_COCKPIT_URL
echo "file.example" >"$file"
refuses "a file without a scheme" "" "$file"
exit $rc
