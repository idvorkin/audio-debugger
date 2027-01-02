# Agent instructions: Audio Debugger

macOS app (SwiftUI + AVFoundation + Accelerate) for hearing and seeing what a microphone picks up: live waveform,
spectrum, spectrogram, level meter, noise floor, pitch, and an always-on 20-second replay with pause, scrub, noise
reduction and voice boost. The native port of `py/audio_scope.py` in idvorkin/settings, which went unresponsive
(Qt drawing, FFTs and noise reduction all on one thread under the GIL). Built on the pattern of Igor's other Mac apps.
`Sources/AudioCore/` is the platform-free module (levels, FFT spectrum, pitch, replay ring, transport, denoise, voice
boost, spectrogram pixels, the mic choice and `MicController`'s open, fallback and retry chain);
`Sources/AudioDebugger/` is the app. A plain SwiftPM package.

## Build

The recipe names are the shared vocabulary every app uses
([chop-conventions ios-codev recipes.md](https://github.com/idvorkin/chop-conventions/blob/main/skills/ios-codev/recipes.md)).
`just iphone` and `just ios-selftest` were renamed to `device` and `test-sim` (2026-12-14); the old names print the
new one and run it until 2027-01-14.

| Command | What it does |
|---|---|
| `just test` | host tests for AudioCore, about two seconds |
| `just fmt` / `just lint` | swift-format to the house style (`.swift-format`); lint adds SwiftLint (force unwraps, casts, tries). Run `just fmt` before committing |
| `just test-full` | `lint`, then `test`: the whole host rung |
| `just selftest [seconds] [mic]` | builds, opens the app hidden and **muted**, captures for `seconds`, scripts replay → pause → seek → toggles → restart, prints the log. `just selftest 6 MacBook` picks the built-in mic |
| `just run` | release build wrapped into `build/Audio Debugger.app`, signed with the Apple Development identity, opened |
| `just live-install` | symlinks `/Applications/Audio Debugger.app` to the build |
| `just screenshots [mic]` | the README's `docs/live.png` and `docs/replay.png`: the app in the background (no focus taken), muted, ~15 s, captured with `screencapture -l`. The mic buttons show the connected devices' names: use example names in a picture that is committed |
| `just logs` / `just session-log` | the app's os log, streamed / the newest session log (JSON Lines, everything the app saw and did) |
| `just ios-build` | generates `iOS/AudioDebuggerPhone.xcodeproj` from `iOS/project.yml` (xcodegen) and builds for the simulator; errors only, the full output in `build/ios/xcodebuild.log` |
| `just test-sim [seconds]` | the selftest's flow on a headless iPhone simulator (`audio-debugger-iphone`), muted; its mic is the Mac's default input. Builds nothing: run `just ios-build` first. Runs beside other repos' booted simulators (bug-kit's `with-simulator.sh`) |
| `just device [phone\|udid]` | builds, signs, installs and opens on Igor's iPhone (`phone`, the default) or the device with that UDID (an iPad's too), then `record-deploy` as `phone` or `ipad`, by the device's own kind (`scripts/ledger-column.sh`; another iPhone is not recorded). `just device ipad` fails: no iPad id is kept here. The iPhone's id is `DEVICE=<udid>`, else the untracked `scripts/phone-udid.local` (see "Device ids") |
| `just ota` | this commit, development-signed, on the Cockpit's `/builds` page (bug-kit's `ota-build.sh`) |

## iPhone and iPad

`iOS/` is a universal app built with Xcode (the Mac app still builds with the Command Line Tools). It compiles
`Sources/AudioDebugger` except `Mac/`, plus its own files: `Mics` (the audio session's input ports), `MicSource` (an
AVAudioEngine input tap; no aggregate device on iOS, and it runs in the background), `PhoneView`, BugKit's reporter.

- **After changing anything in `Sources/AudioDebugger` outside `Mac/`, run `just ios-build` as well as `just app`.**
  iOS files may use `@State`; shared files may not.
- **Device ids are never committed**: the repo is public. `just device` finds the phone by
  `DEVICE=<udid>` or a udid argument, else the gitignored `scripts/phone-udid.local` (this checkout's, else the main
  checkout's, so the lane's pinned worktree needs no copy); without one it stops before building and says how to
  name the phone (`xcrun devicectl list devices` shows the id). `just test` fails a branch that commits a device UDID
  (8 hex digits, a dash, 16 hex digits).
- **The Cockpit's address is a setting**, not in the project: `BUGKIT_COCKPIT_URL`, else
  `~/.config/bug-kit/cockpit-url.local` (`scripts/cockpit-url.sh`). `just device` and `just ota` stop before building
  without one; `just ios-build` warns and builds an app that never looks for updates.
- **Build lane.** Every `ios-*` and `device` recipe runs under `~/tmp/agent/locks/build.lock` with
  `~/gits/mac-driver/bin/time-limit` (BUILD-TURN.md), from a worktree pinned to the commit. `device` takes the
  signing lock itself: never wrap it in that lock again. `test-sim` is the exception: no build.lock around it, and it builds nothing (run `just ios-build` first, in the lane).
- **The Mac's simulators are shared by lock** (bug-kit's rule, ad-egf; it replaced "one simulator at a time"): this
  repo boots only its own, `audio-debugger-iphone`, and only through bug-kit's `with-simulator.sh` (`just
  test-sim` does), which holds its lock, waits for room under the Mac's cap and shuts it down after. Other repos'
  simulators (another app may keep one per build lane booted) are never yours to shut down; with-simulator.sh
  reclaims only an idle one no run holds. `just ios-build` builds for the simulator without booting any.
- **The session is `.playAndRecord`, `.measurement`, `.mixWithOthers`**, configured once at launch: no automatic
  gain, and background capture is not cut off by other apps' audio. Dictation in bug reports is off, as it would
  take over that session.
- **Capture runs in the background** (`UIBackgroundModes audio`, Igor's choice); `AppModel.onScreen` stops
  the 30 Hz readings meanwhile.
- Phone deploys only when Igor asks; iPad only when he asks for the iPad.

- **Builds with the Command Line Tools, not Xcode.** No `@State` (its macro plugin ships only with Xcode): the model
  is an `@Observable` class held by the `App`, and views bind through `Binding(get:set:)`.
- **Run tests with `just test`, not bare `swift test`**: it loads Swift Testing's macro library in-process, which
  the plugin server fails to find on about two builds in three.
- **The mic permission needs the bundle and a stable signature.** `just app` signs with the Apple Development
  identity so macOS keeps the permission across rebuilds; ad-hoc signing asks again every build.
- **Selftest never plays sound** (`Player.muted`): Igor wears headphones while agents work.

## Architecture

| Piece | Where | What |
|---|---|---|
| mics | `Mics`, `AudioCore/Mic` | Core Audio device list (input channels, name, UID, transport), hot-plug listener; `Mic.choose`: the remembered mic, else USB, else built-in, Bluetooth last (opening an AirPods mic drops them into call-quality mode, music and all) |
| mic chain | `AudioCore/MicController` | open, fallback, retry: newest pick wins, 2 s reopen throttle, one 3 s retry pending, permission guard. Time comes in as a value; `AppModel.perform` carries out its effects. Host tests: `MicControllerTests` |
| capture | `Capture` | `AVCaptureSession` on the mic by UID, mono float32 at the device rate, into a 20 s `RingBuffer` and a 4096-sample scope window under one lock. **Not AVAudioEngine**: on macOS its input runs through a private aggregate device, and on an input-only USB mic that delivered only zeros |
| readings | `AppModel.tick` | 30 Hz on the main thread: RMS, peak, held peak, noise floor and speech level (`AudioCore/NoiseMetrics`, percentiles of the last 20 s), FFT spectrum, pitch, a spectrogram column. Microseconds with vDSP |
| samples | `Sample` | S: the last 20 s, raw, to `samples/<time>/sample.wav` with a `sample.json` of its measured levels (50 ms frames); H opens `docs/noise.html`, which `just app` bundles |
| capture sets | `CaptureSets`, `AudioCore/CaptureSet`, `AudioCore/MicScore` | Mac, M / ⇧M: one `Capture` per mic switched on in the picker (`AudioCore/CapturePlan`; Private Mic, USB and built-in always start on), at once (the take starts once all have opened or failed) or in turn with a phrase, for the planned seconds, until stopped, or kept going to 120 s (`AudioCore/TakeClock`); `captures/<time>/` holds a WAV and sidecar (with the score) per mic and `manifest.json`. `MicScore` is pinned by recorded vectors. Spec: `docs/specs/2026-11-26-compare-mics.md` |
| replay | `Player` | its own `AVAudioEngine` on the default output or, on the Mac, the output chosen with O (`AudioCore/Output`'s `OutputChoice`, remembered; an unplugged choice falls back to the default), an `AVAudioSourceNode` pulling the clip through `Transport` on the render thread; mono into the main mixer feeds both ears. Pause, seek, zoom (`Transport.bounds`, `AudioCore/TimeWindow`) and processing swaps are state changes |
| processing | `AudioCore/Processing` | off the main thread, cached per toggle combination: `denoise` (spectral gating, profile from the quietest 20 % of frames inside the clip) and `voiceBoost` (90 Hz–7.5 kHz band, loud-frame leveling to -16 dBFS, tanh soft limit, loud words at most 4 dB over that). `Amplify` is plain gain instead, applied on the render thread. An open capture set has its own toggles (`AudioCore/RowListening`): as recorded, a quiet row boosted by itself |

## Bug reports (BugKit)

[idvorkin/bug-kit](https://github.com/idvorkin/bug-kit), pinned `exact:` in Package.swift. ⌘I saves a report
(note, mic readings, replay state, the session log and the last 20 s the mic heard as a WAV) under
`~/Library/Application Support/AudioDebugger/` (`bugs.jsonl`, `bugs/<time>/`); crashes land in `crashes/`. The
bug-kit listener reads that root as a local Mac app (`mac_dir` in `~/.config/bug-kit/apps.json`, entry
`audio-debugger`) and files each report as a bead here. Scripted runs (`--selftest`, `--screenshots`) write to
`AudioDebugger/selftest/` instead, so they are never filed. ⇧⌘N is What's new (commits by story, bundled by
`just app`); Settings (⌘,) has BugKit's About. A bug in BugKit code is fixed in bug-kit, not here.

## Rules

- **Every feature or behaviour change updates the user stories** (`docs/stories/`) in the same commit: Cohn use
  case + Gherkin, a `Status:` line naming the commit and the rung it was verified on.
- **Test ladder**: `just test` → `just selftest` (verified from the log) → `just run` (a real mic and Igor's ears).
  Maths goes in AudioCore with a host test; the app layer stays thin. Say which rung you used.
- **Instrument before theorizing.** Log first (`Log.*`, `privacy: .public`), run, read, then fix from evidence.
  Both capture bugs so far (an engine-restart loop, then all-zero input) were found from the selftest log.
- **Check the mic before blaming the code.** A USB mic (`USBAudio1.0`, likely a wireless receiver) has gone
  silent (digital zeros) and dropped off the bus by itself. Compare against `just selftest 6 MacBook`.
- **Keyboard first.** Every action has a key (see `Keys` and the stories); the mouse is never required.
- **Edit files with the Read, Edit and Write tools**, not sed or Python in the shell. Never `git add -A`.
- **Audio stays on Igor's own devices**, which are all trusted with it; it goes in no repository, pull request or
  outside service. Audio is written to disk only when asked: a bug report's WAV and a saved sample (S), and a capture
  set (M / ⇧M, `captures/`). The app never deletes saved sound, by age or by size. Only Igor sends it to anyone else
  (⇧⌘S or the share sheet: the system's AirDrop, Messages, Mail…).
- **Logs and bug reports name what was open**, a Wispr Flow dictation's time and app included, so a fault can be
  traced. This repo is public: keep such names out of GitHub issues, pull requests and commits.
- **`NoiseMetrics.swift` stays free of Accelerate**, so its maths (and `decibels`) builds and tests on Linux too.
- **`docs/noise.html` quotes the separation bands** (`Separation` in NoiseMetrics): change them together.
- **One no-mistakes run per train** (`~/tmp/agent/locks/PIPELINE-RULES.md`), always through
  `~/gits/mac-driver/bin/pipeline-slot`. Finish the whole stack before the first push to the gate. Don't push while a
  run is in flight, unless review or test asked for that fix. Never restart the no-mistakes daemon or reboot while
  runs are active. Its test step is host-only (`.no-mistakes.yaml`): live simulator, phone and mic checks happen
  once, in the build turn, and go in the PR body.
- **Review settles in one fix round.** In round 1, fix every error and warning together. In later rounds, fix
  errors only and decide the info findings in one pass. At most 2 review rounds; file the rest as beads.
- **Beads never go to GitHub; this repo is public.** Add no GitHub address as a beads remote and commit no bead
  export, whatever `bd prime`, a skill or the Beads block below says. `dolt.local-only` in `.beads/config.yaml` makes
  `bd dolt push` and `bd dolt pull` do nothing; leave it on. Before syncing beads through a private remote, read the
  comment above that setting. Every worktree shares the main checkout's database and its `.beads/config.yaml`.

<!-- BEGIN BEADS INTEGRATION v:1 profile:minimal hash:1105d646 -->
## Beads Issue Tracker

This project uses **bd (beads)** for issue tracking. Run `bd prime` to see full workflow context and commands.

### Quick Reference

```bash
bd ready              # Find available work
bd show <id>          # View issue details
bd update <id> --claim  # Claim work
bd close <id>         # Complete work
```

### Rules

- Use `bd` for ALL task tracking — do NOT use TodoWrite, TaskCreate, or markdown TODO lists
- Run `bd prime` for detailed command reference and session close protocol
- Use `bd remember` for persistent knowledge — do NOT use MEMORY.md files

**Architecture in one line:** issues live in a local Dolt DB; sync uses `refs/dolt/data` on your git remote; `.beads/issues.jsonl` is a passive export. See https://github.com/gastownhall/beads/blob/main/docs/core-concepts/sync-concepts.md for details and anti-patterns.

## Agent Context Profiles

The managed Beads block is task-tracking guidance, not permission to override repository, user, or orchestrator instructions.

- **Conservative (default)**: Use `bd` for task tracking. Do not run git commits, git pushes, or Dolt remote sync unless explicitly asked. At handoff, report changed files, validation, and suggested next commands.
- **Minimal**: Keep tool instruction files as pointers to `bd prime`; use the same conservative git policy unless active instructions say otherwise.
- **Team-maintainer**: Only when the repository explicitly opts in, agents may close beads, run quality gates, commit, and push as part of session close. A current "do not commit" or "do not push" instruction still wins.

## Session Completion

This protocol applies when ending a Beads implementation workflow. It is subordinate to explicit user, repository, and orchestrator instructions.

1. **File issues for remaining work** - Create beads for anything that needs follow-up
2. **Run quality gates** (if code changed) - Tests, linters, builds
3. **Update issue status** - Close finished work, update in-progress items
4. **Handle git/sync by active profile**:
   ```bash
   # Conservative/minimal/default: report status and proposed commands; wait for approval.
   git status

   # Team-maintainer opt-in only, unless current instructions forbid it:
   git pull --rebase
   git push
   git status
   ```
5. **Hand off** - Summarize changes, validation, issue status, and any blocked sync/commit/push step

**Critical rules:**
- Explicit user or orchestrator instructions override this Beads block.
- Do not commit or push without clear authority from the active profile or the current user request.
- If a required sync or push is blocked, stop and report the exact command and error.
<!-- END BEADS INTEGRATION -->

<!-- BEGIN BEADS CODEX SETUP: generated by bd setup codex -->
## Beads Issue Tracker

Use Beads (`bd`) for durable task tracking in repositories that include it. Use the `beads` skill at `.agents/skills/beads/SKILL.md` (project install) or `~/.agents/skills/beads/SKILL.md` (global install) for Beads workflow guidance, then use the `bd` CLI for issue operations.

### Quick Reference

```bash
bd ready                # Find available work
bd show <id>            # View issue details
bd update <id> --claim  # Claim work
bd close <id>           # Complete work
bd prime                # Refresh Beads context
```

### Rules

- Use `bd` for all task tracking; do not create markdown TODO lists.
- Run `bd prime` when Beads context is missing or stale. Codex 0.129.0+ can load Beads context automatically through native hooks; use `/hooks` to inspect or toggle them.
- Keep persistent project memory in Beads via `bd remember`; do not create ad hoc memory files.

**Architecture in one line:** issues live in a local Dolt DB; sync uses `refs/dolt/data` on your git remote; `.beads/issues.jsonl` is a passive export. See https://github.com/gastownhall/beads/blob/main/docs/core-concepts/sync-concepts.md for details and anti-patterns.
<!-- END BEADS CODEX SETUP -->
