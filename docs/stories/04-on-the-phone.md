# On the phone

## 009 — The same scope on an iPhone and iPad

**Summary**: A universal iOS app with the Mac's readings, replay, noise reduction and voice boost: the panels
stacked for a phone held upright, the Mac's layout on an iPad, every action a tap.
**Status**: Done on the simulator (d4f3b8c; 9faf87a and 1b69ef5 recover from interruptions; ios-selftest: live,
replay, pause, seek, toggles, restart, a report with its WAV). On the phone: pending Igor's go for a deploy.
Replay opened during a call: e084072 (ad-j1k; host tests reproduce it, red before the fix; `just selftest 6
MacBook` replay, pause, seek, restart and output switch unchanged; `just ios-build`. The call itself is phone-only).
**Why**: The Mac is not always there when a mic needs checking.

**Use Case**: As Igor, I want the audio debugger on my phone, so that I can check a mic (the phone's own, a headset,
a USB receiver) when the Mac is not with me.

**Acceptance Criteria**

- Scenario: Live on the phone
  - Given the app is open on an iPhone with the microphone allowed
  - When I speak
  - Then the waveform, spectrum, spectrogram, meter and readouts move as on the Mac
- Scenario: Replay by tap
  - Given the app has been open for a minute
  - When I tap "▶ 20s"
  - Then the last 20 s play from the speaker (or the headphones), with the replay panel's transport and toggles
- Scenario: Keys on an iPad
  - Given an iPad with a hardware keyboard
  - When I press the Mac's keys (Space, R, N, ←)
  - Then they do what they do on the Mac
- Scenario: Replay opened during a call
  - Given I tapped "▶ 20s" while a call held the audio, after the mic's rate changed, and the call has ended
  - When I tap Play
  - Then the clip plays, at its own speed: neither silent nor at the earlier replay's speed

**Issues**: ad-j1k (replay opened during a call).

**Notes**: Shake, ⌘I or the ⋯ menu reports a bug (BugKit's dialog, with the last 20 s as a WAV); dictation is off,
since it would take over the audio session. The session is `.playAndRecord` in `.measurement` mode: no automatic
gain or voice processing.

## 010 — The phone picks the mic as the Mac does

**Summary**: The audio session's inputs are the mic list: a USB mic, else a wired headset's, else the built-in one;
Bluetooth last, since opening AirPods' mic drops them to call quality.
**Status**: In progress. The Bluetooth scenario's fix is on the mic-open-off-main branch (ad-pdv; just test, Mac
selftest, iOS simulator selftest); its phone rung is pending a check in a car. Leaving the car's mic (ad-944):
logging only so far (0deb926, 647ea6b; just test, iOS simulator selftest logs `audio_route`), the fix waits for a
log from a car. The other two scenarios: Planned.

**Use Case**: As Igor, I want the phone to open the right mic by itself, so that my AirPods keep playing music in
full quality while the phone's mic is measured.

**Acceptance Criteria**

- Scenario: AirPods connected
  - Given AirPods are connected and playing
  - When the app opens
  - Then it opens the built-in mic, and the AirPods keep playing in full quality
- Scenario: A headset plugged in
  - Given the app is open on the built-in mic
  - When I plug in a USB mic or a wired headset
  - Then the list shows it, and the app switches to it
- Scenario: A Bluetooth mic takes its time
  - Given the app is open in a car with its hands-free mic listed
  - When I tap the car's mic
  - Then the app stays responsive while the route comes up, and a second tap meanwhile does not reopen it
- Scenario: Leaving the car's mic (ad-944)
  - Given the app is open in the car on the car's hands-free mic
  - When I tap iPhone Microphone
  - Then the phone's mic is measured and the car leaves call mode, as it was before the app opened the car's mic

**Notes**: ad-944 (in a car, the phone looked still connected to the car after iPhone Microphone was chosen): the log and the screenshot show iPhone Microphone open and selected, but at 16 kHz, the car's
call-mode rate, so the output most likely stayed on the car's hands-free link. Not yet proven: `audio_route` (on
each open, failed ones too) and `route_change` (every change, with its reason and the previous route) now log the
inputs, outputs, session rate, preferred input, category, mode, options and whether other audio plays; the
fix waits for that log from a car. Opening a mic runs off the main thread (ad-pdv): the car's mic took
1.8 s to open, which MetricKit reported as a hang on 12d285f. The fix's commit (mic-open-off-main branch) logs each open's `ms`: the Mac's built-in
mic takes 1.3 s too (selftest). Without the mic permission a device change only refreshes the list and opens nothing,
so "Microphone access denied" stays up (host tests, `MicControllerTests`; not yet run with a real denied permission).
Since the humble/mic-controller branch the open, fallback and retry chain is `AudioCore/MicController`, and PR #3's
harness scenarios are host tests: a second tap during an open, the newest pick winning, the opening mic counting as
current, the AirPods-last choice. That the app stays responsive while a real route comes up is still the phone's.

## 011 — The replay keeps listening in the background

**Summary**: Capture carries on while another app is on screen, so the last 20 s are there on return; the drawing
stops meanwhile.
**Status**: Planned
**Why**: Igor chose background capture over foreground only.

**Use Case**: As Igor, I want to switch apps and come back to replay what the mic just heard, so that I can check a
call or a recording I made in another app.

**Acceptance Criteria**

- Scenario: Back from another app
  - Given the app captured, then went to the background for 30 s while I spoke
  - When I return and tap "▶ 20s"
  - Then I hear what I said while it was in the background
- Scenario: A call interrupts
  - Given the app is capturing
  - When a phone call takes the mic and then ends
  - Then capture resumes by itself

## 012 — An icon on the Home Screen and in the Dock

**Summary**: Both apps have the same icon: a word's green waveform over a voice's blue spectrum, on the app's dark
panel, drawn by `scripts/make-icon.swift` (`just icon`).
**Status**: Done (12d285f; `just app` bundles the icns; installed on the iPhone, the Home Screen look is Igor's
check)
**Why**: The apps had no icon of their own.

**Use Case**: As Igor, I want to find Audio Debugger by its look, so that I open it without searching.

**Acceptance Criteria**

- Scenario: Home Screen
  - Given the app is installed on the iPhone
  - When I look at the Home Screen
  - Then Audio Debugger shows the waveform-and-spectrum icon, not a blank one
- Scenario: Dock
  - Given the Mac app is open
  - When I look at the Dock
  - Then it shows the same icon

## 023 — Every build says which build it is

**Summary**: iOS builds use the commit count by default, so About shows versions like "1.0 (85)" and Igor can
tell builds apart.
**Status**: Verified on `a1fe8f9` with full app simulator builds: `92` by default (the commit count), `777` with an
explicit override, `92` again after; a shallow clone failed the build, and with `STAMP_BUILD_NUMBER_OPTIONAL=1` built
with `1` and a warning; a missing Info.plist failed the build with and without an override. Phone builds and archives
still await verification. The effect on over-the-air replacement from /builds is unknown.
**Why**: The iPhone and /builds both showed Audio Debugger 1.0 (1), so no build could be told from
another, and an over-the-air Install from /builds left the phone's build in place.

**Use Case**: As Igor, I want every build to say which build it is, so that I can tell whether my phone runs the
newest.

**Acceptance Criteria**

- Scenario: Default build number
  - Given `just device`, Xcode or a simulator build
  - When it builds from a full checkout without a build number override
  - Then its build number (CFBundleVersion) is the commit count
- Scenario: Explicit build number
  - Given a build number passed to `xcodebuild`
  - When it produces a valid built Info.plist
  - Then its build number is the supplied value (1 counts as no override)
- Scenario: Stamping is impossible
  - Given the commits cannot be counted and no build number override is set
  - And `STAMP_BUILD_NUMBER_OPTIONAL` is unset or has a value other than `1`
  - When it builds
  - Then the build fails with an error
- Scenario: Optional stamping
  - Given the commits cannot be counted and no build number override is set
  - And `STAMP_BUILD_NUMBER_OPTIONAL=1` is set
  - When it builds
  - Then the build keeps `CFBundleVersion` at `1` and emits a warning
- Scenario: Missing built Info.plist
  - Given the built Info.plist is missing
  - When it builds
  - Then the build fails with an error, even with a build number override or the stamping opt-out

## 025 — The phone offers a newer build by itself

**Summary**: The app checks the Cockpit for a newer Audio Debugger build from main and offers it in a small banner.
About lists newer main builds in descending build-number order. Every merge to main is published to /builds.
**Status**: `just ota` verified up to the copy (archive and development export with the App Store Connect key, build
134 on the one bundle; copied to a trial folder only). The banner and the Updates row: BugKit 0.4.13, the iOS build
compiles (generic iOS Simulator, BUILD SUCCEEDED); both are device checks, pending. BugKit 0.4.15
adoption (`282ce37`, bug-kit bug-e2b) awaits simulator and device verification. Fresh checks and About filter to main.
BugKit 0.4.19 (`0547ace`, bug-kit bug-0fb) rechecks a saved offer's channel, so a saved branch offer is never shown;
`just test`, `just app` and the iOS build (BUILD SUCCEEDED) pass, device check pending.
BugKit 0.4.20 (`3a62047`) logs the Install tap's outcome and falls back to Safari's /builds page; `just app` and the
iOS simulator build pass, device check pending.
The Cockpit's address comes from `BUGKIT_COCKPIT_URL`, else `~/.config/bug-kit/cockpit-url.local` (setting added in
`99e0a63`), host-tested by `scripts/test-cockpit-url.sh`; an iOS build showing the address in its Info.plist is pending.
**Why**: Every app should check the Cockpit for a newer build and offer to install it over the web (bug-kit stories 035,
036, 048).

**Use Case**: As Igor, I want the phone to tell me a newer build is on the Cockpit and install it in one tap, so that I
debug with the newest build without going to the /builds page.

**Acceptance Criteria**

- Scenario: The highest newer main build is offered
  - Given Audio Debugger is running main build 150
  - And the Cockpit lists main builds 150, 152 and 154, and branch build 160
  - And build 152 was published more recently than build 154
  - When the app launches or comes back to the foreground (at most every 30 minutes)
  - Then a banner says "Build 154 is ready" with What's new, Install (iOS asks, then installs over the web) and a
    close button
  - And closing it hides that build only
- Scenario: A saved branch offer is ineligible
  - Given the app is running main build 150 and has a saved offer for `audio-debugger-<sha8>-branch` build 160
  - When the app starts and the check is throttled or fails
  - Then no banner or Install button appears for build 160
- Scenario: Updates in About
  - Given Audio Debugger is running main build 150
  - And the Cockpit lists main builds 150, 152 and 154, and branch build 160
  - And build 152 was published more recently than build 154
  - When I open Updates from About
  - Then Updates lists builds 154 and 152 in that order, with Install the newest targeting build 154
- Scenario: Every merge is published
  - Given a merge to main
  - When `just ota` runs on it
  - Then /builds lists `audio-debugger-<sha8>.ipa`, development-signed, its build number the commit count and its
    What's new bundled
- Scenario: A branch build is published
  - Given a commit outside main
  - When `just ota` runs on it
  - Then /builds lists `audio-debugger-<sha8>-branch.ipa`
- Scenario: The Cockpit's address is missing
  - Given no Cockpit address in `BUGKIT_COCKPIT_URL` or `~/.config/bug-kit/cockpit-url.local`
  - When `just device` or `just ota` runs
  - Then it stops before building and names both places to set one

## 027 — The phone build signs with the App Store Connect key

**Summary**: `just device` signs with the Mac's App Store Connect key (BugKit 0.4.14's signing guard), so a phone
build never depends on the Apple ID signed into Xcode, and the key's values never show in its output.
**Status**: BugKit 0.4.14 pinned (Mac and iOS) in 8937267; `just test` (host). The keyed phone build itself is a device
check, pending: the devices and the signing lock were held by another build.
**Why**: Every signed build must use the App Store Connect API key, so device builds never depend
on the Apple ID signed into Xcode, which keeps getting wiped on this Mac (bug-kit story 029).
**Issues**: ad-gla.

**Use Case**: As Igor, I want the phone build to sign with the App Store Connect key, so that a wiped Xcode account
never stops an agent from putting a build on my phone.

**Acceptance Criteria**

- Scenario: Signed with the key
  - Given the Mac has the App Store Connect key and Xcode has no Apple ID signed in
  - When `just device` runs
  - Then the build signs, installs and opens on the phone without asking for the account
- Scenario: The key stays private
  - Given a phone build that signed with the key
  - When I read its output or `build/ios/xcodebuild.log`
  - Then the key's path and ids are not in it
- Scenario: The account is lost anyway
  - Given a build that asked for the Apple ID and found none
  - When `just device` stops with 78
  - Then its message says to sign in at Xcode › Settings › Accounts, and that the App Store Connect key signs without
    the account
