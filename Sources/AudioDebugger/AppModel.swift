import AVFoundation
import AudioCore
import BugKit
import CoreGraphics
import Foundation
import Observation

/// Which processing a replay clip has; each combination is computed once per replay and cached.
struct Processing: Hashable {
    var noiseReduction: Bool
    var voiceBoost: Bool

    var label: String {
        [noiseReduction ? "denoise" : nil, voiceBoost ? "boost" : nil].compactMap { $0 }.joined(separator: "+")
    }
}

/// One min/max column of the replay envelope.
struct EnvelopeColumn {
    let low: Float
    let high: Float
}

private enum Key {
    static let mic = "micUID"
    static let noiseReduction = "noiseReduction"
    static let voiceBoost = "voiceBoost"
    static let amplify = "amplifyDB"
    static let output = "outputUID"
}

@MainActor @Observable
final class AppModel {
    // Mics: the open, fallback and retry chain is `micControl`'s (AudioCore/MicController.swift, host-tested).
    var mics: [Mic] { micControl.mics }
    var mic: Mic? { micControl.mic }
    var micError: String? { micControl.error }
    /// Story 024: the open mic is sending exact zeros, or no buffers; nil while it sends sound.
    private(set) var silenceError: String?
    /// The open input, its rate and call mode (story 015); nil while none is open. The rate is the readings' own.
    private(set) var input: InputFormat?
    /// The mic and rate `input` was last opened at, so a route change can refresh its name and call mode.
    private var opened: (mic: Mic, rate: Double)?
    /// Story 020 (Mac): the replay's output, chosen apart from the mic and remembered; nil wanted is the system
    /// default.
    private(set) var output = OutputChoice(
        wanted: UserDefaults.standard.string(forKey: Key.output), outputs: [])

    // Live readings, refreshed 30 times a second.
    private(set) var waveform: [Float] = []
    private(set) var spectrum: [Float] = []
    private(set) var spectrumPeak: [Float] = []
    private(set) var frequencies: [Float] = []
    private(set) var spectrogram: CGImage?
    private(set) var rmsDB: Float = -200
    private(set) var peakDB: Float = -200
    private(set) var heldPeakDB: Float = -120
    /// Floor, speech level and their separation over the last 20 s (AudioCore/NoiseMetrics.swift).
    var levels: LevelSummary? { floor.summary }
    private(set) var dominantHz: Float = 0
    private(set) var pitchHz: Float = 0
    private(set) var clips = 0
    var hint: GainHint { GainHint(peakDB: peakDB, heldPeakDB: heldPeakDB) }

    // Replay
    private(set) var replayOpen = false
    private(set) var replayLength = 0
    private(set) var position = 0
    private(set) var playing = false
    private(set) var envelope: [EnvelopeColumn] = []
    private(set) var processingBusy = false
    private(set) var processing: Processing {
        didSet {
            UserDefaults.standard.set(processing.noiseReduction, forKey: Key.noiseReduction)
            UserDefaults.standard.set(processing.voiceBoost, forKey: Key.voiceBoost)
            if oldValue != processing { applyProcessing() }
        }
    }
    /// Story 029: the live replay's gain in dB, remembered like its toggles; a capture set's is in `listening`.
    private var liveAmplifyDB = Amplify.clamp(UserDefaults.standard.double(forKey: Key.amplify)) {
        didSet { UserDefaults.standard.set(liveAmplifyDB, forKey: Key.amplify) }
    }
    /// The gain the clip in the player is heard at, so the waveform is drawn through it.
    private(set) var heardGain: Float = 1
    /// Story 019: how the open capture set's rows are heard; apart from `processing`, which is the live replay's.
    var listening = RowListening() {
        didSet {
            if oldValue.noiseReduction != listening.noiseReduction || oldValue.voiceBoost != listening.voiceBoost {
                applyProcessing()
            }
            applyGain()
        }
    }
    /// Story 028: the stretch of time zoomed into and played, on the set's timeline (or from a live replay's start);
    /// nil is all of it. `selecting` is the one being dragged.
    private(set) var zoom: TimeWindow?
    var selecting: TimeWindow?
    /// The open set's waveform lanes, by row, as zoomed.
    private(set) var lanes: [Comparison.Lane?] = []
    var replaySampleRate: Double { clipRate }

    // Bug reports and What's new (BugKit; BugReport.swift)
    var showBugReport = false
    var bugNote = ""
    var bugSaved: String?
    var showWhatsNew = false
    /// Story 016: the key sheet (?).
    var showKeys = false
    /// The iPhone's and iPad's About sheet: the iPad's keyboard commands stay quiet behind it.
    var showAbout = false
    /// The folder of the sample just saved (Sample.swift), shown for a few seconds.
    var sampleSaved: String?
    /// Stories 006, 013: a report or a sample that did not save, with what explains it; until the next one saves.
    var saveError: String?
    /// Story 006: the `saveError` that says the sheet has the note back; discarding the note clears that line only.
    var lostReportError: String?
    /// Story 013: the last sample saved this session, kept for Share and Reveal after the notice fades.
    var lastSample: URL?
    /// Stories 017/018 (Mac): the capture set being taken, what it is doing, and the folder of the last one saved.
    var captureRun: CaptureRun?
    var captureSaved: String?
    var captureTask: Task<Void, Never>?
    /// The capture picker (M), while it is up: which mics, at once or in turn, how long.
    var capturePlan: CapturePlan?
    /// Story 019 (Mac): the capture set open for comparison, its folder name, the row playing and the one before.
    var comparison: Comparison? {
        didSet {
            selecting = nil
            refreshLanes()
        }
    }
    var comparisonName: String?
    /// Where the open set was loaded from (⌘O can open one outside `captures/`), for Reveal.
    var comparisonFolder: URL?
    var playingRow: Int? {
        // The zoom is a live replay's or a row's.
        didSet { if (oldValue == nil) != (playingRow == nil) { refreshLanes() } }
    }
    var previousRow: Int?
    var comparisonError: String?

    let capture = Capture(monitorSignal: true)
    let player = Player()
    private var analyzer = SpectrumAnalyzer(size: scopeSize, sampleRate: 48_000)
    private var pitch = PitchDetector(size: scopeSize, sampleRate: 48_000)
    private var gram = Spectrogram(width: 300, height: 256)
    private var floor = NoiseFloor()
    private var rawClip: [Float] = []
    /// The clip in the player: `rawClip`, processed or not.
    private var heardClip: [Float] = []
    /// How the clip in the player was processed; behind `heard` while the wanted clip is computed.
    private var loaded: Processing?
    private var clipRate: Double = 48_000
    private var processed: [Processing: [Float]] = [:]
    private var timer: Timer?
    private var lastLevelLog = Date.distantPast
    private var micControl = MicController(micName: Launch.micName)
    /// `micControl`'s one pending retry.
    private var pendingRetry: DispatchWorkItem?
    private var processGeneration = 0

    init() {
        // BugKit's crash capture, first: a signal or uncaught exception writes a file in `<root>/crashes/`,
        // announced once at the next launch as `crash_report` (the listener files it).
        let crashes = SessionLog.root.appendingPathComponent("crashes", isDirectory: true)
        CrashReports.shared.install(folder: crashes, logger: SessionLog.shared.bugLogger)
        SessionLog.shared.event(
            "launch", ["commit": Self.buildCommit, "args": Array(CommandLine.arguments.dropFirst())])
        SessionLog.shared.prune()
        let d = UserDefaults.standard
        processing = Processing(
            noiseReduction: d.object(forKey: Key.noiseReduction) as? Bool ?? true,
            voiceBoost: d.object(forKey: Key.voiceBoost) as? Bool ?? true)
    }

    /// Once: `onAppear` can run again (an iPad's second window), which would add a second mic listener and timer.
    func start() {
        guard timer == nil else { return }
        capture.onFailure = { [weak self] in self?.captureFailed() }
        Mics.onChange { [weak self] in
            self?.micsChanged()
            self?.outputsChanged()
        }
        Mics.onRouteChange { [weak self] in self?.refreshInput() }
        outputsChanged()
        AVCaptureDevice.requestAccess(for: .audio) { granted in
            Task { @MainActor [weak self] in
                Log.mic.info("microphone access: \(granted ? "granted" : "denied", privacy: .public)")
                guard let self else { return }
                if granted {
                    self.micsChanged()
                } else {
                    #if os(macOS)
                    self.micControl.accessDenied(
                        "Microphone access denied — allow it in System Settings → Privacy & Security → Microphone.")
                    #else
                    self.micControl.accessDenied(
                        "Microphone access denied — allow it in Settings → Audio Debugger → Microphone.")
                    #endif
                }
            }
        }
        // In the common modes: in the default mode alone, the readings and playhead freeze while a finger drags.
        let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    // MARK: Mics

    /// The device list changed (or first load). The decisions are `MicController`'s; this carries them out.
    private func micsChanged() {
        let list = Mics.all()
        Log.mic.info(
            "mics: \(list.map { "\($0.name) (\($0.kind.rawValue))" }.joined(separator: ", "), privacy: .public)")
        SessionLog.shared.event("mics", ["names": list.map(\.name)])
        perform(
            micControl.devicesChanged(
                list, authorized: AVCaptureDevice.authorizationStatus(for: .audio) == .authorized,
                remembered: rememberedMic, now: Date()))
    }

    // MARK: Output (story 020)

    /// The device list changed (or first load): the remembered output is used if it is plugged in, else the default.
    private func outputsChanged() {
        let before = output.active
        output = OutputChoice(wanted: output.wanted, outputs: Mics.outputs())
        if output.active != before || output.missing { applyOutput() }
    }

    /// O: the system default, then each output in turn. Remembered.
    func nextOutput() {
        selectOutput(OutputChoice(wanted: output.wanted, outputs: Mics.outputs()).next().wanted)
    }

    /// Play replay on `uid` (nil: the system default), remembered across launches.
    func selectOutput(_ uid: String?) {
        output = OutputChoice(wanted: uid, outputs: Mics.outputs())
        UserDefaults.standard.set(uid, forKey: Key.output)
        SessionLog.shared.event("output", ["name": output.active?.name ?? "system default"])
        applyOutput()
    }

    private func applyOutput() {
        #if os(macOS)
        player.outputDevice = output.active.flatMap { Mics.deviceID(uid: $0.uid) }
        #endif
        let missing = output.missing ? " (chosen output not plugged in)" : ""
        Log.replay.info(
            "output: \(self.output.active?.name ?? "system default", privacy: .public)\(missing, privacy: .public)")
    }

    /// The user picked a mic: remember it, so it comes back by itself after being unplugged.
    func select(_ m: Mic) {
        UserDefaults.standard.set(m.uid, forKey: Key.mic)
        SessionLog.shared.event("select_mic", ["name": m.name])
        perform(micControl.select(m, now: Date()))
    }

    func select(index: Int) {
        guard mics.indices.contains(index) else { return }
        select(mics[index])
    }

    /// The running session failed (the device went away, a call took the mic).
    private func captureFailed() {
        perform(micControl.captureFailed(remembered: rememberedMic, now: Date(), devices: { Mics.all() }))
    }

    private var rememberedMic: String? { UserDefaults.standard.string(forKey: Key.mic) }

    /// Carries out `MicController`'s effects, in order, against `Capture`, the main queue and the logs.
    private func perform(_ effects: [MicController.Effect]) {
        for effect in effects {
            switch effect {
            case .open(let m, let generation):
                setOpened(nil)
                // Off the main thread; the result comes back on the main queue.
                capture.start(mic: m) { [weak self] result in
                    guard let self else { return }
                    switch result {
                    case .success(let rate):
                        perform(micControl.opened(generation: generation, rate: rate, now: Date()))
                    case .failure(let error):
                        perform(micControl.failedToOpen(generation: generation, error: "\(error)", now: Date()))
                    }
                }
            case .stop:
                capture.stop()
                setOpened(nil)
            case .scheduleRetry(let seconds):
                let item = DispatchWorkItem { [weak self] in
                    MainActor.assumeIsolated {
                        guard let self else { return }
                        self.pendingRetry = nil
                        self.perform(
                            self.micControl.retryFired(
                                remembered: self.rememberedMic, now: Date(), devices: { Mics.all() }))
                    }
                }
                pendingRetry = item
                DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: item)
            case .cancelRetry:
                pendingRetry?.cancel()
                pendingRetry = nil
            case .didOpen(let m, let rate, let ms):
                analyzer = SpectrumAnalyzer(size: scopeSize, sampleRate: rate)
                pitch = PitchDetector(size: scopeSize, sampleRate: Float(rate))
                frequencies = analyzer.frequencies
                resetReadings()
                Log.mic.info(
                    "opened \(m.name, privacy: .public) (\(m.uid, privacy: .public)) at \(rate, privacy: .public) Hz in \(ms, privacy: .public) ms"
                )
                SessionLog.shared.event("mic_open", ["name": m.name, "uid": m.uid, "rate": rate, "ms": ms])
                setOpened((m, rate))
            case .didFail(let m, let error, let ms):
                setOpened(nil)
                SessionLog.shared.event("mic_error", ["name": m.name, "error": error, "ms": ms])
                Log.mic.error("could not open \(m.name, privacy: .public): \(error, privacy: .public)")
            case .failedWhileOpening:
                Log.mic.info("capture failed while another mic opens; that open goes on")
            case .failedTooSoon(let wait):
                setOpened(nil)
                Log.mic.error("capture failed within 2 s of a reopen; retrying in \(wait, privacy: .public) s")
            case .reopening:
                Log.mic.info("capture failed; reopening the mic")
            }
        }
    }

    private func setOpened(_ o: (mic: Mic, rate: Double)?) {
        opened = o
        if o == nil { floor = NoiseFloor() }
        silenceLine = MicSignalLine()
        silenceError = nil
        refreshInput()
    }

    /// Story 024's red line; ad-8fq: formatted and published only while on screen, and only when its text changes.
    private var silenceLine = MicSignalLine()

    private func showSilence(_ reading: MicSignalReading?) {
        if silenceLine.update(opened == nil ? nil : reading, onScreen: onScreen) { silenceError = silenceLine.text }
    }

    /// The line under the mic bar from the open mic and the route as it stands; logged when its text changes.
    private func refreshInput() {
        let next = opened.map { o in
            let route = Mics.input(for: o.mic)
            if let route { capture.updateSignalInput(for: o.mic.uid, name: route.name, uid: route.uid) }
            showSilence(capture.signalReading())
            return InputFormat(
                name: route?.name ?? o.mic.name, rate: o.rate, callMode: route?.callMode ?? o.mic.isBluetooth)
        }
        guard next != input else { return }
        input = next
        let text = next?.text ?? InputFormat.noneText
        SessionLog.shared.event(
            "input_format",
            [
                "text": text, "name": next?.name as Any, "rate": next?.rate as Any,
                "call_mode": next?.callMode as Any,
            ])
        Log.mic.info("\(text, privacy: .public)")
    }

    func resetReadings() {
        gram.clear()
        floor = NoiseFloor()
        heldPeakDB = -120
        spectrumPeak = []
        capture.resetClips()
    }

    // MARK: Live readings

    /// False while iOS has the app in the background: capture carries on into the replay ring, but nothing is on screen
    /// to draw, so the 30 Hz readings (an FFT and a spectrogram image each) are skipped.
    var onScreen = true

    private func tick() {
        // Read every tick, on screen or not: a stall is found only by polling, and the read logs it (ad-8fq).
        showSilence(capture.signalReading())
        guard onScreen else { return }
        let snap = capture.snapshot()
        let window = snap.scope
        let liveSamples = opened == nil ? 0 : snap.scopeSamples
        waveform = Array(window.suffix(2048))
        let recent = window.suffix(min(2048, liveSamples))
        rmsDB = decibels(rms(recent))
        peakDB = decibels(peak(recent))
        heldPeakDB = max(heldPeakDB - 0.3, peakDB)
        // Not until the scope window is real audio: its zero padding is not the room.
        if liveSamples == scopeSize { floor.update(rmsDB: rmsDB) }
        clips = snap.clips

        let db = analyzer.decibelSpectrum(window)
        spectrum = db
        spectrumPeak = spectrumPeak.count == db.count ? zip(spectrumPeak, db).map { max($0 - 0.2, $1) } : db
        let freqs = analyzer.frequencies  // not `frequencies`: empty until a mic opens (the permission prompt)
        if let k = db.indices.max(by: { db[$0] < db[$1] }), freqs.indices.contains(k) { dominantHz = freqs[k] }
        pitchHz = pitch.pitch(window)

        let binHz = Float(analyzer.sampleRate) / Float(scopeSize)
        gram.push(spectrogramColumn(db, binHz: binHz))  // 0–8 kHz whatever the rate: black above Nyquist
        spectrogram = makeImage(gram)

        let t = player.transport
        position = t.position
        playing = t.playing

        if Date().timeIntervalSince(lastLevelLog) >= 1 {
            lastLevelLog = Date()
            let rmsReading = liveSamples > 0 ? rmsDB : nil
            let peakReading = liveSamples > 0 ? peakDB : nil
            let levels = self.levels
            SessionLog.shared.event(
                "level",
                [
                    "mic": mic?.name as Any, "rms": rmsReading as Any, "peak": peakReading as Any,
                    "floor": levels?.floorDB as Any,
                    "speech": levels?.speechDB as Any, "separation": levels?.separationDB as Any,
                    "pitch": pitchHz, "clips": clips, "captured": snap.captured,
                ])
            Log.level.info(
                "\(self.mic?.name ?? "-", privacy: .public) rms \(dbReading(rmsReading), privacy: .public) peak \(dbReading(peakReading), privacy: .public) floor \(dbReading(levels?.floorDB), privacy: .public) speech \(dbReading(levels?.speechDB), privacy: .public) separation \(dbReading(levels?.separationDB), privacy: .public) pitch \(noteName(self.pitchHz), privacy: .public) clips \(self.clips, privacy: .public) captured \(snap.captured, privacy: .public)"
            )
        }
    }

    private func makeImage(_ g: Spectrogram) -> CGImage? {
        let data = g.pixels.withUnsafeBufferPointer { Data(buffer: $0) }
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        return CGImage(
            width: g.width, height: g.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: g.width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: provider,
            decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    // MARK: Replay

    /// Open replay on the last `seconds` of the mic, processed as the toggles say, and play it.
    func replay(seconds: Int) {
        let (clip, rate) = capture.last(seconds: seconds)
        guard !clip.isEmpty else {
            Log.replay.info("replay \(seconds, privacy: .public)s: nothing captured yet")
            return
        }
        rawClip = clip
        clipRate = rate
        processed = [:]
        replayLength = clip.count
        replayOpen = true
        playingRow = nil
        setZoom(nil)
        SessionLog.shared.event(
            "replay",
            [
                "asked": seconds, "seconds": Double(clip.count) / clipRate, "peak": decibels(peak(clip[...])),
                "rms": decibels(rms(clip[...])), "processing": processing.label, "amplify_db": amplifyDB,
            ])
        Log.replay.info(
            "replay \(seconds, privacy: .public)s: \(Double(clip.count) / self.clipRate, format: .fixed(precision: 1), privacy: .public)s captured, peak \(decibels(peak(clip[...])), format: .fixed(precision: 1), privacy: .public) dB, rms \(decibels(rms(clip[...])), format: .fixed(precision: 1), privacy: .public) dB"
        )
        // Start playing the plain (normalized) clip at once, so the transport is set the moment replay is asked
        // for; the processed clip swaps in keeping the place, and any pause or seek made meanwhile.
        let plain = normalizePeak(clip)
        let asIs = Processing(noiseReduction: false, voiceBoost: false)
        processed[asIs] = plain
        load(plain, asIs, keepPlace: false)
        applyProcessing()
    }

    /// The row being heard, or that Space would play; nil in a live replay, even beside an open set.
    var replayRow: Comparison.Row? {
        guard let c = comparison, let n = playingRow, c.rows.indices.contains(n) else { return nil }
        return c.rows[n]
    }

    /// N, B and the panel's switches set `listening` rather than `processing`: a set is open and no live replay is.
    var rowReplay: Bool { comparison != nil && (playingRow != nil || !replayOpen) }

    /// What the replay plays now: the toggles, or for a capture set's row `listening`.
    var heard: Processing {
        guard rowReplay else { return processing }
        return Processing(
            noiseReduction: listening.noiseReduction,
            voiceBoost: listening.boosts(replayRow?.reading, automatic: boostsQuietRows))
    }

    /// Why voice boost came on by itself for this row, for the screen.
    var boostReason: String? {
        rowReplay ? listening.reason(replayRow?.reading, automatic: boostsQuietRows) : nil
    }

    private var boostsQuietRows: Bool { comparison?.kind == .captureSet }

    func setNoiseReduction(_ on: Bool) {
        if rowReplay { listening.noiseReduction = on } else { processing.noiseReduction = on }
    }

    func setVoiceBoost(_ on: Bool) {
        if rowReplay {
            listening.setVoiceBoost(on)
        } else {
            if on { liveAmplifyDB = 0 }  // first, so a clip swapped in by the toggle gets the new gain
            processing.voiceBoost = on
            applyGain()
        }
        SessionLog.shared.event("voice_boost", ["on": on, "row": playingRow.map { $0 + 1 } as Any])
    }

    /// Story 029: the gain chosen for the replay, in place of voice boost. Mac only.
    var amplifyDB: Double {
        #if os(macOS)
        return rowReplay ? listening.amplifyDB : liveAmplifyDB
        #else
        return 0
        #endif
    }

    /// Changes the gain while it plays. With another clip on its way the gain waits for it (`load` sets both), so a
    /// boosted clip is never amplified.
    private func applyGain() {
        guard loaded == heard else { return }
        heardGain = Amplify.gain(amplifyDB)
        player.setGain(heardGain)
    }

    #if os(macOS)
    /// The slider, ↑ and ↓: applied while it plays. Turns voice boost off, so the two never stack.
    func setAmplify(_ db: Double) {
        let db = Amplify.clamp(db)
        guard db != amplifyDB else { return }
        if rowReplay {
            listening.setAmplify(db)
        } else {
            liveAmplifyDB = db
            processing.voiceBoost = false
            applyGain()
        }
        SessionLog.shared.event("amplify", ["db": db, "row": playingRow.map { $0 + 1 } as Any])
    }
    #endif

    /// Put the clip for the current toggles into the player, keeping the place, computing it off the main thread the
    /// first time. A capture set's row is never normalized, so the mics' levels stay comparable without the boost.
    private func applyProcessing() {
        guard replayOpen else { return }
        let want = heard
        guard want != loaded else { return }
        if let ready = processed[want] {
            load(ready, want, keepPlace: true)
            return
        }
        let normalizes = !rowReplay
        processGeneration += 1
        let generation = processGeneration
        let raw = rawClip, rate = Float(clipRate)
        processingBusy = true
        Task.detached(priority: .userInitiated) {
            let started = Date()
            var y = raw
            if want.noiseReduction { y = denoise(y) }
            if want.voiceBoost {
                y = voiceBoost(y, sampleRate: rate)
            } else if normalizes {
                y = normalizePeak(y)
            }
            let ms = Date().timeIntervalSince(started) * 1000
            let out = y
            await MainActor.run { [weak self] in
                guard let self, generation == self.processGeneration else { return }
                self.processed[want] = out
                self.processingBusy = false
                SessionLog.shared.event(
                    "processed",
                    [
                        "processing": want.label, "ms": ms, "rms": decibels(rms(out[...])),
                        "peak": decibels(peak(out[...])),
                    ])
                Log.replay.info(
                    "processed \(want.label.isEmpty ? "normalized" : want.label, privacy: .public) in \(ms, format: .fixed(precision: 0), privacy: .public) ms: rms \(decibels(rms(out[...])), format: .fixed(precision: 1), privacy: .public) dB, peak \(decibels(peak(out[...])), format: .fixed(precision: 1), privacy: .public) dB"
                )
                if self.heard == want { self.load(out, want, keepPlace: true) }
            }
        }
    }

    private func load(_ clip: [Float], _ how: Processing, keepPlace: Bool, start: Int = 0) {
        loaded = how
        heardGain = Amplify.gain(amplifyDB)
        do {
            try player.load(
                clip, gain: heardGain, sampleRate: clipRate, keepPlace: keepPlace, bounds: replayBounds, start: start)
            if !keepPlace { player.play() }
            heardClip = clip
            refreshEnvelope()
        } catch {
            Log.replay.error("playback failed: \(String(describing: error), privacy: .public)")
        }
    }

    func togglePlay() {
        guard replayOpen else { return replay(seconds: replaySeconds) }
        player.togglePlay()
        let action = player.transport.playing ? "play" : "pause"
        SessionLog.shared.event(action, ["at": seconds(player.transport.position)])
        Log.replay.info(
            "\(action, privacy: .public) at \(self.seconds(self.player.transport.position), format: .fixed(precision: 2), privacy: .public)s"
        )
    }

    func restart() {
        guard replayOpen else { return }
        player.restart()
        SessionLog.shared.event("restart")
        Log.replay.info("replay from the start")
    }

    func seek(to sample: Int) {
        guard replayOpen else { return }
        player.seek(to: sample)
        position = player.transport.position
    }

    func jump(seconds delta: Double) {
        guard replayOpen else { return }
        seek(to: player.transport.position + Int(delta * clipRate))
        SessionLog.shared.event("jump", ["by": delta, "to": seconds(position)])
        Log.replay.info(
            "jump \(delta, privacy: .public)s to \(self.seconds(self.position), format: .fixed(precision: 2), privacy: .public)s"
        )
    }

    func closeReplay() {
        guard replayOpen else { return }
        player.close()
        replayOpen = false
        processGeneration += 1
        processingBusy = false
        setZoom(nil)
        selecting = nil
        SessionLog.shared.event("replay_closed")
        Log.replay.info("replay closed")
    }

    func seconds(_ samples: Int) -> Double { Double(samples) / clipRate }

    // MARK: Zoom (story 028)

    /// Where the replay clip starts on the timeline `zoom` is on.
    private var replayOffset: Double { replayRow?.offset ?? 0 }

    /// The samples of the clip on screen and played: all of them, or the zoomed stretch.
    var replayBounds: Range<Int> {
        zoom?.samples(offset: replayOffset, rate: clipRate, count: replayLength) ?? 0..<replayLength
    }

    /// What the replay's waveform shows, on that timeline.
    var replayWindow: TimeWindow {
        let b = replayBounds
        return TimeWindow(start: replayOffset + seconds(b.lowerBound), end: replayOffset + seconds(b.upperBound))
    }

    /// Changes the zoom alone; the callers bound the player.
    func setZoom(_ window: TimeWindow?) {
        guard zoom != window else { return }
        zoom = window
        refreshLanes()
        SessionLog.shared.event("zoom", ["from": window?.start as Any, "to": window?.end as Any])
    }

    /// Zoom the open replay into `window` and play that stretch from its start.
    func zoomReplay(to window: TimeWindow) {
        guard replayOpen, window.samples(offset: replayOffset, rate: clipRate, count: replayLength) != nil else {
            return
        }
        setZoom(window)
        player.setBounds(replayBounds)
        restart()
        refreshEnvelope()
    }

    /// Z or Esc: the whole recording again; playback carries on from where it is.
    func zoomOut() {
        guard zoom != nil else { return }
        setZoom(nil)
        player.setBounds(nil)
        refreshEnvelope()
    }

    /// A plain click at `time` on the timeline.
    func seek(toTime time: Double) { seek(to: Int(((time - replayOffset) * clipRate).rounded())) }

    private func refreshEnvelope() {
        let b = replayBounds.clamped(to: 0..<heardClip.count)
        envelope = AudioCore.envelope(Array(heardClip[b]), buckets: 1200).map {
            EnvelopeColumn(low: $0.min, high: $0.max)
        }
    }

    private func refreshLanes() {
        lanes = comparison?.rows.map { $0.lane(in: rowReplay ? zoom : nil) } ?? []
    }

    /// Story 019: play row `n` from its sample `start` (nil: the start of the zoomed stretch, else of the row),
    /// heard as `listening` says. It starts as recorded; a boosted or cleaned clip swaps in, keeping the place.
    func play(row n: Int, at start: Int?) {
        guard let c = comparison, c.rows.indices.contains(n), !c.rows[n].samples.isEmpty else { return }
        let clip = c.rows[n].samples, rate = c.rows[n].rate
        playingRow = n
        processGeneration += 1
        processingBusy = false
        rawClip = clip
        clipRate = rate
        let asIs = Processing(noiseReduction: false, voiceBoost: false)
        processed = [asIs: clip]
        replayLength = clip.count
        replayOpen = true
        if zoom?.samples(offset: replayOffset, rate: rate, count: clip.count) == nil { setZoom(nil) }
        load(clip, asIs, keepPlace: false, start: start ?? replayBounds.lowerBound)
        position = player.transport.position
        applyProcessing()
    }
}
