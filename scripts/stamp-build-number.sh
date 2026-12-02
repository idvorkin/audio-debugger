#!/usr/bin/env bash
# Every iOS build of Audio Debugger carries the commit count as its build number (CFBundleVersion), whoever builds it:
# `just iphone`, Xcode or a simulator run. Without it every build read "1.0 (1)", so iOS treated a newer over-the-air
# build from the Cockpit's /builds page as already installed and did nothing (2026-12-01; Context Grabber #1585).
# An explicit CURRENT_PROJECT_VERSION always wins; this only fills in the placeholder "1".
# Usage (an Xcode build phase, before signing): stamp-build-number.sh <built Info.plist> [repo]
# Never fails the build: a missing plist, a repo it can't read or a shallow clone keeps "1" and says why.
set -uo pipefail
plist=${1:?the built Info.plist}
repo=${2:-${SRCROOT:-.}/..}
[ -f "$plist" ] || { echo "stamp-build-number: no Info.plist at $plist; left as built"; exit 0; }
buddy=/usr/libexec/PlistBuddy

if [ "${CURRENT_PROJECT_VERSION:-1}" = 1 ]; then
  if [ "$(git -C "$repo" rev-parse --is-shallow-repository 2>/dev/null)" = true ]; then
    echo "stamp-build-number: a shallow clone can't count its commits; CFBundleVersion stays 1"
  elif count=$(git -C "$repo" rev-list --count HEAD 2>/dev/null) && [ -n "$count" ]; then
    "$buddy" -c "Set :CFBundleVersion $count" "$plist" && echo "stamp-build-number: CFBundleVersion $count"
  else
    echo "stamp-build-number: can't count the commits in $repo; CFBundleVersion stays 1"
  fi
fi

# The commit, only where the plist asks for one (the app and the share extension) and nobody passed it.
if [ "${GIT_SHA:-dev}" = dev ] && "$buddy" -c "Print :GitSha" "$plist" >/dev/null 2>&1; then
  if sha=$(git -C "$repo" rev-parse --short HEAD 2>/dev/null) && [ -n "$sha" ]; then
    "$buddy" -c "Set :GitSha $sha" "$plist" && echo "stamp-build-number: GitSha $sha"
  fi
fi
exit 0
