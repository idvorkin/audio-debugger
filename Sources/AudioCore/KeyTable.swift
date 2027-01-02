import BugKit

/// Story 016: every key the app answers, as BugKit's shared key table. The key sheet (?) shows it, the iPad registers
/// its bare keys as keyboard commands from it (so holding ⌘ lists them), and a host test checks it against the
/// stories' "Keys at a glance", so the three never drift.
public enum KeyTable {
    public static let all = KeyHelpTable(entries: [
        KeyHelpEntry("1–9", "Switch to that mic; in a capture set, play that row (so does a click on it)"),
        KeyHelpEntry(
            "Space", "Play / pause the replay; with none open, replay the last 20 s", [.init("space", "Play / Pause")]),
        KeyHelpEntry(
            "R / T / Y", "Replay the last 5 / 10 / 20 s",
            [.init("r", "Replay Last 5 s"), .init("t", "Replay Last 10 s"), .init("y", "Replay Last 20 s")]),
        KeyHelpEntry("A", "Replay from the start", [.init("a", "Replay From the Start")]),
        KeyHelpEntry(
            "← / → (⇧ for 5 s)", "Jump back / forward 1 s",
            [
                .init("left", "Back 1 s"), .init("right", "Forward 1 s"), .init("left", "Back 5 s", shift: true),
                .init("right", "Forward 5 s", shift: true),
            ]),
        KeyHelpEntry(
            "N / B", "Noise reduction / voice boost on and off (for an open capture set, its own)",
            [.init("n", "Noise Reduction On/Off"), .init("b", "Voice Boost On/Off")]),
        KeyHelpEntry(
            "↑ / ↓ (⇧ for 5 dB)",
            "Mac: amplify the replay 1 dB more / less, in place of voice boost (the slider beside its waveform)"),
        KeyHelpEntry(
            "C", "Reset held peaks, clip count and the noise readout", [.init("c", "Reset Peaks and Noise Readout")]),
        KeyHelpEntry("S", "Save the last 20 s as a WAV with its measurements", [.init("s", "Save Sample")]),
        // Mac only (stories 017/018), so no iPad command.
        KeyHelpEntry(
            "M / ⇧M",
            "Mac: pick mics to capture into one set, at once / in turn; in the picker 1–9 switch a mic, T at once or in "
                + "turn, ← / → seconds, Return starts; while recording, Return stops and saves, K keeps going, Esc cancels"
        ),
        KeyHelpEntry("Z", "Mac: zoom back out (drag across a waveform to zoom in and hear that stretch)"),
        KeyHelpEntry("O", "Mac: replay on the next output (system default, then each speaker or headphone)"),
        KeyHelpEntry("⇥", "Capture set: back to the row played before, at the same place (A/B)"),
        KeyHelpEntry("⌘O / ⌘R", "Mac: open a capture set / reveal the open set, else the last sample, in Finder"),
        KeyHelpEntry(
            "W or ⇧⌘O", "Mac: load the last 9 Wispr Flow dictations to hear and compare, newest first (1–9 play one)"),
        KeyHelpEntry("⇧⌘S", "Share the open capture set, else the last sample (AirDrop, Messages, Mail, Files…)"),
        KeyHelpEntry(
            "H", "Open the noise explainer (what floor, speech and separation mean)", [.init("h", "Noise Explainer")]),
        KeyHelpEntry("?", "Show every key", [.init("?", "Show Every Key")]),
        KeyHelpEntry("Esc or ⌘.", "Close the key sheet, else zoom out, else close the replay, else the capture set"),
        KeyHelpEntry("⌘I", "Report a bug"),
        KeyHelpEntry("⇧⌘N", "What's new"),
    ])

    /// Story 003: how many seconds each replay key plays, shortest first along the keyboard.
    public static let replaySeconds: [String: Int] = ["r": 5, "t": 10, "y": 20]
}
