#!/usr/bin/env bash
# check-build-numbers.sh <.app or .ipa> [expected]: every bundle inside (the app and any extension) has
# the same CFBundleVersion, and it isn't the placeholder "1" (or equals [expected] when given). Prints each bundle and
# exits 1 on a mismatch. An install with mismatched bundle versions fails; a build stuck at "1" can't replace another.
set -uo pipefail
src=${1:?an .app or .ipa}
want=${2:-}
tmp=
if [ "${src##*.}" = ipa ]; then
  tmp=$(mktemp -d) && trap 'rm -rf "$tmp"' EXIT
  unzip -q -o "$src" -d "$tmp" || { echo "check-build-numbers: can't unzip $src" >&2; exit 2; }
  src=$(find "$tmp/Payload" -maxdepth 1 -name '*.app' | head -1)
fi
[ -d "$src" ] || { echo "check-build-numbers: no app at $src" >&2; exit 2; }
versions=()
while IFS= read -r plist; do
  case "$plist" in */Frameworks/*|*.bundle/*) continue ;; esac
  id=$(plutil -extract CFBundleIdentifier raw "$plist" 2>/dev/null) || continue
  v=$(plutil -extract CFBundleVersion raw "$plist" 2>/dev/null) || continue
  echo "$id $v"
  versions+=("$v")
done < <(find "$src" -name Info.plist -not -path '*/Frameworks/*')
[ ${#versions[@]} -gt 0 ] || { echo "check-build-numbers: no bundles in $src" >&2; exit 2; }
first=${versions[0]}
for v in "${versions[@]}"; do
  [ "$v" = "$first" ] || { echo "check-build-numbers: bundles disagree ($first vs $v)" >&2; exit 1; }
done
[ "$first" != 1 ] || { echo "check-build-numbers: still the placeholder build number 1" >&2; exit 1; }
[ -z "$want" ] || [ "$first" = "$want" ] || { echo "check-build-numbers: $first, expected $want" >&2; exit 1; }
echo "check-build-numbers: all ${#versions[@]} bundles are $first"
