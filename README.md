# Audio Debugger

A native macOS app for finding out how a microphone actually sounds: see the signal live, then hear the last
20 seconds back, cleaned up, without ever pressing record.

![Live view: mic picker, waveform, spectrum, spectrogram and level meter](docs/live.png)

## What it shows

- **Every mic as a button** (keys 1–9). The choice is remembered and comes back when a USB mic is re-plugged; it
  never opens AirPods by accident (that drops them into call-quality mode, music and all).
- **Input line** under the mic bar: the input in use, the rate it opened at, call mode (HFP) when a headset is in
  it, and the highest frequency that rate carries (Nyquist), marked on the spectrum; above it, the spectrogram
  stays black.
- **Waveform** scaled to its own peak, so a quiet mic still fills it.
- **Spectrum** (log frequency, dBFS, with a decaying peak line) and a **0–8 kHz spectrogram** for hum, hiss and
  the shape of your voice.
- **Level meter**: RMS and peak, the held peak, guides at -18 and -6 dBFS.
- **Status line**: RMS, peak, dominant frequency, pitch as a note (`A2 +3¢`), clipped samples, and a gain hint
  ("too quiet — turn gain up").
- **Dead mic line**: in red, when the mic sends exact zeros for a second or more (digital silence, not a quiet
  room) or stops sending audio at all, naming the mic and its device id, selectable to copy; it goes into the
  session log and bug reports, and clears when sound comes back.
- **Noise readout**: over the last 20 s, the noise floor (the gaps between words), the speech level, and the
  separation between them with a GOOD / OK / POOR band (`noise floor -62 dB  speech -17 dB  speech − floor 45 dB
  GOOD`). **H** opens [Reading background noise](docs/noise.html), which explains these numbers, where the voice
  sits in frequency, voice activity detection and Bluetooth codecs, each in an ELI5 and a regular version
  (download the file to read it offline; the Mac app bundles it).
- **Save sample (S)**: the last 20 s as a WAV, raw, with a JSON sidecar of its measured floor, speech level,
  separation, peak and clipped samples, under `~/Library/Application Support/AudioDebugger/samples/`.
- **Share (⇧⌘S) and Reveal (⌘R, Mac)**: the last sample (or the open capture set) through the system share sheet:
  AirDrop, Messages, Mail, Files. Only when you ask; the app never sends anything on its own.
- **Capture mics (M, Mac)**: a picker with a switch per mic (Private Mic, USB and built-in start on; Bluetooth and
  iPhone mics start off, since opening one puts AirPods in call mode or wakes the phone), at once or in turn, and the
  seconds (30 at once to start). Return records one capture set under `captures/`: a raw WAV and a sidecar with a
  0–100 score per mic, and `manifest.json` that lines the streams up. While it records, Return stops early and saves,
  and K keeps going past the seconds. In turn (T, or ⇧M) records each mic after the other with a phrase to say. Esc
  cancels; in turn, the mics already done are saved.

![Capture picker: a switch per mic, at once or in turn, seconds](docs/picker.png)
- **Compare a capture set (Mac)**: the set just taken opens by itself, or any earlier one with ⌘O. Mics are ranked best
  to worst with the numbers behind the score, their waveforms lined up in time and their spectra overlaid; 1–9 or a
  click play a mic (as recorded, a quiet one boosted; N and B change that), ⇥ flips back to the one before at the same
  place, and a drag across a waveform zooms into that stretch and plays it (Z zooms out).

![Capture set viewer: mics ranked by score, aligned waveforms, overlaid spectra](docs/compare.png)
- **Recent Wispr Flow dictations (W or ⇧⌘O, Mac)**: the last 9 that still have their audio, in the same viewer, newest
  first instead of ranked, each with the mic it used and what Wispr Flow heard. Its database is only read
  ([story 022](docs/stories/05-comparing-mics.md#022--hear-what-wispr-flow-captured)).

## Hearing it back

![Replay panel: the clip's waveform with a playhead, transport, scrubber and processing toggles](docs/replay.png)

The last 20 seconds the open mic heard are always kept; switching to another mic starts over. **R / T / Y** replay the
last 5 / 10 / 20 s (Space with nothing open replays 20 s). **?** lists every key; on an iPad, holding ⌘ does too, and
⌘. closes the replay.

![Key sheet (?): every key and what it does](docs/keys.png)

- **Space** pauses and resumes, **A** starts over, **← / →** jump a second (⇧ for five); click the
  waveform, or use the scrubber. Dragging across the waveform zooms into that stretch on the Mac (Z zooms out) and
  scrubs on an iPhone or iPad.
- **Noise reduction (N)**: spectral gating, with the noise profile learned from the quietest moments of the clip.
- **Voice boost (B)**: voice band only (90 Hz–7.5 kHz), speech brought to -16 dBFS (less if that would flatten
  its loud words), peaks soft-limited.
- Toggle either while it plays: it keeps your place, so you can A/B the difference.
- **Amplify (↑ / ↓, ⇧ for 5 dB, Mac)**: the slider beside the waveform turns a quiet clip up, in place of voice boost.
- **Output (O, Mac)**: replay plays on an output chosen apart from the mic (the system default, then each speaker or
  headphone in turn), named on the line under the input and remembered. An unplugged choice falls back to the system
  default until it is back. The Mac's own sound settings are never changed. On an iPhone or iPad the line shows the
  system's route, with its route picker to change it, in amber when a headset's open mic ties the output to it.

On a hissy mic, noise reduction and voice boost together raise the voice above the hiss between words by more than 15 dB (a host test).

## Bug reports

**⌘I**, a sentence, Return: the report keeps the last 20 seconds the mic heard (a WAV), the session log, the mic's
readings and the replay's state, through [BugKit](https://github.com/idvorkin/bug-kit). Nothing leaves the Mac;
the bug-kit listener files it as a bead. **⇧⌘N** shows what's new.

## Build and run

Needs macOS 14+, the Command Line Tools (Swift 6) and [just](https://github.com/casey/just).

```bash
just run          # build, sign, open (asks for the microphone once)
just test         # host tests for the DSP core
just selftest     # the replay flow, scripted and muted, verified from the log
just screenshots  # regenerate the two images above
```

See [AGENTS.md](AGENTS.md) for the architecture and [docs/stories](docs/stories/README.md) for the spec and the
full key table.
