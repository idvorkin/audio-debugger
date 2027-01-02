import AudioCore
import Foundation

/// What a capture set's run is doing, for the screen: "Opening 3 mics", "Recording 7 s", or in turn the phrase and
/// whose turn it is.
struct CaptureRun: Equatable {
    var mode: CaptureSet.Mode
    var status: String
    /// In turn, while a mic is listening: the phrase to say.
    var phrase: String?
    /// While a take is recording: how long it runs, which Return (stop) and K (keep going) change.
    var clock: TakeClock?
}

/// Stories 017 (M, every mic at once) and 018 (⇧M, each in turn): record the mics into one capture set,
/// `captures/<yyyyMMdd-HHmmss>/` under `SessionLog.root` (its `selftest/` for scripted runs): one raw WAV and one
/// sample sidecar (with the mic's score) per mic, and `manifest.json` (AudioCore's `CaptureSet`). Each mic gets its
/// own `Capture`; the live mic carries on. Spec: docs/specs/2026-11-26-compare-mics.md.
extension AppModel {
    /// M / ⇧M: open the capture picker (a switch per mic, at once or in turn, seconds), remembering the last choice.
    /// A scripted run (selftest) skips the picker: only the `--mic` mics, 2 s each, and it refuses without `--mic`, so
    /// a script never opens AirPods or wakes a phone.
    func captureSet(_ mode: CaptureSet.Mode) {
        guard captureRun == nil else { return }
        if Launch.scripted {
            guard let filter = Launch.micName else {
                Log.app.error("capture set refused: a scripted run needs --mic to choose its mics")
                return
            }
            startCapture(mode, mode.mics(from: mics, matching: filter), seconds: 2)
            return
        }
        openCapturePicker(mode)
    }

    /// The picker alone (story 021): nothing opens until Return. It starts on Private Mic, the USB mics
    /// and the built-in one, plus any others switched on last time, and each mode's last seconds.
    func openCapturePicker(_ mode: CaptureSet.Mode) {
        let extras = UserDefaults.standard.array(forKey: Self.captureExtrasKey) as? [String] ?? []
        var seconds: [CaptureSet.Mode: Double] = [:]
        for mode in [CaptureSet.Mode.together, .inTurn] {
            seconds[mode] = UserDefaults.standard.object(forKey: Self.captureSecondsKey(mode)) as? Double
        }
        capturePlan = CapturePlan(mics: mics, extras: Set(extras), mode: mode, seconds: seconds)
        SessionLog.shared.event("capture_picker", ["mode": mode.rawValue])
    }

    /// Return in the picker: remember the choice and take the set.
    func startCapturePlan() {
        guard let plan = capturePlan else { return }
        guard !plan.selected.isEmpty else { return }
        UserDefaults.standard.set(plan.extras, forKey: Self.captureExtrasKey)
        UserDefaults.standard.set(plan.seconds, forKey: Self.captureSecondsKey(plan.mode))
        capturePlan = nil
        startCapture(plan.mode, plan.selected, seconds: plan.seconds)
    }

    static let captureExtrasKey = "captureExtraMics"
    static func captureSecondsKey(_ mode: CaptureSet.Mode) -> String {
        mode == .together ? "captureTogetherSeconds" : "captureSeconds.\(mode.rawValue)"
    }

    private func startCapture(_ mode: CaptureSet.Mode, _ chosen: [Mic], seconds secs: Double) {
        guard captureRun == nil else { return }
        guard !chosen.isEmpty else {
            Log.app.info("capture set: no mics to capture (\(mode.rawValue, privacy: .public))")
            captureRun = CaptureRun(mode: mode, status: "No mics to capture")
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { MainActor.assumeIsolated { self.captureRun = nil } }
            return
        }
        SessionLog.shared.event(
            "capture_set_start", ["mode": mode.rawValue, "mics": chosen.map(\.name), "seconds": secs])
        // Set now, not in the task: a second M, or a caller waiting on the run, sees it at once.
        captureRun = CaptureRun(mode: mode, status: "Starting")
        captureTask = Task { @MainActor in
            var set = CaptureSet(created: Date(), mode: mode, seconds: secs)
            set.commit = Self.buildCommit
            let takes =
                mode == .together
                ? await recordTogether(chosen, seconds: secs) : await recordInTurn(chosen, seconds: secs)
            if takes.allSatisfy({ $0.samples.isEmpty && $0.error == nil }) {
                Log.app.info("capture set stopped before any take")
                captureRun = nil
                return
            }
            // What was recorded, not what was planned: the take may have been stopped early or kept going.
            let longest = takes.map { Double($0.samples.count) / $0.rate }.max() ?? secs
            set.seconds = (longest * 10).rounded() / 10
            let offsets =
                mode == .together
                ? CaptureSet.offsets(
                    ends: takes.map(\.end), lengths: takes.map { Double($0.samples.count) / $0.rate })
                : takes.map { _ in 0 }
            for (i, take) in takes.enumerated() {
                let index = i + 1
                var stream = CaptureSet.Stream(
                    index: index, name: take.mic.name, uid: take.mic.uid, kind: take.mic.kind, openMs: take.openMs,
                    error: take.error)
                if take.error == nil && !take.samples.isEmpty {
                    stream.rate = take.rate
                    stream.file = CaptureSet.fileStem(index: index, name: take.mic.name) + ".wav"
                    stream.offset = (offsets[i] * 1000).rounded() / 1000
                    stream.started = take.end - Double(take.samples.count) / take.rate
                } else if stream.error == nil {
                    stream.error = "opened but sent no audio"
                }
                set.streams.append(stream)
            }
            captureRun = CaptureRun(mode: mode, status: "Saving")
            await save(set, takes)
        }
    }

    /// Esc while a set is being taken: at once, nothing is saved; in turn, the takes so far are.
    func stopCaptureSet() {
        captureTask?.cancel()
    }

    /// Return while a take records: end it now and keep it.
    func endTake() { captureRun?.clock?.stop() }

    /// K while a take records: don't stop at the planned seconds.
    func keepTakeGoing() { captureRun?.clock?.keepGoing() }

    /// Lets the open mics record until the take's clock is done, showing it; the seconds recorded, or nil on Esc.
    private func runClock(_ mode: CaptureSet.Mode, _ label: String, phrase: String? = nil, seconds: Double) async
        -> Double?
    {
        let started = ContinuousClock.now
        captureRun = CaptureRun(mode: mode, status: label, phrase: phrase, clock: TakeClock(planned: seconds))
        while let clock = captureRun?.clock {
            let elapsed = (ContinuousClock.now - started) / .seconds(1)
            if clock.isDone(at: elapsed) {
                captureRun?.clock = nil
                SessionLog.shared.event(
                    "capture_take", ["seconds": elapsed, "stopped": clock.stopped, "kept_going": clock.keepsGoing])
                return min(elapsed, clock.target)
            }
            let status = "\(label): \(clock.status(at: elapsed))"
            if captureRun?.status != status { captureRun?.status = status }
            do { try await Task.sleep(for: .milliseconds(100)) } catch { return nil }
        }
        return nil
    }

    private func recordTogether(_ mics: [Mic], seconds: Double) async -> [Take] {
        captureRun = CaptureRun(mode: .together, status: "Opening \(mics.count) mic\(mics.count == 1 ? "" : "s")")
        let captures = mics.map { _ in Capture(seconds: Int(TakeClock.limit)) }
        // Every open starts now, each on its own capture's queue; the take starts once they have all opened or
        // failed, so every stream covers the same span (a Bluetooth mic can take seconds).
        let opens = zip(captures, mics).map { capture, mic in Task { await Self.open(capture, mic) } }
        var results: [(Result<Double, Error>, Int)] = []
        for open in opens { results.append(await open.value) }
        defer { for capture in captures { capture.stop() } }
        for (mic, (result, ms)) in zip(mics, results) {
            let outcome = (try? result.get()).map { "\($0) Hz" } ?? "failed"
            Log.mic.info("capture set: \(mic.name, privacy: .public) \(outcome, privacy: .public) in \(ms) ms")
        }
        guard results.contains(where: { (try? $0.0.get()) != nil }) else {
            return zip(mics, results).map { Take(mic: $0, openMs: $1.1, error: Self.reason($1.0)) }
        }
        guard let recorded = await runClock(.together, "Recording every mic", seconds: seconds) else { return [] }
        return zip(zip(mics, captures), results).map { pair, opened in
            let (mic, capture) = pair
            guard case .success = opened.0 else {
                return Take(mic: mic, openMs: opened.1, error: Self.reason(opened.0))
            }
            let t = capture.take(seconds: recorded)
            return Take(mic: mic, openMs: opened.1, samples: t.samples, rate: t.rate, end: t.end)
        }
    }

    private func recordInTurn(_ mics: [Mic], seconds: Double) async -> [Take] {
        var takes: [Take] = []
        for (i, mic) in mics.enumerated() {
            let turn = "\(mic.name), \(i + 1) of \(mics.count)"
            captureRun = CaptureRun(mode: .inTurn, status: "Opening \(turn)")
            let capture = Capture(seconds: Int(TakeClock.limit))
            let (result, ms) = await Self.open(capture, mic)
            Log.mic.info("capture set in turn: \(turn, privacy: .public) opened in \(ms) ms")
            guard case .success = result else {
                capture.stop()
                takes.append(Take(mic: mic, openMs: ms, error: Self.reason(result)))
                continue
            }
            let recorded = await runClock(.inTurn, turn, phrase: CaptureSet.phrase, seconds: seconds)
            capture.stop()
            guard let recorded else { break }
            let t = capture.take(seconds: recorded)
            takes.append(Take(mic: mic, openMs: ms, samples: t.samples, rate: t.rate, end: t.end))
        }
        return takes
    }

    private func save(_ set: CaptureSet, _ takes: [Take]) async {
        let name = Self.captureStamp.string(from: set.created)
        let folder = SessionLog.root.appendingPathComponent("captures/\(name)", isDirectory: true)
        do {
            try await Task.detached(priority: .userInitiated) {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                for (stream, take) in zip(set.streams, takes) {
                    guard let file = stream.file else { continue }
                    try writeWAV(take.samples, sampleRate: take.rate, to: folder.appendingPathComponent(file))
                    var sidecar = sampleSidecar(
                        take.samples, rate: take.rate, mic: take.mic.name, commit: set.commit ?? "")
                    sidecar.merge(Self.scoreFields(take.samples, rate: take.rate)) { _, b in b }
                    let json = try JSONSerialization.data(
                        withJSONObject: sidecar, options: [.prettyPrinted, .sortedKeys])
                    let stem = (file as NSString).deletingPathExtension
                    try json.write(to: folder.appendingPathComponent(stem + ".json"))
                }
                try set.encoded().write(to: folder.appendingPathComponent("manifest.json"))
            }.value
            let ok = set.streams.filter { $0.file != nil }.count
            SessionLog.shared.event(
                "capture_set_saved",
                ["folder": name, "mode": set.mode.rawValue, "streams": set.streams.count, "recorded": ok])
            Log.app.info(
                "saved capture set captures/\(name, privacy: .public): \(ok) of \(set.streams.count) mics recorded")
            captureSaved = name
            #if os(macOS)
            openComparison(folder)  // story 019: the set just taken opens for comparison
            #endif
        } catch {
            Log.app.error("capture set failed: \(String(describing: error), privacy: .public)")
            captureRun = CaptureRun(mode: set.mode, status: "Could not save: \(error.localizedDescription)")
            try? await Task.sleep(for: .seconds(4))
        }
        captureRun = nil
    }

    private static func open(_ capture: Capture, _ mic: Mic) async -> (Result<Double, Error>, Int) {
        let start = Date()
        let result = await withCheckedContinuation { done in capture.start(mic: mic) { done.resume(returning: $0) } }
        return (result, Int(Date().timeIntervalSince(start) * 1000))
    }

    private static func reason(_ result: Result<Double, Error>) -> String? {
        if case .failure(let error) = result { return String(describing: error) }
        return nil
    }

    /// The mic's score (AudioCore's `MicScore`) for the sidecar; `score_floor_db` is not the readout's floor.
    nonisolated static func scoreFields(_ x: [Float], rate: Double) -> [String: Any] {
        let r = MicScore.measure(x, sampleRate: rate)
        var d: [String: Any] = [
            "score": r.score, "score_pieces": r.pieces, "score_clipped_pieces": r.clips,
            "score_dropout_pieces": r.dropouts,
        ]
        if let v = r.floorDB { d["score_floor_db"] = jsonNumber(v, places: 1) }
        if let v = r.speechDB { d["score_speech_db"] = jsonNumber(v, places: 1) }
        if let v = r.snrDB { d["snr_db"] = jsonNumber(v, places: 1) }
        return d
    }

    private static let captureStamp: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss"
        return f
    }()
}

/// One mic's take: its samples, or why there are none.
struct Take: Sendable {
    var mic: Mic
    var openMs: Int
    var samples: [Float] = []
    var rate: Double = 48_000
    var end: TimeInterval = 0
    var error: String?
}
