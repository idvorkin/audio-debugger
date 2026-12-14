#!/usr/bin/env bash
# Fails when a tracked file holds an Apple device's hardware UDID: 8 hex digits, a dash, 16 hex digits, what
# `xcrun devicectl list devices` shows for an iPhone, iPad or watch. The repo is public, so device ids live only in the
# gitignored scripts/phone-udid.local (Igor, 2026-12-14). Prints file:line, never the id itself. Run by `just test`.
set -uo pipefail
cd "$(git rev-parse --show-toplevel)" || exit 2
rc=0
hits=$(git grep -nIE '[0-9A-Fa-f]{8}-[0-9A-Fa-f]{16}' | cut -d: -f1,2)
if [ -n "$hits" ]; then
  echo "device UDID committed (the repo is public; put it in scripts/phone-udid.local or DEVICE=<udid>):" >&2
  echo "$hits" | sed 's/^/  /' >&2
  rc=1
fi
if [ -n "$(git ls-files scripts/phone-udid scripts/phone-udid.local)" ]; then
  echo "scripts/phone-udid or scripts/phone-udid.local is tracked: the phone's id stays in the untracked .local file" >&2
  rc=1
fi
exit $rc
