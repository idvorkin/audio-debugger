import AudioCore
import Foundation
import os

let replaySeconds = 20
let scopeSize = 4096

/// The mic side: a `MicSource` (each platform's: Mac/MicSource+Mac.swift, iOS/MicSource+iOS.swift) on one mic,
/// delivering mono float32 at the device's own rate into the 20 s replay ring and the scope window. The main thread
/// reads snapshots under the same lock.
///
/// Opening and closing run on a queue of their own, never the main thread: a Bluetooth mic's route takes seconds to
/// come up (1.8 s for a car's hands-free mic, a hang on the phone: ad-pdv). Requests run in order, so the last wins.
final class Capture: @unchecked Sendable {
    private struct Buffers {
        var replay: MicReplay
        var scope = RingBuffer(capacity: scopeSize)
        var clips = 0
        /// False once stopped, so a buffer still in flight on the capture queue is dropped.
        var running = true
        /// When the newest buffer came in (`systemUptime`, seconds): a capture set lines its streams up by it.
        var newest: TimeInterval = 0
        var diagnostic: Diagnostic?
    }

    private struct Diagnostic {
        let sourceToken: Int
        let requestedUID: String
        let rate: Double
        var name: String
        var uid: String
        var watch: MicSignalWatch

        mutating func receive(_ samples: UnsafeBufferPointer<Float>, at now: TimeInterval) {
            let changes = watch.receive(samples, at: now)
            for change in changes { log(change) }
        }

        /// `clock` is the time and the newest buffer's stamp, read together (ad-5ty): one from this source that is
        /// still waiting for the ring lock counts as arrived (ad-qmj).
        mutating func check(_ clock: Clock) {
            let arrived = clock.arrival.sourceToken == sourceToken ? clock.arrival.at : -.infinity
            if let change = watch.check(at: clock.now, arrived: arrived) { log(change) }
        }

        func message(for signal: MicSignal) -> String? {
            signal.message(mic: name, uid: uid, rate: rate)
        }

        private func log(_ change: MicSignalWatch.Change) {
            var fields: [String: Any] = ["name": name, "uid": uid, "rate": rate]
            if let lasted = change.lasted { fields["lasted"] = (lasted * 10).rounded() / 10 }
            let line = message(for: change.to)
            if let line { fields["message"] = line }
            SessionLog.shared.event(change.to.event, fields)
            if let line {
                Log.mic.error("\(line, privacy: .public)")
            } else {
                Log.mic.info(
                    "\(name, privacy: .public): sound back after \(change.lasted ?? 0, format: .fixed(precision: 1), privacy: .public) s"
                )
            }
        }
    }

    private let queue = DispatchQueue(label: "mic-open", qos: .userInitiated)
    private var source: MicSource?  // on `queue` only
    /// The open source's number, on `queue` only: a failure from a source since closed is dropped.
    private var current = 0
    private let buffers: OSAllocatedUnfairLock<Buffers>

    /// When the newest buffer came in and from which source: the one timestamp a buffer gets (ad-qmj).
    private struct Arrival {
        var sourceToken = -1
        var at: TimeInterval = -.infinity
    }

    /// Written on arrival, before `buffers` is taken, so a check holding `buffers` sees a buffer waiting for it.
    /// Taken inside `buffers`, never the other way round.
    private let arrival = OSAllocatedUnfairLock(initialState: Arrival())

    /// The time and the newest arrival, read in one hold of `arrival` (ad-5ty): every arrival published before `now`
    /// is in it, and none after.
    private struct Clock {
        let now: TimeInterval
        let arrival: Arrival
    }

    private func clock() -> Clock {
        arrival.withLock { Clock(now: ProcessInfo.processInfo.systemUptime, arrival: $0) }
    }
    private let monitorSignal: Bool
    /// Called on the main queue when the source fails at runtime (the device went away, an interruption ended).
    var onFailure: (() -> Void)?

    /// `seconds`: how much the ring holds (a capture set's take can run longer than the live replay).
    init(monitorSignal: Bool = false, seconds: Int = replaySeconds) {
        self.monitorSignal = monitorSignal
        buffers = OSAllocatedUnfairLock(initialState: Buffers(replay: MicReplay(seconds: seconds)))
    }

    /// Closes the open mic and opens `mic`; `done` gets the mic's rate, or why it would not open, on the main queue.
    func start(mic: Mic, done: @escaping @MainActor (Result<Double, Error>) -> Void) {
        queue.async { [self] in
            let result = Result { try open(mic) }
            DispatchQueue.main.async { MainActor.assumeIsolated { done(result) } }
        }
    }

    func stop() { queue.async { [self] in close() } }

    private func open(_ mic: Mic) throws -> Double {
        close()
        let token = current
        let source = try MicSource(
            uid: mic.uid, deliver: { [weak self] samples in self?.ingest(samples, from: token) },
            onFailure: { [weak self] in self?.sourceFailed(token) })
        try source.start()
        // After the start, so a source that fails to start loses nothing. The same mic at the same rate carries on.
        let rate = source.sampleRate
        let route = monitorSignal ? Mics.input(for: mic) : nil
        buffers.withLock { b in
            if b.replay.open(uid: mic.uid, rate: rate) {
                b.running = true
                b.scope.reset()
            } else {
                b = Buffers(replay: b.replay)
            }
            if monitorSignal {
                // ad-abi: the baseline is read here, under `buffers`, so a buffer the source sent before this point
                // (and found stopped) is no newer than the baseline and never counts as waiting for intake.
                b.diagnostic = Diagnostic(
                    sourceToken: token, requestedUID: mic.uid, rate: rate, name: route?.name ?? mic.name,
                    uid: route?.uid ?? mic.uid,
                    watch: MicSignalWatch(rate: rate, openedAt: clock().now))
            }
        }
        self.source = source
        Log.mic.info("capture started: \(source.name, privacy: .public) at \(rate, privacy: .public) Hz")
        return rate
    }

    /// Through `queue`, so a failure posted while its open was finishing reaches the main queue after that open's
    /// `done`, and one from a source already closed or replaced never does.
    private func sourceFailed(_ token: Int) {
        queue.async { [self] in
            guard token == current, source != nil else { return }
            DispatchQueue.main.async { [self] in onFailure?() }
        }
    }

    private func close() {
        current += 1
        buffers.withLock {
            $0.diagnostic?.check(clock())
            $0.diagnostic = nil
        }
        source?.stop()
        source = nil
        // The live view must not keep analysing the last window as if it were live; the replay ring stays.
        buffers.withLock {
            $0.running = false
            $0.scope.reset()
        }
    }

    /// On the source's own thread.
    private func ingest(_ samples: UnsafeBufferPointer<Float>, from token: Int) {
        // The buffer's one timestamp (ad-qmj): taken on arrival, before the wait for `buffers`, and published in the
        // same hold of `arrival` (ad-5ty), so a check's clock never misses a stamp older than itself.
        let now =
            monitorSignal
            ? arrival.withLock {
                let now = ProcessInfo.processInfo.systemUptime
                $0 = Arrival(sourceToken: token, at: now)
                return now
            } : ProcessInfo.processInfo.systemUptime
        let clipped = samples.reduce(0) { $0 + (abs($1) >= 0.999 ? 1 : 0) }
        buffers.withLock {
            guard $0.running else { return }
            $0.replay.write(samples)
            $0.scope.write(samples)
            $0.clips += clipped
            $0.newest = now
            if $0.diagnostic?.sourceToken == token {
                $0.diagnostic?.receive(samples, at: now)
            }
        }
    }

    /// Stories 017/018: the newest `seconds` (up to what the ring holds), their rate, and when the newest buffer came in.
    func take(seconds: Double) -> (samples: [Float], rate: Double, end: TimeInterval) {
        buffers.withLock { ($0.replay.last(seconds: seconds), $0.replay.rate, $0.newest) }
    }

    /// `scopeSamples` counts samples in the current scope window before zero padding. `captured` counts samples
    /// written to the replay ring, which can carry over when a mic reopens.
    func snapshot() -> (scope: [Float], scopeSamples: Int, clips: Int, captured: Int) {
        buffers.withLock { b in
            let s = b.scope.last(scopeSize)
            return ([Float](repeating: 0, count: scopeSize - s.count) + s, s.count, b.clips, b.replay.total)
        }
    }

    /// The newest `seconds` of the ring and their rate, read together: another mic, or another rate, swaps both.
    func last(seconds: Int) -> (samples: [Float], rate: Double) {
        buffers.withLock { ($0.replay.last(seconds: Double(seconds)), $0.replay.rate) }
    }

    func resetClips() { buffers.withLock { $0.clips = 0 } }

    func updateSignalInput(for requestedUID: String, name: String, uid: String) {
        buffers.withLock { b in
            guard var diagnostic = b.diagnostic, diagnostic.requestedUID == requestedUID else { return }
            if diagnostic.uid != uid {
                // ad-6p7: one cutoff for both watches. A buffer stamped before it is the old input's (the new watch
                // rejects it); one stamped after it is the new input's (the old watch's last check ignores it).
                let cutoff = clock()
                diagnostic.check(cutoff)
                diagnostic.watch = MicSignalWatch(rate: diagnostic.rate, openedAt: cutoff.now)
            }
            diagnostic.name = name
            diagnostic.uid = uid
            b.diagnostic = diagnostic
        }
    }

    /// Story 024: what the open mic is delivering (sound, exact zeros, or no buffers) and which input it is. The check
    /// logs a change even off screen; the caller makes the line's text, and only while it is shown (ad-8fq).
    func signalReading() -> MicSignalReading? {
        buffers.withLock { b in
            b.diagnostic?.check(clock())
            guard let d = b.diagnostic else { return nil }
            return MicSignalReading(signal: d.watch.signal, mic: d.name, uid: d.uid, rate: d.rate)
        }
    }
}

enum CaptureError: Error, CustomStringConvertible {
    case noDevice, cannotAdd, noFormat

    var description: String {
        switch self {
        case .noDevice: "the mic is not available to capture (unplugged?)"
        case .cannotAdd: "the capture session refused the mic"
        case .noFormat: "no usable audio format"
        }
    }
}
