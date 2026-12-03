#!/bin/bash
# Self-test for stamp-build-number.sh and check-build-numbers.sh, on fixtures (a throwaway git repo and fake .app
# bundles). The fixture repo has three commits.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
fail=0
ok() { echo "ok   $1"; }
bad() { echo "BAD  $1"; fail=1; }
plist() { /usr/libexec/PlistBuddy -c "Add :CFBundleIdentifier string $2" -c "Add :CFBundleVersion string $3" "$1" >/dev/null; }

git init -q "$t/repo"
for i in 1 2 3; do
  git -C "$t/repo" -c user.name=t -c user.email=t@t -c commit.gpgsign=false commit -q --allow-empty -m "c$i"
done

# 1. The placeholder "1" becomes the commit count.
plist "$t/a.plist" com.x.app 1
env -u CURRENT_PROJECT_VERSION "$here/stamp-build-number.sh" "$t/a.plist" "$t/repo" >/dev/null
[ "$(plutil -extract CFBundleVersion raw "$t/a.plist")" = 3 ] && ok "placeholder stamped with the commit count (3)" || bad "placeholder not stamped"

# 2. A passed-in value wins: the script leaves the plist alone.
for version in 1 777; do
  plist "$t/b-$version.plist" com.x.app "$version"
  CURRENT_PROJECT_VERSION="$version" "$here/stamp-build-number.sh" "$t/b-$version.plist" "$t/repo" >/dev/null
  [ "$(plutil -extract CFBundleVersion raw "$t/b-$version.plist")" = "$version" ] && ok "explicit version $version is kept" || bad "explicit version $version overwritten"
done

# 3. A shallow clone or a missing plist never fails the build.
if missing_log=$(env -u CURRENT_PROJECT_VERSION "$here/stamp-build-number.sh" "$t/missing.plist" "$t/repo") &&
    [[ "$missing_log" == *"no Info.plist"* ]]; then
  ok "a missing plist is reported without failing"
else
  bad "missing plist diagnostic or exit status"
fi
git clone -q --depth 1 "file://$t/repo" "$t/shallow"
plist "$t/c.plist" com.x.app 3
if shallow_log=$(env -u CURRENT_PROJECT_VERSION "$here/stamp-build-number.sh" "$t/c.plist" "$t/shallow") &&
    [[ "$shallow_log" == *"a shallow clone"* ]] && [ "$(plutil -extract CFBundleVersion raw "$t/c.plist")" = 1 ]; then
  ok "a shallow clone reports why it uses 1"
else
  bad "shallow clone diagnostic, exit status or build number"
fi

# 4. check-build-numbers: agreeing bundles pass, a mismatch or the placeholder fails.
mk() { mkdir -p "$1/Watch/W.app/PlugIns/C.appex" "$1/PlugIns/X.appex"; plist "$1/Info.plist" com.x.app "$2"; plist "$1/Watch/W.app/Info.plist" com.x.app.watch "$3"; plist "$1/Watch/W.app/PlugIns/C.appex/Info.plist" com.x.app.watch.c "$3"; plist "$1/PlugIns/X.appex/Info.plist" com.x.app.x "$2"; }
mk "$t/good.app" 42 42
"$here/check-build-numbers.sh" "$t/good.app" 42 >/dev/null && ok "matching bundles pass" || bad "matching bundles rejected"
mk "$t/split.app" 42 41
"$here/check-build-numbers.sh" "$t/split.app" >/dev/null 2>&1 && bad "a watch app out of step passed" || ok "a watch app out of step fails"
mk "$t/one.app" 1 1
"$here/check-build-numbers.sh" "$t/one.app" >/dev/null 2>&1 && bad "the placeholder 1 passed" || ok "the placeholder 1 fails"
"$here/check-build-numbers.sh" "$t/one.app" 1 >/dev/null && ok "explicitly expecting version 1 passes" || bad "expected version 1 rejected"
mk "$t/incomplete.app" 42 42
extension_plist="$t/incomplete.app/PlugIns/X.appex/Info.plist"
for key in CFBundleIdentifier CFBundleVersion; do
  cp "$t/good.app/PlugIns/X.appex/Info.plist" "$extension_plist"
  plutil -remove "$key" "$extension_plist"
  "$here/check-build-numbers.sh" "$t/incomplete.app" 42 >/dev/null 2>&1 && bad "missing $key passed" || ok "missing $key fails"
done
rm "$extension_plist"
"$here/check-build-numbers.sh" "$t/incomplete.app" 42 >/dev/null 2>&1 && bad "missing Info.plist passed" || ok "missing Info.plist fails"
exit $fail
