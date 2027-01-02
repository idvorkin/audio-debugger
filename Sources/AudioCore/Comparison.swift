import Foundation

/// Story 019: a capture set loaded for comparison, from its files alone: each stream's samples, its score (`MicScore`,
/// recomputed from the WAV, so an old set scores as a new one), its long-term spectrum and bandwidth, ranked best to
/// worst. Spec: docs/specs/2026-11-26-compare-mics.md. Story 022 shows Wispr Flow's recent dictations the same way
/// (`WisprFlow`), newest first instead of ranked.
public struct Comparison: Sendable {
    /// What the rows are: one capture set's mics, ranked best first, or separate dictations, newest first.
    public enum Kind: Sendable {
        case captureSet, dictations
    }

    public struct Row: Sendable {
        public let stream: CaptureSet.Stream
        public let samples: [Float]
        public let rate: Double
        public let reading: MicScore.Reading?
        /// The long-term average spectrum, log-spaced from 40 Hz to the mic's Nyquist: (Hz, dBFS).
        public let spectrum: [SpectrumPoint]
        /// Why the stream has no audio: the manifest's error, or the WAV failing to load.
        public let problem: String?
        /// A dictation's transcript (story 022). Shown, not logged: its name finds it in Wispr Flow.
        public let text: String?
        /// The mic a dictation was made with, when Wispr Flow says; a capture set's row is named by its mic.
        public let mic: String?
        /// 600 min/max buckets of the samples, and their peak: worked out once, for drawing.
        public let envelope: [(min: Float, max: Float)]
        public let peak: Float

        public init(
            stream: CaptureSet.Stream, samples: [Float], rate: Double, reading: MicScore.Reading?,
            spectrum: [SpectrumPoint], problem: String?, text: String? = nil, mic: String? = nil
        ) {
            self.stream = stream
            self.samples = samples
            self.rate = rate
            self.reading = reading
            self.spectrum = spectrum
            self.problem = problem
            self.text = text
            self.mic = mic
            envelope = AudioCore.envelope(samples, buckets: 600)
            peak = AudioCore.peak(samples[...])
        }

        /// A row with audio: scored (`MicScore`) and its long-term spectrum worked out.
        public static func measured(
            _ stream: CaptureSet.Stream, samples: [Float], rate: Double, text: String? = nil, mic: String? = nil
        ) -> Row {
            Row(
                stream: stream, samples: samples, rate: rate, reading: MicScore.measure(samples, sampleRate: rate),
                spectrum: averageSpectrum(samples, rate: rate), problem: nil, text: text, mic: mic)
        }

        public var seconds: Double { rate > 0 ? Double(samples.count) / rate : 0 }
        public var offset: Double { stream.offset ?? 0 }

        /// What a waveform lane draws: the part of the row inside `window` (nil: all of it), its place on the timeline,
        /// and its envelope; nil when the row has nothing there.
        public func lane(in window: TimeWindow?) -> Lane? {
            guard let window else {
                return samples.isEmpty
                    ? nil : Lane(window: TimeWindow(start: offset, end: offset + seconds), envelope: envelope)
            }
            guard let r = window.samples(offset: offset, rate: rate, count: samples.count) else { return nil }
            return Lane(
                window: TimeWindow(
                    start: offset + Double(r.lowerBound) / rate, end: offset + Double(r.upperBound) / rate),
                envelope: AudioCore.envelope(Array(samples[r]), buckets: 600))
        }
        /// The highest frequency the rate can carry; under 8 kHz a voice loses its consonants (story 015's mark).
        public var nyquist: Double? { stream.rate.map { $0 / 2 } }
    }

    public struct Lane: Sendable {
        public let window: TimeWindow
        public let envelope: [(min: Float, max: Float)]
    }

    public struct SpectrumPoint: Sendable, Equatable {
        public let hz: Float
        public let db: Float
    }

    public let set: CaptureSet
    public let kind: Kind
    /// A capture set: best first, rows without audio last. Dictations: in the order given (newest first).
    public let rows: [Row]

    /// The set's span: from the earliest start to the latest end.
    public var span: Double { rows.map { $0.offset + $0.seconds }.max() ?? 0 }

    public init(set: CaptureSet, rows: [Row], kind: Kind = .captureSet) {
        self.set = set
        self.kind = kind
        guard kind == .captureSet else {
            self.rows = rows
            return
        }
        let scores = Dictionary(
            uniqueKeysWithValues: rows.compactMap { r in r.reading.map { (r.stream.index, $0.score) } })
        let order = CaptureSet.ranked(rows.map(\.stream), scores: scores).map(\.index)
        self.rows = order.compactMap { index in rows.first { $0.stream.index == index } }
    }

    /// Each row for the log: its name, score and length.
    public var logRows: [String] {
        rows.map { r in
            "\(r.stream.name) \(r.reading.map { "\($0.score)" } ?? "—") \(String(format: "%.1f", r.seconds))s"
        }
    }

    /// The name of the dictation in row `n` (0-based), for the log and a bug report (story 022); nil in a capture set.
    public func dictation(_ n: Int?) -> String? {
        guard kind == .dictations, let n, rows.indices.contains(n) else { return nil }
        return rows[n].stream.name
    }

    /// Reads `manifest.json` and every stream's WAV in `folder`.
    public static func load(_ folder: URL) throws -> Comparison {
        let set = try CaptureSet.decode(Data(contentsOf: folder.appendingPathComponent("manifest.json")))
        let rows = set.streams.map { stream -> Row in
            guard stream.error == nil, let file = stream.file else {
                return Row(
                    stream: stream, samples: [], rate: 0, reading: nil, spectrum: [],
                    problem: stream.error ?? "no file")
            }
            do {
                let wav = try WAV.decode(Data(contentsOf: folder.appendingPathComponent(file)))
                return Row.measured(stream, samples: wav.samples, rate: wav.rate)
            } catch {
                return Row(
                    stream: stream, samples: [], rate: 0, reading: nil, spectrum: [],
                    problem: "\(file): \(error)")
            }
        }
        return Comparison(set: set, rows: rows)
    }

    /// A/B: the place in `to` that was heard at `seconds` into `from`, on the set's shared timeline (each stream has
    /// its own rate and start), clamped to `to`'s length.
    public static func position(_ seconds: Double, from: Row, to: Row) -> Double {
        min(max(0, seconds + from.offset - to.offset), to.seconds)
    }

    /// The sample to start `to` at when switching from `from`, which `transport` is playing: the same moment, or nil
    /// (the start of what is being played) when `from` has reached its end.
    public static func start(switching transport: Transport, from: Row, to: Row) -> Int? {
        guard !transport.atEnd else { return nil }
        return Int((position(Double(transport.position) / from.rate, from: from, to: to) * to.rate).rounded())
    }

    /// The row whose spectrum line is nearest a click at (`hz`, `db`), within `reach` dB; nil when none is that near.
    public func row(nearHz hz: Float, db: Float, reach: Float = 10) -> Int? {
        let gaps = rows.enumerated().compactMap { i, row -> (row: Int, gap: Float)? in
            guard let last = row.spectrum.last, hz <= last.hz,
                let p = row.spectrum.min(by: { abs(log(hz / $0.hz)) < abs(log(hz / $1.hz)) })
            else { return nil }
            return (i, abs(p.db - db))
        }
        return gaps.min { $0.gap < $1.gap }.flatMap { $0.gap <= reach ? $0.row : nil }
    }

    /// Power-averaged Hann spectra of 4096-sample frames, reduced to `points` log-spaced bands (each the band's mean
    /// power) from 40 Hz to Nyquist.
    public static func averageSpectrum(_ x: [Float], rate: Double, points: Int = 160) -> [SpectrumPoint] {
        let size = 4096
        guard x.count >= size, rate > 0 else { return [] }
        let analyzer = SpectrumAnalyzer(size: size, sampleRate: rate)
        var power = [Double](repeating: 0, count: size / 2 - 1)
        var frames = 0
        var start = 0
        while start + size <= x.count {
            let db = analyzer.decibelSpectrum(Array(x[start..<(start + size)]))
            for (k, d) in db.enumerated() { power[k] += pow(10, Double(d) / 10) }
            frames += 1
            start += size
        }
        let freqs = analyzer.frequencies
        let lo = log10(40.0), hi = log10(rate / 2)
        var out: [SpectrumPoint] = []
        for p in 0..<points {
            let a = pow(10, lo + (hi - lo) * Double(p) / Double(points))
            let b = pow(10, lo + (hi - lo) * Double(p + 1) / Double(points))
            var sum = 0.0, n = 0
            for (k, f) in freqs.enumerated() where Double(f) >= a && Double(f) < b {
                sum += power[k]
                n += 1
            }
            guard n > 0 else { continue }
            let mean = sum / Double(n) / Double(frames)
            out.append(SpectrumPoint(hz: Float((a * b).squareRoot()), db: Float(10 * log10(max(mean, 1e-20)))))
        }
        return out
    }
}
