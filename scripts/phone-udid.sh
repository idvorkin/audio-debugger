#!/usr/bin/env bash
# Prints the iPhone's hardware UDID: DEVICE=<udid>, else the untracked scripts/phone-udid.local, this checkout's or
# else the main checkout's (so the build lane's pinned worktree needs no copy of its own). The id is never committed:
# the repo is public (Igor, 2026-12-14); scripts/check-no-udids.sh, in `just test`, fails a branch that commits one.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
common=$(git -C "$here" rev-parse --path-format=absolute --git-common-dir 2>/dev/null || true)
if [ -n "${DEVICE:-}" ]; then
  echo "$DEVICE"
  exit 0
fi
for file in "$here/phone-udid.local" ${common:+"$(dirname "$common")/scripts/phone-udid.local"}; do
  if [ -s "$file" ]; then
    tr -d '[:space:]' <"$file"
    echo
    exit 0
  fi
done
echo "no phone id: set DEVICE=<udid> or write it to scripts/phone-udid.local (\`xcrun devicectl list devices\` shows it)" >&2
exit 1
