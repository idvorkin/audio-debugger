# When something is wrong

## 006 — Report a bug with the audio that showed it

**Summary**: ⌘I, a sentence, Return: the report keeps the last 20 s the mic heard, the session log, the mic's
readings and the replay's state, and the bug-kit listener files it as a bead.
**Status**: Planned (BugKit wired in; ⌘I to a filed bead not yet verified: run, Igor). A report that did not save:
fac804d (`ReportSaveTests` on the host, over BugKit's real writer, red before the fix; the Mac and iOS apps compile;
the red line and the note coming back: to verify by run). The missing evidence in words, the state in the line, and
Esc clearing it: 8ebbcc1 (the words by `ReportSaveTests`; the rest to verify by run)
**Why**: "include bug kit" — the USB mic went silent twice with nothing to show for it afterwards.

**Use Case**: As Igor, I want to say "that sounded wrong" the moment it happens, so that whoever fixes it can hear
exactly what I heard.

**Acceptance Criteria**

- Scenario: Report with evidence
  - Given the mic has been open for a minute
  - When I press ⌘I, type "replay is only hiss" and press Return
  - Then `bugs/<time>/` holds `report.json` (note, mic, levels, replay state), the session log and
    `mic-last-20s.wav`, and a line is added to `bugs.jsonl`
- Scenario: The report did not save
  - Given the disk is full, or the app's folder cannot be written
  - When I press ⌘I, type a note and press Return
  - Then a red line I can copy says the report was not saved, why, and the screen, the mic and the audio's length and
    rate, nothing says "Saved report", and ⌘I shows my note again
  - And Esc in the sheet discards the note and clears that line; a line about a sample, an incomplete report or any
    other failure stays
- Scenario: Part of the evidence did not save
  - Given the note was saved and the sound was not
  - When the report is done
  - Then a red line I can copy names the report (by its id when it has no folder), what is missing from it ("the
    sound", "the session log", "report.json" or "the whole evidence folder") and why, with the same state
- Scenario: Typing is not the transport
  - Given the report sheet is open
  - When I type "r", "space" or "1"
  - Then they go into the note, and no replay or mic switch happens
- Scenario: Filed once
  - Given the bug-kit listener is running
  - When it next polls
  - Then the report becomes one bead in this repo, and later polls never file it again

**Notes**: BugKit's writer, store and format (`exact:` tag); the listener's `mac_dir` is
`~/Library/Application Support/AudioDebugger`. Scripted runs keep their own `selftest/` root.

## 007 — Crashes and logs

**Summary**: A crash leaves a file the next launch announces; session logs are kept (newest 20) for review.
**Status**: Planned (wired in; not yet exercised with a crash)

**Use Case**: As Igor, I want a crash to leave evidence without my doing anything, so that it gets fixed.

**Acceptance Criteria**

- Scenario: A crash is announced once
  - Given the app crashed
  - When it next launches
  - Then the session log has one `crash_report` event and `crashes/` holds the file

## 008 — What's new and About

**Summary**: ⇧⌘N lists the last month's changes by story; Settings shows the version, build and commit.
**Status**: Planned (wired in with the first commits)

**Use Case**: As Igor, I want to see what changed in the build I am running, so that I know what to try.

**Acceptance Criteria**

- Scenario: What's new
  - Given the build bundles whats-new.json
  - When I press ⇧⌘N
  - Then the changes are listed by day, each linked to its story

## 026 — An agent's self-test leaves my running app alone

**Summary**: `just selftest` opens its own instance of the app, reads only that instance's log and stops only that
instance; the Audio Debugger Igor has open keeps running.
**Status**: Done (3ee4a05, ad-eqd; selftest: `just selftest 6 MacBook` with a second instance open, which kept
its PID and none of its lines reached the printed log; the stuck path, its deadline shortened, stopped only the
self-test's PID and exited 1)
**Why**: Fable review, 2026-12-14: the self-test quit every running Audio Debugger by name before it started, so an
agent checking a change closed the app Igor was listening with.

**Use Case**: As Igor, I want agents to run the self-test while I use the app, so that their checks never take my
mic view or replay away.

**Acceptance Criteria**

- Scenario: My app keeps running
  - Given I have Audio Debugger open
  - When an agent runs `just selftest`
  - Then a second, hidden instance runs the script and exits, and my app is still running with the same process
- Scenario: Only the self-test's log
  - Given my app is open and logging
  - When the self-test prints its log
  - Then every line comes from the self-test's instance, none from mine
- Scenario: A stuck self-test is stopped, and only it
  - Given the self-test's instance has not exited a minute after its seconds are up
  - When the recipe gives up on it
  - Then it stops that one process, says so and fails, and my app is untouched
