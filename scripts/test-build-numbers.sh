#!/bin/bash
# Self-test for stamp-build-number.sh and check-build-numbers.sh, on fixtures (a throwaway git repo and fake .app
# bundles). The oracle is git's own commit count in the fixture repo.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
t=$(mktemp -d) && trap 'rm -rf "$t"' EXIT
fail=0
ok() { echo "ok   $1"; }
bad() { echo "BAD  $1"; fail=1; }
plist() { /usr/libexec/PlistBuddy -c "Add :CFBundleIdentifier string $2" -c "Add :CFBundleVersion string $3" "$1" >/dev/null; }

git init -q "$t/repo" && for i in 1 2 3; do git -C "$t/repo" -c user.name=t -c user.email=t@t commit -q --allow-empty -m "c$i"; done
count=$(git -C "$t/repo" rev-list --count HEAD)

# 1. The placeholder "1" becomes the commit count.
plist "$t/a.plist" com.x.app 1
CURRENT_PROJECT_VERSION=1 "$here/stamp-build-number.sh" "$t/a.plist" "$t/repo" >/dev/null
[ "$(plutil -extract CFBundleVersion raw "$t/a.plist")" = "$count" ] && ok "placeholder stamped with the commit count ($count)" || bad "placeholder not stamped"

# 2. A passed-in value wins: the script leaves the plist alone.
plist "$t/b.plist" com.x.app 777
CURRENT_PROJECT_VERSION=777 "$here/stamp-build-number.sh" "$t/b.plist" "$t/repo" >/dev/null
[ "$(plutil -extract CFBundleVersion raw "$t/b.plist")" = 777 ] && ok "an explicit CURRENT_PROJECT_VERSION is kept" || bad "explicit value overwritten"

# 3. A shallow clone or a missing plist never fails the build.
"$here/stamp-build-number.sh" "$t/missing.plist" "$t/repo" >/dev/null && ok "a missing plist doesn't fail" || bad "missing plist failed"
git clone -q --depth 1 "file://$t/repo" "$t/shallow" 2>/dev/null
plist "$t/c.plist" com.x.app 1
CURRENT_PROJECT_VERSION=1 "$here/stamp-build-number.sh" "$t/c.plist" "$t/shallow" >/dev/null && [ "$(plutil -extract CFBundleVersion raw "$t/c.plist")" = 1 ] && ok "a shallow clone keeps 1 without failing" || bad "shallow clone"

# 4. check-build-numbers: agreeing bundles pass, a mismatch or the placeholder fails.
mk() { mkdir -p "$1/Watch/W.app/PlugIns/C.appex" "$1/PlugIns/X.appex"; plist "$1/Info.plist" com.x.app "$2"; plist "$1/Watch/W.app/Info.plist" com.x.app.watch "$3"; plist "$1/Watch/W.app/PlugIns/C.appex/Info.plist" com.x.app.watch.c "$3"; plist "$1/PlugIns/X.appex/Info.plist" com.x.app.x "$2"; }
mk "$t/good.app" 42 42
"$here/check-build-numbers.sh" "$t/good.app" 42 >/dev/null && ok "matching bundles pass" || bad "matching bundles rejected"
mk "$t/split.app" 42 41
"$here/check-build-numbers.sh" "$t/split.app" >/dev/null 2>&1 && bad "a watch app out of step passed" || ok "a watch app out of step fails"
mk "$t/one.app" 1 1
"$here/check-build-numbers.sh" "$t/one.app" >/dev/null 2>&1 && bad "the placeholder 1 passed" || ok "the placeholder 1 fails"
exit $fail
