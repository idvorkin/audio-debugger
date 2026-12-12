# Seeing the mic

## 001 — Choose the mic

**Summary**: Every mic is a button; a number key switches; the choice is remembered and comes back when re-plugged.
**Status**: Done (06c69ad, cb62d8a fallback on a mic that will not open; selftest: mic list and `--mic MacBook`;
switching by key: run, Igor). The choice, the fallback, the re-plug and `--mic` are host tests since the
humble/mic-controller branch (`MicControllerTests`); the selftest still opens a real mic.
**Why**: "Mic selection is hard to change" (the Python app's dropdown).

**Use Case**: As Igor, I want to switch mics with one key, so that I can compare them while I talk.

**Acceptance Criteria**

- Scenario: Switch by key
  - Given the app shows mics numbered 1 to 5
  - When I press 3
  - Then the third mic opens and is highlighted, and the readings reset
- Scenario: The USB mic comes back
  - Given I chose the USB mic and it was unplugged, so the app fell back to the built-in mic
  - When the USB mic is plugged back in
  - Then the app reopens the USB mic by itself
- Scenario: Never AirPods by accident
  - Given no mic was chosen and no USB mic is present
  - When the app starts
  - Then it opens the built-in mic, not a Bluetooth headset

**Notes**: Opening an AirPods mic switches them to call-quality mode, which ruins music playing through them.
Bluetooth mics carry a tooltip saying so. Core Audio's private `CADefaultDeviceAggregate` devices are hidden.

## 002 — Live readings

**Summary**: Waveform, log-frequency spectrum with peak hold, 0–8 kHz spectrogram, RMS/peak meter, dominant
frequency, pitch as a note, clip count, a gain hint, and a noise readout: floor, speech level and their separation
with a good / ok / poor band, H for what they mean.
**Status**: Done (06c69ad; host tests for levels, noise floor, spectrum calibration, pitch, spectrogram; selftest log).
Noise readout and H: in progress (9680129; host tests run on Linux, the Mac app cross-compiled, iOS type-checked;
on the Mac, 2026-11-24: just test, lint, and the selftest on the OBSBOT mic logged the readout, floor -70, speech
-67, "no speech heard" in a quiet room; the band moving as someone talks and stops, and H opening, owed to a run).
No reading prints "—" in the logs (ad-e8i): 8e7225e, host test `noReadingPrintsADashNotANumber`; selftest
2026-11-28: the level log before the first buffer read `floor — speech — separation —`. The follow-up in
21b46eb has host coverage for decimal formatting. Its startup and disconnect logging still awaits live verification.

**Use Case**: As Igor, I want to see my mic's level, noise and tone at a glance, so that I can set the gain and
spot hum or hiss.

**Acceptance Criteria**

- Scenario: A quiet mic still shows a waveform
  - Given the mic peaks at -30 dBFS
  - When I look at the waveform
  - Then it is scaled to its own peak and fills the panel, with the scale printed
- Scenario: Gain hint
  - Given my voice peaks under -30 dBFS
  - When I look at the status line
  - Then it says "too quiet — turn gain up"; over -3 dBFS held, "hot — back off gain"
- Scenario: Pitch of a quiet voice
  - Given I hum at 110 Hz at -50 dBFS
  - When I look at the status line
  - Then pitch reads A2

- Scenario: How much background noise is there
  - Given I talked for the last 20 s over a room whose gaps read -62 dBFS and my voice's loud frames -17 dBFS
  - When I look at the noise readout
  - Then it says noise floor -62 dB, speech -17 dB, speech − floor 45 dB GOOD
- Scenario: Nobody is talking
  - Given the last 20 s were a steady room and no speech
  - When I look at the noise readout
  - Then the separation says "no speech heard", not POOR
- Scenario: A newly opened mic sends only digital zeros (ad-e8i)
  - Given a newly opened mic has sent only digital zeros
  - When the level log and the selftest's noise readout print
  - Then both print "—" for floor, speech and separation
- Scenario: No current mic samples, in the logs (ad-e8i)
  - Given the first mic buffer has yet to arrive or capture has closed after a disconnect
  - When the level logs print
  - Then the live text log prints "—" for RMS, peak, floor, speech and separation
  - And the session log's `level` event records `null` for those fields
  - And the selftest's noise readout prints "—" for floor, speech and separation
- Scenario: Measured levels in the logs (ad-e8i)
  - Given the mic has supplied enough audio to compute the noise summary
  - When the level logs print
  - Then the live text log prints RMS, peak, floor, speech and separation to one decimal place
  - And the selftest prints floor and speech to one decimal place and names the separation band
- Scenario: What do these mean
  - Given the noise readout is on screen
  - When I press H
  - Then the noise explainer (docs/noise.html, bundled in the Mac app) opens in the browser

**Notes**: Spectrum is amplitude dBFS (a full-scale sine reads 0 dB). Pitch: FFT autocorrelation, the strongest local
maximum over 60–1000 Hz, gate -60 dBFS. Noise readout (`AudioCore/NoiseMetrics.swift`): the last 20 s of RMS
readings (the replay's span, 600 at 30 Hz), digital silence ignored; floor = 10th percentile, speech = 95th,
separation = speech − floor, banded GOOD ≥ 30 dB, OK ≥ 15, POOR ≥ 6, under 6 "no speech heard" (a rule of thumb,
explained in docs/noise.html). The floor's window was 5 s until the readout (a running minimum before that latched
onto start-up buffers at -110 dB). What has been verified for the noise readout is in the Status line.
The spectrogram's axis is 0–8 kHz whatever the rate; what a slower input cannot carry stays black (story 015).

## 015 — See the input's rate and why the top is empty

**Summary**: Under the mic bar, one line names the input the audio really comes from, the rate it opened at, and
whether it is a Bluetooth headset in call mode, with the highest frequency that rate can carry (half the rate, the
Nyquist limit). The spectrum marks that limit at its right edge, and the spectrogram, always 0–8 kHz, stays black
above it, with a line at the limit.
**Status**: Done (013efc2; host tests for the line's text, kHz and the padded spectrogram column at 8, 16 and
48 kHz; selftest: "Input MacBook Pro Microphone · 48 kHz · up to 24 kHz" logged and on screen with "Nyquist 24k";
`just ios-build`). Call mode, 8 and 16 kHz routes and the route-change refresh: phone, not yet verified.
**Issues**: idvorkin/audio-debugger#10
**Why**: The rate was only in the log. A headset in call mode opens at 16 kHz (nothing above 8 kHz) or 8 kHz
(nothing above 4 kHz), and on screen that looked like a dull mic rather than a capped one.

**Use Case**: As Igor, I want to see the rate my mic opened at and whether my headset is in call mode, so that a
spectrum that stops at 4 or 8 kHz reads as the route's limit, not the mic's sound.

**Acceptance Criteria**

- Scenario: A full-rate mic
  - Given the built-in or a USB mic opened at 48 kHz
  - When I look under the mic bar
  - Then it reads "Input <its name> · 48 kHz · up to 24 kHz", and the spectrum's right edge is marked "Nyquist 24k"
- Scenario: A headset in call mode
  - Given AirPods' mic opened in call mode at 16 kHz
  - When I look under the mic bar
  - Then it reads "Input AirPods · 16 kHz call mode (HFP) · up to 8 kHz" in amber, and the spectrum ends at 8 kHz
- Scenario: A narrowband route leaves the top of the spectrogram black
  - Given a route opened at 8 kHz
  - When I look at the spectrogram
  - Then it is black above 4 kHz, with a line marked "Nyquist 4k", and its 2k, 4k and 6k marks stay where they are
- Scenario: The route changes under the open mic (iPhone and iPad)
  - Given a mic is open
  - When the audio route changes (a headset connects, a car takes the call link)
  - Then the line names the route's input as it now stands, and a new rate shows once the mic reopens at it
- Scenario: No mic open
  - Given the mic failed to open, or none is open
  - When I look under the mic bar
  - Then the line reads "Input —", never the last mic's rate

**Notes**: The rate shown is the one the readings are computed at, so the line, the spectrum's edge and the
spectrogram's black band always agree. On the Mac, call mode is a Bluetooth mic being open (opening it is what
switches the headset); on the phone it is the route's input being a hands-free (HFP) Bluetooth port. Before this
story the spectrogram stretched a narrowband route's 0–4 kHz over its whole height, so the top was never black and
its marks were wrong. Each change is logged as `input_format` with the line's text.

## 016 — Every key, one key away

**Summary**: ? opens a key sheet listing every key and what it does, the same table as "Keys at a glance". On an
iPad or iPhone with a keyboard the keys are the app's keyboard commands, so holding ⌘ lists them, and ⌘. closes
the replay (the iPad's Folio keyboard has no Esc).
**Status**: Built in bcaa22a (ad-49f). Verified on `just selftest` (Mac: R, the sheet blocks Y, Esc closes it, Y
replays) and `just ios-build`; the iPad keyboard check is still to do. BugKit's shared
sheet (keyhelp-shared, BugKit 0.4.1): `just selftest` on the Mac again; drawn on the Mac and on the iPhone 17
simulator, top and end of the list, the last key above Done. Swiping by hand and an iPad keyboard are not tried.
**Why**: "Should probably show me keyboard shortcuts" (Igor, 2026-11-26).

**Use Case**: As Igor, I want to see every key without opening the repo, so that I can use the app from the
keyboard on the Mac and the iPad.

**Acceptance Criteria**

- Scenario: The key sheet
  - Given the app is open
  - When I press ?
  - Then a sheet lists every key in the "Keys at a glance" table with its action, and Esc or Done closes it
- Scenario: A window too short for the list
  - Given the key sheet is open and its list is taller than the sheet
  - When I scroll
  - Then the rest of the list comes into view, down to the last key, and Done stays on screen
- Scenario: Keys do nothing behind the sheet
  - Given the key sheet is open
  - When I press R or 3
  - Then no replay starts and no mic switches
- Scenario: Holding ⌘ on the iPad
  - Given an iPad with a hardware keyboard
  - When I hold ⌘
  - Then the system's keyboard-shortcut list shows the replay, transport, processing, save and help keys
- Scenario: No Esc on the Folio
  - Given a replay is open on an iPad whose keyboard has no Esc
  - When I press ⌘.
  - Then the replay closes; with the key sheet open, ⌘. closes the sheet first
- Scenario: Typing is still typing
  - Given the bug report's note is being typed on an iPad keyboard
  - When I type "r" or "n"
  - Then the letters go into the note, and no replay starts and nothing toggles

**Notes**: The table and the sheet are BugKit's shared ones (bug-kit story 053); the rows are this app's. One table
in the code drives the sheet and the iPad's commands, and a host test checks it against
"Keys at a glance", so the three never drift. Each key fires once: the iPad's bare keys are handled either as a
command or by the focused screen, never both. On iPadOS 15 and later, text fields see a key before the app's
commands do, which is why typing a note never reaches the transport.

## 024 — Tell a dead mic from a quiet room

**Summary**: When the open mic sends exactly zero, sample after sample, for a second or more while its buffers keep
coming, a red line says so: the mic's name, that it is sending digital silence and for how long, its rate and its
device id, selectable to copy. A mic that stops sending buffers at all says that instead. Both go into the session
log and a bug report, and the line clears when sound comes back.
**Status**: Built in 9362df0 (ad-a81). Host tests: the zero run, a quiet room (-140 dBFS) never counted, the 1 s
threshold, stalled over zeros, the line's text, one event per change with how long it lasted. Selftest on the
MacBook mic: no line in a room (`silence none`); at input volume 0 the built-in mic sends exact zeros and the line
and `mic_zeros` came at 1 s, grew to 5 s. `just ios-build` passes for 9362df0. The review follow-up 4ab7afc (a
buffer gap resets the run, changes logged without screen polling, iOS names the active input) adds host cases for
short-lived incidents and runs interrupted by a buffer gap; on merged main 238ba1a the volume-0 selftest again
showed the line at 1 s and `just ios-build` passes. With the Mac's screen locked the built-in mic itself sends exact
zeros at any volume, and the line said so. Buffers coming back still silent (ad-2vu, b6a7189): host test. A buffer
that waits for the lock is no stall (ad-qmj, 0a96259): host test for an on-time arrival waiting for intake; `just
app` and `just ios-build` pass for 0a96259. The late arrival after a real stall (0850bda) and a buffer from before a
fresh watch's baseline (b185422): host tests; on b185422 lint, host, `just app`, `just ios-build` and a muted
selftest with no `mic_stalled` pass. A buffer stamped after a check's own clock and an arrival never taken in
(ad-6p7, ad-5ty, ad-abi, 22ea599): host tests; `just app`, `just ios-build` and a muted selftest with no
`mic_stalled` pass. The line is not formatted or changed while the phone app is in the background (ad-8fq, this
commit): host test; `just app`, `just ios-build` and a muted selftest (`silence none`) pass; the background itself
is the phone's to show. Live recovery, route attribution, the report's context and the Jieli receiver itself remain to
verify (run, Igor).
**Why**: The Jieli USB receiver sent nothing but exact zeros on 2026-10-18 and 2026-11-24 (24 s and 17 s, -200 dB in
every level line) and the app showed only a flat meter, the same as a silent room. The phone's calls with Larry hit
the same signature on 2026-12-08 (context-grabber#1698).

**Use Case**: As Igor, I want the app to tell me when a mic is delivering digital silence, so that I check the
transmitter or the cable instead of my voice or the room.

**Acceptance Criteria**

- Scenario: A receiver with no transmitter
  - Given the USB receiver is open and its buffers arrive, every sample exactly zero
  - When a second has passed
  - Then a red line reads "USBAudio1.0 is sending digital silence: exact zeros for 1 s at 48 kHz", grows with the
    run, names the device id, and can be selected and copied
- Scenario: A quiet room is not silence
  - Given the built-in mic in a silent room, its samples tiny but not zero
  - When any time passes
  - Then no silence line shows
- Scenario: A mic starting up
  - Given a mic that sends zeros for less than a second after it opens, then sound
  - When it opens
  - Then no silence line shows
- Scenario: Sound comes back
  - Given the silence line is showing
  - When the mic sends one sample that is not zero
  - Then the line clears and the session log records how long the silence lasted
- Scenario: No buffers at all
  - Given an open mic whose buffers stop arriving
  - When a second has passed
  - Then the red line says the mic has sent no audio for that long, not that it sent silence
  - And a zero run starts fresh when buffers resume
- Scenario: A buffer that waits its turn is not a stall
  - Given an open mic whose buffers arrive less than a second apart
  - When the app is busy (saving the replay, a bug report) as one arrives, so it is taken in a few ms late
  - Then no line says the mic has sent no audio and the session log records no `mic_stalled`: a buffer counts from
    when it arrived, not from when it was taken in, and a zero run in progress carries on
- Scenario: The first buffer after a stall waits its turn
  - Given a mic has gone at least a second without sending buffers
  - When the next buffer arrives and is waiting to be taken in
  - Then the app reports the stall once, counting the gap up to that arrival
  - And the samples in the buffer determine the next signal when the app takes it in
- Scenario: Buffers come back still silent
  - Given the line says the mic has sent no audio, or that it is sending digital silence
  - When buffers arrive again and every sample is exactly zero
  - Then the line says it is sending digital silence, counting from when the buffers resumed, and the session log
    records no `mic_audio_back` until a sample that is not zero arrives
- Scenario: Silence comes and goes between screen updates
  - Given an open mic whose buffers are arriving and the screen skips updates
  - When it sends a second of exact zeros and then sound returns
  - Then the session log records `mic_zeros` followed by `mic_audio_back`
- Scenario: iOS routes the mic to a different input
  - Given iOS uses an input other than the mic I picked
  - When the open input sends digital silence
  - Then the red line, the session log and the report's silence field name that input and its device id
- Scenario: A buffer is queued when the silence watch starts
  - Given the app starts watching a mic after opening it or switching inputs
  - When it takes in a buffer that arrived before the watch started
  - Then the buffer contributes no samples to the watch's zero run
  - And the first gap is measured from when the watch started
- Scenario: A buffer from the new input arrives as iOS switches inputs
  - Given the old input's last buffer came just under a second ago
  - When iOS switches inputs and a buffer from the new input arrives as the old input's watch is closed
  - Then the old input is not reported as having sent no audio: a buffer that arrived after the switch belongs to
    the new input, and counts toward its watch only
- Scenario: A buffer that arrived but was never taken in
  - Given a buffer arrived after the watch started, and the app dropped it without taking it in (an empty buffer)
  - When no further buffers come for a second
  - Then the line says the mic has sent no audio, counting from that buffer's arrival
- Scenario: The phone in the background
  - Given the iPhone app is in the background, capturing, while the mic sends digital silence or no buffers
  - When it stays there
  - Then the session log still records `mic_zeros` or `mic_stalled` when the trouble begins and `mic_audio_back`
    when it ends, but the line is neither written nor updated while nothing is on screen
  - And when the app comes back to the screen, the line shows the trouble as it stands then
- Scenario: The line goes with the report
  - Given the silence line is showing
  - When I save a bug report (⌘I)
  - Then the report's context carries the same line

**Notes**: "Exact zeros" means every sample is 0.0, not merely quiet: a real mic's noise never lands on zero for a
second. A switch to another mic starts the count again. The phone shows the same line under the status line.
