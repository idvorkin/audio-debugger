#!/usr/bin/env bash
# Prints the address of the Cockpit whose /builds the phone app checks for updates: BUGKIT_COCKPIT_URL, else
# ~/.config/bug-kit/cockpit-url.local. An address without http(s):// and a host is refused, since BugKit ignores it.
set -euo pipefail
file="$HOME/.config/bug-kit/cockpit-url.local"
url=${BUGKIT_COCKPIT_URL:-}
from="BUGKIT_COCKPIT_URL"
if [ -z "$url" ] && [ -s "$file" ]; then
  url=$(tr -d '[:space:]' <"$file")
  from=$file
fi
if [ -z "$url" ]; then
  echo "error: no Cockpit address, so the app could not look for updates: set BUGKIT_COCKPIT_URL=https://<host> or write it to ~/.config/bug-kit/cockpit-url.local" >&2
  exit 1
fi
if ! [[ "$url" =~ ^https?://[^/]+ ]]; then
  echo "error: the Cockpit address in $from is not http(s)://<host>" >&2
  exit 1
fi
echo "$url"
