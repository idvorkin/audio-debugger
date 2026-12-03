#!/usr/bin/env bash
# check-build-numbers.sh <.app or .ipa> [expected]: every bundle inside (the app and any extension) has
# the same CFBundleVersion, and it isn't the placeholder "1" (or equals [expected] when given). Prints each bundle and
# exits 1 on a mismatch.
set -uo pipefail
src=${1:?an .app or .ipa}
want=${2:-}
if [ "${src##*.}" = ipa ]; then
  tmp=$(mktemp -d) || exit 2
  trap 'rm -rf "$tmp"' EXIT
  unzip -q -o "$src" -d "$tmp" || { echo "check-build-numbers: can't unzip $src" >&2; exit 2; }
  src=$(find "$tmp/Payload" -maxdepth 1 -name '*.app' | head -1)
fi
[ -d "$src" ] || { echo "check-build-numbers: no app at $src" >&2; exit 2; }
bundles=$(find "$src" -type d \( -name Frameworks -o -name '*.bundle' \) -prune -o \
  -type d \( -name '*.app' -o -name '*.appex' \) -print) || exit 2
[ -n "$bundles" ] || { echo "check-build-numbers: no bundles in $src" >&2; exit 2; }
versions=()
while IFS= read -r bundle; do
  plist="$bundle/Info.plist"
  id=$(plutil -extract CFBundleIdentifier raw -expect string "$plist" 2>/dev/null) && [ -n "$id" ] || {
    echo "check-build-numbers: no readable CFBundleIdentifier in $plist" >&2
    exit 2
  }
  v=$(plutil -extract CFBundleVersion raw -expect string "$plist" 2>/dev/null) && [ -n "$v" ] || {
    echo "check-build-numbers: no readable CFBundleVersion in $plist" >&2
    exit 2
  }
  echo "$id $v"
  versions+=("$v")
done <<< "$bundles"
first=${versions[0]}
for v in "${versions[@]}"; do
  [ "$v" = "$first" ] || { echo "check-build-numbers: bundles disagree ($first vs $v)" >&2; exit 1; }
done
if [ -n "$want" ]; then
  [ "$first" = "$want" ] || { echo "check-build-numbers: $first, expected $want" >&2; exit 1; }
else
  [ "$first" != 1 ] || { echo "check-build-numbers: still the placeholder build number 1" >&2; exit 1; }
fi
echo "check-build-numbers: all ${#versions[@]} bundles are $first"
