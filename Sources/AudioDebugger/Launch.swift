import AudioCore
import Foundation

enum Launch {
    /// `--mic NAME`: open the first mic whose name contains NAME, over the remembered one (not saved).
    static var micName: String? {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--mic"), i + 1 < args.count else { return nil }
        return args[i + 1]
    }

    /// `--selftest N`: run the scripted flow after N seconds of capture, muted, then quit.
    static var selfTestSeconds: Double? {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--selftest") else { return nil }
        return i + 1 < args.count ? Double(args[i + 1]) ?? 6 : 6
    }

    /// `--screenshots DIR`: save the window live and with a replay open, and the key sheet, into DIR, muted, then quit.
    static var screenshotDir: URL? {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--screenshots"), i + 1 < args.count else { return nil }
        return URL(fileURLWithPath: args[i + 1], isDirectory: true)
    }

    /// A scripted run: its logs and reports go in their own folder, so the listener never files them.
    static var scripted: Bool { selfTestSeconds != nil || screenshotDir != nil }
}

/// `just selftest`: drive the replay flow muted and log what happened, then quit. Verified from the log.
@MainActor
enum SelfTest {
    static func run(_ model: AppModel, after seconds: Double) {
        model.player.muted = true
        Log.selftest.info("selftest: capturing for \(seconds, privacy: .public)s")
        Task { @MainActor in
            func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
            await wait(seconds)
            Log.selftest.info(
                "mic \(model.mic?.name ?? "none", privacy: .public); mics \(model.mics.count, privacy: .public); error \(model.micError ?? "none", privacy: .public); silence \(model.silenceError ?? "none", privacy: .public)"
            )
            _ = model.press(.character("r"), shift: false)  // story 003: R is the last 5 s
            await wait(2)
            Log.selftest.info(
                "replay open \(model.replayOpen, privacy: .public) length \(model.seconds(model.replayLength), format: .fixed(precision: 2), privacy: .public)s position \(model.seconds(model.position), format: .fixed(precision: 2), privacy: .public)s playing \(model.playing, privacy: .public) busy \(model.processingBusy, privacy: .public)"
            )
            model.togglePlay()
            let paused = model.player.transport.position
            await wait(0.5)
            Log.selftest.info("paused: position held \(paused == model.player.transport.position, privacy: .public)")
            model.seek(to: model.replayLength / 2)
            Log.selftest.info(
                "seek to middle: \(model.seconds(model.position), format: .fixed(precision: 2), privacy: .public)s")
            #if os(macOS)
            let amplified = model.amplifyDB  // remembered, and voice boost clears it
            #endif
            model.setNoiseReduction(!model.processing.noiseReduction)
            await wait(1.5)
            model.setVoiceBoost(!model.processing.voiceBoost)
            await wait(1.5)
            Log.selftest.info(
                "after toggles (\(model.processing.label, privacy: .public)): position \(model.seconds(model.position), format: .fixed(precision: 2), privacy: .public)s, length \(model.seconds(model.replayLength), format: .fixed(precision: 2), privacy: .public)s"
            )
            model.setNoiseReduction(!model.processing.noiseReduction)
            model.setVoiceBoost(!model.processing.voiceBoost)
            #if os(macOS)
            if amplified > 0 { model.setAmplify(amplified) }
            #endif
            model.restart()
            await wait(1)
            Log.selftest.info(
                "restart then 1s: position \(model.seconds(model.position), format: .fixed(precision: 2), privacy: .public)s playing \(model.playing, privacy: .public)"
            )
            model.jump(seconds: 1)
            model.closeReplay()
            // Story 016: ? opens the key sheet, keys behind it do nothing, Esc closes it; Y is the last 20 s.
            _ = model.press(.character("?"), shift: true)
            let up = model.showKeys
            _ = model.press(.character("y"), shift: false)
            let blocked = !model.replayOpen
            _ = model.press(.escape, shift: false)
            Log.selftest.info(
                "key sheet: up \(up, privacy: .public), Y blocked \(blocked, privacy: .public), closed by Esc \(!model.showKeys, privacy: .public)"
            )
            _ = model.press(.character("y"), shift: false)
            await wait(0.5)
            Log.selftest.info(
                "Y: replay \(model.seconds(model.replayLength), format: .fixed(precision: 2), privacy: .public)s")
            model.cancel()
            model.bugNote = "selftest report"
            model.saveBug()
            await wait(1.5)
            let folder = model.bugSaved.map { SessionLog.root.appendingPathComponent($0) }  // "bugs/<time>"
            let files = folder.flatMap { try? FileManager.default.contentsOfDirectory(atPath: $0.path) } ?? []
            Log.selftest.info(
                "bug report \(model.bugSaved ?? "none", privacy: .public): \(files.sorted().joined(separator: " "), privacy: .public)"
            )
            let levels = model.levels
            Log.selftest.info(
                "noise readout: floor \(dbReading(levels?.floorDB), privacy: .public) speech \(dbReading(levels?.speechDB), privacy: .public) separation \(levels?.separation.rawValue ?? "—", privacy: .public)"
            )
            model.saveSample()
            await wait(1.5)
            let sample = model.sampleSaved.map { SessionLog.root.appendingPathComponent("samples/\($0)") }
            let sampleFiles = sample.flatMap { try? FileManager.default.contentsOfDirectory(atPath: $0.path) } ?? []
            Log.selftest.info(
                "sample \(model.sampleSaved ?? "none", privacy: .public): \(sampleFiles.sorted().joined(separator: " "), privacy: .public)"
            )
            // Story 013 (ad-ejj): what Share and Reveal would hand over, and that it is on disk.
            let share = model.shareItems
            let present = share.items.allSatisfy { FileManager.default.fileExists(atPath: $0.path) }
            Log.selftest.info(
                "share \(share.what, privacy: .public): \(share.items.map(\.lastPathComponent).joined(separator: " "), privacy: .public); all present \(present, privacy: .public)"
            )
            #if os(macOS)
            await captureSets(model)
            await outputs(model)
            await wisprFlow(model)
            #endif
            Log.selftest.info("selftest done")
            quitApp()
        }
    }

    #if os(macOS)
    /// Story 020: list the outputs, play a replay (muted) on the built-in speakers, step with O, then put the
    /// remembered choice back as it was: the selftest shares the app's settings.
    private static func outputs(_ model: AppModel) async {
        let remembered = model.output.wanted
        let names = model.output.outputs.map(\.name)
        Log.selftest.info("outputs: \(names.joined(separator: ", "), privacy: .public)")
        if let builtIn = model.output.outputs.first(where: { $0.name.contains("MacBook") }) {
            model.selectOutput(builtIn.uid)
            _ = model.press(.character("r"), shift: false)
            try? await Task.sleep(for: .seconds(0.5))
            Log.selftest.info(
                "output chosen: \(model.output.active?.name ?? "system default", privacy: .public); replay playing \(model.playing, privacy: .public)"
            )
            model.closeReplay()
        }
        _ = model.press(.character("o"), shift: false)
        Log.selftest.info("O: \(model.output.active?.name ?? "system default", privacy: .public)")
        model.selectOutput(remembered)
        Log.selftest.info("output restored: \(model.output.wanted ?? "system default", privacy: .public)")
    }

    /// Story 022: W loads Wispr Flow's recent dictations (read-only) into the compare view; 2 then 1 play rows (muted),
    /// each from its start; Esc Esc closes. Logs how many there are and the rows played.
    private static func wisprFlow(_ model: AppModel) async {
        model.comparisonError = nil
        _ = model.press(.character("w"), shift: false)
        var waited = 0
        while model.comparison?.kind != .dictations && model.comparisonError == nil && waited < 40 {
            try? await Task.sleep(for: .seconds(0.25))
            waited += 1
        }
        guard let c = model.comparison, c.kind == .dictations else {
            Log.selftest.info("wispr flow: not loaded: \(model.comparisonError ?? "timed out", privacy: .public)")
            return
        }
        Log.selftest.info("wispr flow: \(c.rows.count, privacy: .public) dictations")
        _ = model.press(.character("2"), shift: false)
        try? await Task.sleep(for: .seconds(0.5))
        _ = model.press(.character("1"), shift: false)
        try? await Task.sleep(for: .seconds(0.3))
        Log.selftest.info(
            "wispr play 2 then 1: row \(model.playingRow.map { $0 + 1 } ?? 0) before \(model.previousRow.map { $0 + 1 } ?? 0) from the start \(model.seconds(model.position) < 0.5, privacy: .public)"
        )
        let report = model.bugContext()
        Log.selftest.info(
            "wispr bug report: dictation \(report["dictation"] == .string(c.rows[0].stream.name) ? "named" : "missing", privacy: .public), place \(report["replay_time"] != nil, privacy: .public), length \(report["replay_duration"] != nil, privacy: .public)"
        )
        _ = model.press(.escape, shift: false)
        _ = model.press(.escape, shift: false)
        Log.selftest.info(
            "wispr Esc Esc: replay open \(model.replayOpen, privacy: .public), set open \(model.comparison != nil, privacy: .public)"
        )
    }

    /// Stories 017/018: M, then ⇧M, through the keys: a 2 s capture set at once, then in turn, of the `--mic` mics
    /// only, so a selftest never opens AirPods or wakes an iPhone (without `--mic` the app refuses). Checks each
    /// manifest and its files.
    private static func captureSets(_ model: AppModel) async {
        // Story 021: the picker's keys, then Esc. Never Return: that would open the mics it lists.
        model.openCapturePicker(.together)
        let before = model.capturePlan.map { $0.selected.map(\.name) } ?? []
        _ = model.press(.character("1"), shift: false)
        _ = model.press(.character("t"), shift: false)
        _ = model.press(.right, shift: false)
        let plan = model.capturePlan
        let risky = plan?.mics.filter { CapturePlan.risk($0) != nil && plan?.isOn($0) == false }.map(\.name) ?? []
        Log.selftest.info(
            "picker: on at first \(before.joined(separator: ", "), privacy: .public); risky off \(risky.joined(separator: ", "), privacy: .public); after 1 T →: \(plan?.selected.map(\.name).joined(separator: ", ") ?? "", privacy: .public), \(plan?.mode.rawValue ?? "", privacy: .public), \(Int(plan?.seconds ?? 0)) s"
        )
        _ = model.press(.escape, shift: false)
        Log.selftest.info(
            "picker Esc: closed \(model.capturePlan == nil, privacy: .public), capturing \(model.captureRun != nil, privacy: .public)"
        )
        guard Launch.micName != nil else {
            Log.selftest.info("capture set: skipped (no --mic filter)")
            return
        }
        for mode in [CaptureSet.Mode.together, .inTurn] {
            model.captureSaved = nil
            _ = model.press(.character(mode == .together ? "m" : "M"), shift: mode == .inTurn)
            // Story 017: K keeps the 2 s take at once going; Return, a second past its end, stops and saves it.
            if mode == .together {
                for _ in 0..<40 where model.captureRun?.clock == nil { try? await Task.sleep(for: .seconds(0.25)) }
                _ = model.press(.character("k"), shift: false)
                try? await Task.sleep(for: .seconds(3))
                Log.selftest.info("K: still recording \(model.captureRun?.clock != nil, privacy: .public)")
                _ = model.press(.character("\r"), shift: false)
            }
            var waited = 0
            while model.captureRun != nil && waited < 60 {
                try? await Task.sleep(for: .seconds(0.5))
                waited += 1
            }
            guard let name = model.captureSaved else {
                Log.selftest.error("capture set \(mode.rawValue, privacy: .public): not saved")
                continue
            }
            let folder = SessionLog.root.appendingPathComponent("captures/\(name)")
            let files = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
            let manifest = (try? Data(contentsOf: folder.appendingPathComponent("manifest.json")))
                .flatMap { try? CaptureSet.decode($0) }
            let streams = manifest?.streams.map { s in
                "\(s.name) \(s.rate.map { "\(Int($0)) Hz" } ?? "failed") offset \(s.offset ?? 0) open \(s.openMs ?? 0) ms"
            }
            Log.selftest.info(
                "capture set \(mode.rawValue, privacy: .public) captures/\(name, privacy: .public): \(files.sorted().joined(separator: " "), privacy: .public); streams \(streams?.joined(separator: "; ") ?? "no manifest", privacy: .public)"
            )
        }
        // Story 019: the set just taken opens for comparison; 1 plays its first row (muted); Esc twice closes
        // the replay, then the set.
        var waited = 0
        while (model.comparison == nil || model.comparisonName != model.captureSaved) && waited < 20 {
            try? await Task.sleep(for: .seconds(0.25))
            waited += 1
        }
        guard let c = model.comparison else {
            Log.selftest.error("comparison: did not open")
            return
        }
        let rows = c.rows.map { r in
            "\(r.stream.name) score \(r.reading.map { "\($0.score)" } ?? "—") \(String(format: "%.2f", r.seconds))s"
        }
        Log.selftest.info(
            "comparison \(model.comparisonName ?? "", privacy: .public): \(rows.joined(separator: "; "), privacy: .public)"
        )
        _ = model.press(.character("1"), shift: false)
        try? await Task.sleep(for: .seconds(0.5))
        Log.selftest.info(
            "comparison play 1: row \(model.playingRow.map { $0 + 1 } ?? 0) replay open \(model.replayOpen, privacy: .public) playing \(model.playing, privacy: .public) length \(model.seconds(model.replayLength), format: .fixed(precision: 2), privacy: .public)s"
        )
        // Stories 019, 028: a quiet row's boost comes on by itself and B overrules it; a zoom plays its stretch and stops
        // at its end; Esc zooms out and leaves the replay open.
        let automatic = model.heard.voiceBoost, reason = model.boostReason ?? "loud enough"
        _ = model.press(.character("b"), shift: false)
        Log.selftest.info(
            "comparison boost: at first \(automatic, privacy: .public) (\(reason, privacy: .public)), after B \(model.heard.voiceBoost, privacy: .public)"
        )
        model.zoomReplay(to: TimeWindow(start: 0.5, end: 1))
        try? await Task.sleep(for: .seconds(1))
        let stopped = model.seconds(model.player.transport.position)
        _ = model.press(.escape, shift: false)
        Log.selftest.info(
            "zoom 0.5–1 s: stopped at \(stopped, format: .fixed(precision: 2), privacy: .public)s; Esc: zoomed \(model.zoom != nil, privacy: .public), replay open \(model.replayOpen, privacy: .public)"
        )
        _ = model.press(.escape, shift: false)
        _ = model.press(.escape, shift: false)
        Log.selftest.info(
            "comparison Esc Esc: replay open \(model.replayOpen, privacy: .public), set open \(model.comparison != nil, privacy: .public)"
        )
    }
    #endif
}
