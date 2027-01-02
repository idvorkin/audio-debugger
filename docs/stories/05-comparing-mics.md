# Comparing mics

Mac only. Design: [docs/specs/2026-11-26-compare-mics.md](../specs/2026-11-26-compare-mics.md).

## 017 — Capture every mic at once

**Summary**: M records the mics chosen in its picker (story 021; Bluetooth and iPhone mics start off) at the same
time for the picker's seconds (30 s to start), or until stopped, into one capture set: a folder with each mic's raw WAV, its measurements, and a manifest that lines the
streams up.
**Status**: Built in e845c84 (ad-ppq; host tests for the manifest, offsets, mic filter and score; a failed or
silent mic left out of the offsets in 70bdc6b, host test). Selftest: a 2 s set of the built-in mic alone, kept going
with K and stopped with Return at 3 s ("Record as long as I want", 2027-01-02). Several mics at once, and AirPods left alone: to verify by Igor (run).
**Why**: Every stream captured at once can be loaded together later, in a view that shows the difference.

**Use Case**: As Igor, I want to record the same moment through every mic on the Mac, so that I can compare them on
the same sound later.

**Acceptance Criteria**

- Scenario: Every mic, the same span
  - Given the built-in mic and a USB mic are connected
  - When I press M and talk for 10 s
  - Then a capture set holds a WAV from each, covering the same 10 s, and the manifest gives each one's offset
- Scenario: Stop early
  - Given a 10 s take is recording
  - When I press Return or click Stop and save at 6 s
  - Then the set is saved with 6 s from each mic (in turn: this mic's take ends and the next mic opens)
- Scenario: Return held down in the picker
  - Given the picker is up
  - When I hold Return until the take is recording
  - Then the take carries on until I press Return again
- Scenario: Keep going
  - Given a 10 s take is recording
  - When I press K or click Keep going
  - Then it records past 10 s until I stop it, 120 s at most
- Scenario: Cancel
  - Given a take at once is recording
  - When I press Esc
  - Then nothing is saved
- Scenario: A slow mic does not shorten the others
  - Given one mic takes 3 s to open
  - When I press M
  - Then the 10 s start once it has opened, so no row is shorter
- Scenario: AirPods are left alone
  - Given AirPods are connected and playing music
  - When I press M and Return, leaving the AirPods switch off
  - Then the AirPods mic is not opened and the music keeps its quality
- Scenario: A mic that fails is recorded, not fatal
  - Given a mic that will not open
  - When I press M
  - Then the set is still saved, and the manifest names that mic with the reason in words

## 018 — Capture every mic in turn

**Summary**: ⇧M (or T in the picker) records the chosen mics in turn, Bluetooth and iPhone mics included when switched
on, for the picker's seconds each (6 s to start), with the same phrase to say on screen, into the same kind of capture set.
**Status**: Built in e845c84 (ad-ppq). Selftest: a 2 s turn of the built-in mic. Bluetooth and iPhone turns, and
Esc mid-run: to verify by Igor (run).
**Why**: One after another is for mics that can't run together, and to
compare the same words.

**Use Case**: As Igor, I want every mic to hear me say the same phrase, one after another, so that I can compare mics
that can't record together.

**Acceptance Criteria**

- Scenario: The same phrase on each mic
  - Given three mics are connected
  - When I press ⇧M
  - Then each opens in turn, the phrase and a countdown show, and the set holds three 6 s takes
- Scenario: Esc stops the run
  - Given a run in turn is on its second mic
  - When I press Esc
  - Then that mic closes, and the takes so far are saved as the set

## 019 — Compare a capture set

**Summary**: A viewer loads a capture set, just taken or earlier (⌘O), and ranks the mics best to worst with a
0–100 score and the numbers behind it, aligned waveforms and spectra, and one key or click per mic to listen and A/B.
Rows play as recorded, except that a quiet one (speech under -24 dBFS, or with no clear speech a peak under -12) gets
voice boost by itself and says why; N and B work here too, for the open set only, and B's choice then holds for every row.
**Status**: Built in 9737f0c (ad-ppq). Host test: a four-stream fixture set loads, ranks, aligns and maps A/B places.
Selftest: the one-mic set just taken opens, 1 plays it raw, Esc Esc closes. Three mics, ⇥ by ear and ⌘O: to verify
by Igor (run). Clicks, N and B, and the boost by itself (2027-01-02): host tests for the boost's rule and the nearest
spectrum line; synthetic clicks on a real three-mic set in an off-screen window; selftest for the boost and B.
**Why**: Comparison views show which mic is best and which is worst.

**Use Case**: As Igor, I want the mics side by side with a ranking, so that I can pick the best and see why the worst
is worst.

**Acceptance Criteria**

- Scenario: Ranked with reasons
  - Given a capture set of three mics
  - When it opens
  - Then the rows run best to worst, each with its score, SNR, score floor, clipping, dropouts and bandwidth
- Scenario: Hear the difference
  - Given the viewer is open
  - When I press 2, then ⇥
  - Then row 2 plays in the replay panel, and ⇥ switches to the row played before at the same place
- Scenario: Click a mic
  - Given row 1 is playing
  - When I click row 2, its waveform or its spectrum line
  - Then row 2 plays from the same moment, and the replay panel names it in its colour
- Scenario: A quiet mic
  - Given the wireless mic recorded speech at -29 dBFS
  - When I play its row
  - Then voice boost is on, and the replay panel says it came on by itself and why
- Scenario: As recorded
  - Given voice boost came on by itself
  - When I press B
  - Then this row and every other one in the set play as recorded
- Scenario: An old set
  - Given a capture set from last week
  - When I press ⌘O and choose it
  - Then it opens the same way, from the files alone

## 021 — Pick which mics to capture

**Summary**: M (and ⇧M) opens a picker in the main window: a switch per mic, at once or in turn, and a seconds
slider (2–60 s). Private Mic, every USB mic and the built-in one always start on; the rest start off, Bluetooth and
iPhone mics saying what opening them would do. Any of the rest switched on are remembered, and the seconds for each mode: switching the mode switches to
that mode's own seconds. Keys: 1–9 switch a mic, T at once / in turn, ← / → seconds, Return starts, Esc cancels.
**Status**: Built in e0735e6 (host tests: safe mics on, risky off, remembered, digits, mode, seconds; 2027-01-02:
each mode keeping its own seconds). Selftest: the
picker opens with only the built-in mic on and both iPhones off; 1, T, → give the expected plan; Esc closes it with
no mic opened. `docs/picker.png`. Private Mic, USB and built-in always on, the rest remembered (2027-01-02): host
tests. Including AirPods and Return: to verify by Igor (run).
**Why**: M recorded some mics and not others without saying why; a list with a switch per mic lets me pick.

**Use Case**: As Igor, I want to choose which mics go into a capture set, so that I can include AirPods or an iPhone
when I mean to, and never by accident.

**Acceptance Criteria**

- Scenario: The usual mics always on
  - Given I took the last set with the built-in mic switched off
  - When I press M
  - Then Private Mic, every USB mic and the built-in mic are on
- Scenario: Safe mics on, risky ones off
  - Given the built-in mic, AirPods and an iPhone are listed
  - When I press M
  - Then the built-in mic's switch is on, the AirPods' and the iPhone's are off, each with what opening it would do
- Scenario: Include the AirPods
  - Given the picker is up
  - When I press the AirPods' number, then Return
  - Then the set is taken from the built-in mic and the AirPods together
- Scenario: Remembered
  - Given I took a set with the AirPods on
  - When I press M again
  - Then the AirPods' switch starts on
- Scenario: Seconds remembered per mode
  - Given I took an at-once set at 15 s
  - When I press M again
  - Then the slider starts at 15 s, and ⇧M's still starts at its own last choice (6 s at first)
- Scenario: Switching the mode in the picker
  - Given the picker is up at once, at 30 s, and I have never changed in turn's seconds
  - When I press T
  - Then the slider goes to 6 s, and T again puts it back to 30 s
- Scenario: Cancel
  - Given the picker is up
  - When I press Esc
  - Then the picker closes and no mic is opened

## 028 — Zoom into a stretch and hear it

**Summary**: Press and drag across the stacked waveforms or the replay's own: the stretch is shaded, then every waveform
zooms into it and it plays, stopping at its end. Space or A plays it again, and 1–9, ⇥ or a click switch mic inside it, to
compare one word on each mic. Drag again to go closer. Z, Esc or the Zoom out button shows the whole recording again. A
press that doesn't move is a click: in the lane being heard, or the replay, it moves the playhead. A drag over another
mic's lane plays that mic. On the phone a drag on the replay still scrubs.
**Status**: Built 2027-01-02 (host tests: selection, per-stream samples, the transport's bounds, switching mic at a stretch's end; synthetic drags on a real
three-mic set in an off-screen window; selftest: a zoom stops at its end, Esc zooms out). By ear: to verify by Igor (run).
**Why**: "I should be able to select an area by pressing and holding … and then that should zoom in" (Igor, 2027-01-02).

**Use Case**: As Igor, I want to pick out one moment and hear it on each mic, so that I can compare the same word closely.

**Acceptance Criteria**

- Scenario: Zoom and hear
  - Given a capture set is open
  - When I drag from 2.5 s to 4.5 s across mic 1's waveform
  - Then every waveform shows 2.5–4.5 s and mic 1 plays that stretch, then stops
- Scenario: The same stretch on another mic
  - Given the stretch on mic 1 has played to its end
  - When I press 2
  - Then mic 2 plays the same stretch from its start
- Scenario: Zoom out
  - Given I am zoomed in
  - When I press Z or Esc
  - Then the whole recording shows, and the replay stays open where it was

## 022 — Hear what Wispr Flow captured

**Summary**: W (or ⇧⌘O, File › Load Recent Wispr Flow) loads the last 9 Wispr Flow dictations that still have their
audio into the compare viewer, newest first: each row's local time, app, length, mic (as Wispr Flow names it; blank when it
didn't say), score and the numbers behind it, and
what Wispr Flow heard; waveforms each from its start and overlaid spectra. 1–9 or a click play one from its start, as recorded until N or B; ⇥ goes
back to the one before; Esc closes. Wispr Flow's database (`~/Library/Application Support/Wispr Flow/flow.sqlite`,
`History`) is opened read-only and closed at once, whether Wispr Flow is running or not. No audio or transcript
is written to disk. The logs name each dictation (its time and app) with its score and length, and say which one
played, and where it was paused or jumped in; a bug report names the one that is open, with its place and length.
Wispr Flow not installed, or no dictation with audio, says so in red.
**Status**: Built in a10f591. Host test: rows stay newest first (not ranked), scored at 16 kHz, with transcript; a bad
blob says why; the newest 9 with audio are read from a scratch database, and one is read with its `-wal` gone.
Selftest on the real database, on 2026-11-30's commit before it was cherry-picked here: 9 dictations (1.5–35 s, scores
60–85) loaded, 2 then 1 played muted from the start, Esc Esc closed; `just ios-build` passed. Selftest again on
2026-12-25 at fef6d84, before the review fixes: 9 real dictations loaded, 2 then 1 played muted. Names in the log
and the bug report: 4edfe16, host test, and selftest on the real database on 2026-12-31 (every row and the one playing
named, the report with name, place and length); `just ios-build` passed. Hearing the booms: to verify by Igor (run). The mic (2027-01-02): host tests
with made-up rows, with and without the column.
**Why**: "Load recent Wispr Flow": to hear what Wispr Flow actually captured, as its dictations have background noise
and booms (Igor, 2026-11-30).

**Use Case**: As Igor, I want my recent Wispr Flow dictations in the viewer, so that I can hear and see the noise and
booms Wispr Flow was given, and judge the mic and room it heard.

**Acceptance Criteria**

- Scenario: Load the recent dictations
  - Given Wispr Flow has dictations with audio
  - When I press W
  - Then the viewer shows the newest 9, newest first, each with its time, app, length, score and transcript
- Scenario: Which mic
  - Given I dictated with the USB mic
  - When I press W
  - Then that dictation's row names it, and so does the replay panel when it plays
- Scenario: Hear one
  - Given the dictations are open
  - When I press 2
  - Then the second dictation plays as recorded from its start in the replay panel
- Scenario: Not ranked
  - Given an older dictation scores better than a newer one
  - When the dictations open
  - Then they stay newest first
- Scenario: No Wispr Flow
  - Given Wispr Flow's database is not on this Mac, or none of its dictations has audio
  - When I press W
  - Then a red line says why, and the panels stay as they were
- Scenario: Wispr Flow undisturbed
  - Given Wispr Flow is running
  - When I press W
  - Then its database is only read, and Wispr Flow carries on dictating
- Scenario: Wispr Flow not running
  - Given Wispr Flow has quit, leaving no `-wal` file beside its database
  - When I press W
  - Then the dictations load just the same, and no file is created there
- Scenario: The log says which dictation
  - Given the dictations are open
  - When I press 2
  - Then the logs hold every row's time, app, score and length, and "row 2" with the second one's time and app, with no
    transcript
- Scenario: A bug report after a dictation ends
  - Given a dictation has played to its end and is still open
  - When I press ⌘I and save
  - Then the report has its time and app, its length and the place it stopped
