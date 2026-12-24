#!/usr/bin/env bash
# Prints the address of the Cockpit whose /builds the phone app checks for updates: BUGKIT_COCKPIT_URL, else the
# untracked scripts/cockpit-url.local (this checkout's, else the main checkout's), else
# ~/.config/bug-kit/cockpit-url.local. An address without http(s):// and a host is refused, since BugKit ignores it.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
common=$(git -C "$here" rev-parse --path-format=absolute --git-common-dir 2>/dev/null || true)
url=${BUGKIT_COCKPIT_URL:-}
from="BUGKIT_COCKPIT_URL"
if [ -z "$url" ]; then
  for file in "$here/cockpit-url.local" ${common:+"$(dirname "$common")/scripts/cockpit-url.local"} \
    "${XDG_CONFIG_HOME:-$HOME/.config}/bug-kit/cockpit-url.local"; do
    [ -s "$file" ] || continue
    url=$(tr -d '[:space:]' <"$file")
    from=$file
    break
  done
fi
if [ -z "$url" ]; then
  echo "error: no Cockpit address, so the app could not look for updates: set BUGKIT_COCKPIT_URL=https://<host> or write it to ~/.config/bug-kit/cockpit-url.local (or scripts/cockpit-url.local)" >&2
  exit 1
fi
if ! [[ "$url" =~ ^https?://[^/]+ ]]; then
  echo "error: the Cockpit address in $from is not http(s)://<host>" >&2
  exit 1
fi
echo "$url"
