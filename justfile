app := "build/Audio Debugger.app"
installed := "/Applications/" + file_name(app)
# With the Command Line Tools, finding Swift Testing's macros through the plugin server fails on about two builds
# in three ("plugin for module 'TestingMacros' not found"). Loading the library in-process never has.
testing_macros := "/Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing/libTestingMacros.dylib"

# Shared entry points across Igor's native repos: just build, test, install, run.
alias build := app
alias install := live-install

default:
    @just --list

# Host tests for AudioCore. The first rung of the test ladder.
test:
    #!/usr/bin/env bash
    # pipefail: a failing suite must fail the recipe instead of hiding behind tail's exit 0.
    set -uo pipefail
    # No device UDID in a tracked file: the repo is public (scripts/phone-udid.local holds it).
    scripts/check-no-udids.sh; udids=$?
    scripts/test-ledger-column.sh; ledger=$?
    scripts/test-cockpit-url.sh; cockpit=$?
    swift test -Xswiftc -load-plugin-library -Xswiftc "{{testing_macros}}" 2>&1 | grep -E "error:|✘|Test run" | tail -20
    rc=$?
    [ "$udids" = 0 ] && [ "$ledger" = 0 ] && [ "$cockpit" = 0 ] || exit 1
    exit $rc

swift_files := "Sources Tests iOS scripts Package.swift"

# Format every Swift file in place to the house style (.swift-format).
fmt:
    swift format format -i -r {{swift_files}}

# Style (swift-format) and crashes waiting to happen (SwiftLint: force unwrap, cast and try in the app code).
lint:
    swift format lint --strict -r {{swift_files}}
    swiftlint lint --strict --quiet

# Every lint, then every host test: the whole host rung (chop-conventions ios-codev recipes.md).
test-full: lint test

# Build a release binary and wrap it into a signed app bundle (the microphone permission needs the bundle).
app:
    #!/usr/bin/env bash
    set -uo pipefail
    out=$(swift build -c release 2>&1)
    echo "$out" | grep -E "error:|Build complete"
    echo "$out" | grep -q "Build complete" || exit 1
    rm -rf "{{app}}"
    mkdir -p "{{app}}/Contents/MacOS" "{{app}}/Contents/Resources"
    cp "$(swift build -c release --show-bin-path)/AudioDebugger" "{{app}}/Contents/MacOS/"
    cp Support/Info.plist "{{app}}/Contents/"
    cp Support/AppIcon.icns "{{app}}/Contents/Resources/"
    # H opens the noise explainer from the bundle, so it works offline.
    cp docs/noise.html "{{app}}/Contents/Resources/"
    git describe --always --dirty > "{{app}}/Contents/Resources/commit.txt" 2>/dev/null || echo none > "{{app}}/Contents/Resources/commit.txt"
    # BugKit's About reads the build's commit and the repository from Info.plist.
    /usr/libexec/PlistBuddy -c "Add :BugKitCommit string $(git describe --always --dirty --abbrev=40 --exclude='*' 2>/dev/null || echo unknown)" \
      -c "Add :BugKitRepositoryURL string https://github.com/idvorkin/audio-debugger" "{{app}}/Contents/Info.plist"
    # What's new: the last month of commits by story (BugKit's script; never fails the build).
    sh .build/checkouts/bug-kit/scripts/whats-new.sh "{{app}}/Contents/Resources/whats-new.json" --repo . \
      --base-url "https://github.com/idvorkin/audio-debugger/blob/main/docs/stories/" >/dev/null 2>&1 || true
    # Signed with the Mac's Apple Development identity so the designated requirement is the same every build and
    # macOS keeps the microphone permission across rebuilds. Ad-hoc only when there is no identity.
    id="${AD_SIGN_IDENTITY:-$(security find-identity -v -p codesigning | awk '/Apple Development/ {print $2; exit}')}"
    [ -n "$id" ] || echo "warning: no Apple Development identity: ad-hoc signing, so macOS asks for the mic again" >&2
    codesign --force --sign "${id:--}" "{{app}}"

_quit-app:
    #!/usr/bin/env bash
    if pgrep -x AudioDebugger >/dev/null; then pkill -x AudioDebugger; sleep 1; fi

# Build the app and open it: the top rung (a real mic and Igor's ears).
run: app _quit-app
    open "{{app}}"

# Symlink /Applications to this checkout's build, so each `just app` is what Spotlight and the Dock open.
live-install: app
    rm -rf "{{installed}}"
    ln -s "{{justfile_directory()}}/{{app}}" "{{installed}}"

# Open the app in the background (on `mic` if given, e.g. `just selftest 6 MacBook`), muted, run the scripted flow
# (levels, mic list, replay, noise reduction, voice boost, pause, seek, restart) and print its log. Plays nothing.
# Its own instance (`open -n`), so an Audio Debugger Igor has open keeps running: the recipe reads only that
# instance's log and stops only its PID, never an app by name (story 026).
selftest seconds="6" mic="": app
    #!/usr/bin/env bash
    set -uo pipefail
    start=$(date "+%Y-%m-%d %H:%M:%S")
    mic=()
    [ -n "{{mic}}" ] && mic=(--mic "{{mic}}")
    exe="$(cd "{{app}}" && pwd -P)/Contents/MacOS/AudioDebugger"
    before=" $(pgrep -x AudioDebugger | tr '\n' ' ') "
    open -n -g -j "{{app}}" --args --selftest {{seconds}} ${mic[@]+"${mic[@]}"} || { echo "selftest: open failed"; exit 1; }
    pid=""
    for _ in $(seq 100); do
      for p in $(pgrep -x AudioDebugger); do
        [[ "$before" == *" $p "* ]] && continue
        [[ "$(ps -o args= -p "$p")" == "$exe --selftest"* ]] && { pid=$p; break; }
      done
      [ -n "$pid" ] && break
      sleep 0.1
    done
    [ -n "$pid" ] || { echo "selftest: its instance never appeared"; exit 1; }
    # The script takes `seconds` of capture and then about half a minute; past a further minute it is stuck.
    deadline=$((SECONDS + {{seconds}} + 90))
    while kill -0 "$pid" 2>/dev/null && [ $SECONDS -lt $deadline ]; do sleep 0.5; done
    rc=0
    if kill -0 "$pid" 2>/dev/null; then
      echo "selftest: instance $pid still running $(({{seconds}} + 90)) s in: stopping it (only it)"
      kill -TERM "$pid"; sleep 2; kill -0 "$pid" 2>/dev/null && kill -KILL "$pid"
      rc=1
    fi
    log show --start "$start" --predicate "subsystem == \"com.idvorkin.audiodebugger\" AND processID == $pid" \
      --info --style compact | grep -vE "^Timestamp|^Filtering" | cut -c 25-
    exit $rc

# README screenshots into docs/: the app opens in the background (no focus taken) on `mic`, muted, for ~15 s;
# each shot is its window, captured by `screencapture -l` (the terminal's Screen Recording permission).
screenshots mic="MacBook": app _quit-app
    #!/usr/bin/env bash
    set -uo pipefail
    dir="$HOME/tmp/agent/audio-debugger/screens"
    rm -rf "$dir"; mkdir -p "$dir"
    open -g "{{app}}" --args --screenshots "$dir" --mic "{{mic}}"
    for shot in live replay compare picker; do
      for _ in $(seq 60); do [ -f "$dir/$shot.wid" ] && break; sleep 0.5; done
      [ -f "$dir/$shot.wid" ] || { echo "no $shot shot"; exit 1; }
      screencapture -o -x -l "$(cat "$dir/$shot.wid")" "docs/$shot.png" || exit 1
      echo "docs/$shot.png"
    done
    # The key sheet is drawn by the app itself: screencapture can't grab a background app's sheet window.
    for _ in $(seq 20); do [ -f "$dir/keys.png" ] && break; sleep 0.5; done
    [ -f "$dir/keys.png" ] || { echo "no keys shot"; exit 1; }
    cp "$dir/keys.png" docs/keys.png && echo docs/keys.png

# Redraw the app icon (scripts/make-icon.swift) into the iOS asset catalog and the Mac's Support/AppIcon.icns.
icon:
    #!/usr/bin/env bash
    set -euo pipefail
    png=iOS/Assets.xcassets/AppIcon.appiconset/AppIcon.png
    swift scripts/make-icon.swift "$png"
    tmp=$(mktemp -d)
    trap 'rm -rf "$tmp"' EXIT
    set="$tmp/AppIcon.iconset"
    mkdir -p "$set"
    for px in 16 32 128 256 512; do
      sips -z $px $px "$png" --out "$set/icon_${px}x${px}.png" >/dev/null
      sips -z $((px * 2)) $((px * 2)) "$png" --out "$set/icon_${px}x${px}@2x.png" >/dev/null
    done
    iconutil -c icns "$set" -o Support/AppIcon.icns
    echo Support/AppIcon.icns

# The session log (JSON Lines) of the newest launch: everything the app saw and did.
session-log:
    #!/usr/bin/env bash
    set -uo pipefail
    # Quoted: the path has a space ("Application Support"), which split an unquoted `xargs cat` in two.
    f="$(\ls -t "$HOME/Library/Application Support/AudioDebugger/logs/"*.jsonl 2>/dev/null | head -1)"
    [ -n "$f" ] || { echo "no session logs yet (just run first)"; exit 1; }
    jq -c . "$f"

# Stream the app's log (mics, levels, replay, processing).
logs:
    log stream --predicate 'subsystem == "com.idvorkin.audiodebugger"' --level info

# ---- iPhone and iPad (Xcode). Everything below is the build lane: run it under ~/tmp/agent/locks/build.lock, ----
# ---- except test-sim, which builds nothing and shares the Mac's simulators by lock (with-simulator.sh).      ----

# Release on a device: in Debug, AudioCore's DSP is unoptimized (denoise + boost of a 5 s clip took 2.5 s on the
# simulator, 15 ms in the Mac's release build).
ios_app := "build/ios/Build/Products/Release-iphoneos/Audio Debugger.app"
ios_sim_app := "build/ios/Build/Products/Debug-iphonesimulator/Audio Debugger.app"
# Igor's iPhone: DEVICE=<udid>, else the untracked scripts/phone-udid.local (the repo is public, so the id is never
# committed; `just test` fails a branch that commits one). scripts/phone-udid.sh reads it.
iphone_udid := `scripts/phone-udid.sh 2>/dev/null || true`

# Over the air: this commit, Release and development-signed with the App Store Connect key, on the Cockpit's /builds
# page through bug-kit's shared ota-build.sh (bug-kit story 048), from the pinned checkout so the uploader names
# builds the way this app's BugKit filters them. It generates the project, archives with the build number set to the commit count, exports, checks the bundle and copies within a time
# limit (75: the Cockpit or the lane was unavailable; 78: a signing credential needs a person). The key comes from
# scripts/asc-key.local, else ~/.config/bug-kit/asc-key.local. It takes build.lock and xcode-signing.lock itself:
# never wrap it in them. Every merge to main is published this way, so installed builds can offer the newer one.
ota:
    #!/usr/bin/env bash
    set -uo pipefail
    cockpit=$(scripts/cockpit-url.sh) || exit 1
    swift package --force-resolved-versions resolve || exit $?
    ota=.build/checkouts/bug-kit/scripts/ota-build.sh
    [ -x "$ota" ] || { echo "ota: no executable BugKit uploader at $ota" >&2; exit 69; }
    exec "$ota" --project iOS/AudioDebuggerPhone.xcodeproj --scheme AudioDebuggerPhone --name audio-debugger \
      --derived build/ota --before 'just ios-project' --setting BUGKIT_COCKPIT_URL="$cockpit"

# Generate the iOS Xcode project from iOS/project.yml (xcodegen; not checked in), resolving BugKit at the revision
# the Mac's committed Package.resolved pins.
ios-project:
    cd iOS && xcodegen generate --quiet
    mkdir -p iOS/AudioDebuggerPhone.xcodeproj/project.xcworkspace/xcshareddata/swiftpm
    cp Package.resolved iOS/AudioDebuggerPhone.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved

# Build the iOS app for the simulator: AudioCore, the shared app layer and iOS's own files (iOS/).
ios-build: ios-project
    #!/usr/bin/env bash
    set -uo pipefail
    cockpit=$(scripts/cockpit-url.sh) || {
      cockpit=""
      echo "warning: building without a Cockpit address: this app never looks for updates" >&2
    }
    xcodebuild -project iOS/AudioDebuggerPhone.xcodeproj -scheme AudioDebuggerPhone \
      -destination 'generic/platform=iOS Simulator' -derivedDataPath build/ios \
      BUGKIT_COCKPIT_URL="$cockpit" BUGKIT_COMMIT="$(git describe --always --dirty --abbrev=40 --exclude='*')" build 2>&1 | just _xcb
    grep -q "BUILD SUCCEEDED" build/ios/xcodebuild.log

# xcodebuild's output for a person: errors only. The whole raw output is kept in build/ios/xcodebuild.log, and pass
# or fail is read from there, never from the filtered output.
_xcb:
    #!/usr/bin/env bash
    mkdir -p build/ios
    cat > build/ios/xcodebuild.log
    grep -E "error:|BUILD (SUCCEEDED|FAILED)" build/ios/xcodebuild.log | sort -u | head -40
    echo "full log: build/ios/xcodebuild.log"

# ad-egf: bug-kit's with-simulator.sh (bug-kit #47, #180) shares the Mac's simulators by lock. It holds this one's
# lock (~/tmp/agent/locks/sim-audio-debugger-iphone.lock), so a second run waits instead of taking it over and no
# other app shuts it down (up to 10 minutes for that lock); it waits (up to 10 more) for room under the Mac's cap of
# booted simulators, other apps' too (another app may keep one per build lane booted), and to make room shuts down
# only an idle one no run holds, never a held one; it boots ours and shuts it down however this ends. No build.lock
# around it: that is the first build lane's lock. So it builds nothing: run `just ios-build` first, in the lane.
#
# The selftest's flow on a headless iPhone simulator (`audio-debugger-iphone`, made on first use), muted, then the
# app's log. The simulator's mic is the Mac's default input. Shuts the simulator down however it ends.
test-sim seconds="6":
    #!/usr/bin/env bash
    set -uo pipefail
    sim=audio-debugger-iphone
    fail() { echo "test-sim FAILED: $*" >&2; exit 1; }
    [ -d "{{ios_sim_app}}" ] || fail "no simulator build: run just ios-build first, under build.lock"
    if ! xcrun simctl list devices available | grep -q "$sim ("; then
      type=$(xcrun simctl list devicetypes | grep -o 'com.apple.CoreSimulator.SimDeviceType.iPhone-17[^)]*' | head -1)
      xcrun simctl create "$sim" "$type" >/dev/null || fail "could not create $sim"
    fi
    guard=.build/checkouts/bug-kit/scripts/with-simulator.sh
    swift package resolve >/dev/null && [ -f "$guard" ] || fail "no bug-kit checkout for with-simulator.sh"
    bash "$guard" "$sim" --wait 600 -- just _test-sim-held {{seconds}}
    rc=$?
    [ $rc = 75 ] && fail "the simulator stayed busy for up to 20 minutes (with-simulator.sh's message is above)"
    exit $rc

# The selftest's run on the booted simulator; with-simulator.sh calls it with SIM_UDID set.
_test-sim-held seconds:
    #!/usr/bin/env bash
    set -uo pipefail
    sim="$SIM_UDID" bundle=com.idvorkin.audiodebugger
    fail() { echo "test-sim FAILED: $*" >&2; exit 1; }
    xcrun simctl install "$sim" "{{ios_sim_app}}" || fail "install"
    xcrun simctl privacy "$sim" grant microphone "$bundle" || fail "could not grant the microphone"
    start=$(date "+%Y-%m-%d %H:%M:%S")
    xcrun simctl launch --terminate-running-process "$sim" "$bundle" --selftest {{seconds}} >/dev/null || fail "launch"
    # The script quits the app at its end, about 10 s after the capture: wait for it to be gone. Into a variable
    # first: `| grep -q` under pipefail fails on a match.
    running=yes
    for _ in $(seq 1 $(( {{seconds}} + 60 ))); do
      sleep 1
      jobs=$(xcrun simctl spawn "$sim" launchctl list)
      grep -q "UIKitApplication:$bundle" <<<"$jobs" || { running=no; break; }
    done
    log=$(xcrun simctl spawn "$sim" log show --start "$start" --predicate 'subsystem == "com.idvorkin.audiodebugger"' --info --style compact \
      | grep -vE "^Timestamp|^Filtering" | cut -c 25-)
    echo "$log"
    [ $running = no ] || { xcrun simctl terminate "$sim" "$bundle" 2>/dev/null; fail "timed out: the script was still running"; }
    grep -q "selftest done" <<<"$log" || fail "the app ended before the script finished"
    grep -q "replay open true" <<<"$log" || fail "replay did not open"

# Takes the signing lock itself: wrap it in build.lock only. `phone` (the default) is Igor's iPhone; another device
# is its UDID from `xcrun devicectl list devices` (an iPad's too).
# Build, install and open the app on one device (phone or a UDID), then record it in the ledger as phone or iPad.
device target="phone":
    #!/usr/bin/env bash
    case "{{target}}" in
      phone) id="{{iphone_udid}}"; [ -n "$id" ] || { scripts/phone-udid.sh >/dev/null; exit 1; } ;;
      ipad) echo "error: just device ipad: this repo keeps no iPad id; pass the iPad's UDID: just device <udid>" >&2; exit 64 ;;
      *) id="{{target}}" ;;
    esac
    mkdir -p "$HOME/tmp/agent/locks"
    lockf -k -t 900 "$HOME/tmp/agent/locks/xcode-signing.lock" just _device-locked "$id"; rc=$?
    [ $rc = 75 ] && echo "error: no signing build: the signing lock was not free within 15 minutes" >&2
    exit $rc

# `just device` under the signing lock; not run by itself.
_device-locked device:
    #!/usr/bin/env bash
    set -uo pipefail
    cockpit=$(scripts/cockpit-url.sh) || exit 1
    just ios-project || exit 1
    # bug-kit's signing guard, the pinned version's (resolved every time, so a stale checkout never runs). Since
    # BugKit 0.4.14 (bug-kit story 029) it signs with the Mac's App Store Connect key (ASC_KEY_* in the environment,
    # else ~/.config/bug-kit/asc-key.local), so the build never needs Xcode's Apple ID, and redacts the key's values
    # from the output; BUGKIT_ASC_KEY=0 turns that off for one build. A keyed build starts locked or not; an unkeyed one
    # waits for an unlocked screen. On "No Accounts" it returns 78: stop, never retry.
    guard=.build/checkouts/bug-kit/scripts/signing-guard.sh
    swift package resolve >/dev/null && [ -f "$guard" ] || { echo "error: no bug-kit checkout for the signing guard" >&2; exit 1; }
    bash "$guard" xcodebuild -project iOS/AudioDebuggerPhone.xcodeproj -scheme AudioDebuggerPhone \
      -destination "platform=iOS,id={{device}}" -derivedDataPath build/ios -configuration Release \
      -allowProvisioningUpdates -allowProvisioningDeviceRegistration \
      BUGKIT_COCKPIT_URL="$cockpit" BUGKIT_COMMIT="$(git describe --always --dirty --abbrev=40 --exclude='*')" build 2>&1 | just _xcb
    rc=${PIPESTATUS[0]}
    if [ "$rc" = 78 ]; then
      echo "error: No Accounts: Xcode lost the Apple ID. Stop, don't retry; Igor signs in at Xcode › Settings › Accounts." >&2
      echo "       The App Store Connect key in ~/.config/bug-kit/asc-key.local signs without the account (BugKit story 029)." >&2
      exit 78
    fi
    [ "$rc" = 0 ] && grep -q "BUILD SUCCEEDED" build/ios/xcodebuild.log || { echo "error: the iOS build failed" >&2; exit 1; }
    # A failed install must not go on to open the copy already on the phone.
    xcrun devicectl device install app --device {{device}} "{{ios_app}}" \
      || { echo "error: built, but the install failed (is the phone connected and unlocked?)" >&2; exit 1; }
    # The ledger's column is the device's own kind, so an iPad's install is never booked as the phone's.
    column=$(scripts/ledger-column.sh "{{device}}") \
      && { ~/gits/mac-driver/bin/record-deploy audio-debugger "$column" "$(git rev-parse HEAD)" || true; }
    launch=$(xcrun devicectl device process launch --device {{device}} com.idvorkin.audiodebugger 2>&1) && { echo "$launch"; exit 0; }
    echo "$launch"
    grep -qE "10002|[Ll]ocked" <<<"$launch" && { echo "installed; the phone is locked: unlock it and open Audio Debugger"; exit 0; }
    echo "error: installed, but the launch failed" >&2
    exit 1

# ---- Retired names (2026-12-14, ad-32n): each prints its new name and runs it. They go on or after 2027-01-14. ----

# Renamed to `test-sim`.
[private]
ios-selftest seconds="6":
    @echo "just ios-selftest: renamed to just test-sim" >&2
    @just test-sim {{seconds}}

# Renamed to `device` (`just device` for the iPhone, `just device <udid>` for another device).
[private]
iphone device=iphone_udid:
    @echo "just iphone: renamed to just device" >&2
    @just device {{device}}
