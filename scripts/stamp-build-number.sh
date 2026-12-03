#!/usr/bin/env bash
# An explicit CURRENT_PROJECT_VERSION supplies CFBundleVersion. Otherwise the commit count identifies the build.
# Usage (an Xcode build phase, before signing): stamp-build-number.sh <built Info.plist> [repo]
# Never fails the build: a missing plist, a repo it can't read or a shallow clone keeps "1" and says why.
set -uo pipefail
plist=${1:?the built Info.plist}
repo=${2:-${SRCROOT:-.}/..}
[ -f "$plist" ] || { echo "stamp-build-number: no Info.plist at $plist; left as built"; exit 0; }
buddy=/usr/libexec/PlistBuddy

if [ -z "${CURRENT_PROJECT_VERSION:-}" ]; then
  if [ "$(git -C "$repo" rev-parse --is-shallow-repository 2>/dev/null)" = true ]; then
    echo "stamp-build-number: a shallow clone can't count its commits; CFBundleVersion stays 1"
  elif count=$(git -C "$repo" rev-list --count HEAD 2>/dev/null) && [ -n "$count" ]; then
    "$buddy" -c "Set :CFBundleVersion $count" "$plist" && echo "stamp-build-number: CFBundleVersion $count"
  else
    echo "stamp-build-number: can't count the commits in $repo; CFBundleVersion stays 1"
  fi
fi
exit 0
