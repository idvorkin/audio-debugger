import Foundation

// Story 024 (ad-a81): tell a mic that delivers nothing from a quiet room. A receiver with no transmitter keeps its USB
// audio interface up and streams samples that are exactly 0.0; a mic that went away stops sending buffers at all.
// A real mic's noise never lands on exactly zero for a second, however quiet the room.

/// The exact-zero samples at the end of the stream: counted on the capture thread, buffer by buffer.
public struct ZeroRun: Sendable, Equatable {
    /// Consecutive samples, ending with the newest, that are exactly zero.
    public private(set) var samples = 0

    public init() {}

    /// Scans back from the buffer's end, so a buffer with sound costs a few comparisons.
    public mutating func feed<C: BidirectionalCollection>(_ buffer: C) where C.Element == Float {
        if let last = buffer.lastIndex(where: { $0 != 0 }) {
            samples = buffer.distance(from: buffer.index(after: last), to: buffer.endIndex)
        } else {
            samples += buffer.count
        }
    }
}

/// What the open mic is delivering, judged once a reading from the zero run and the newest buffer's age.
public enum MicSignal: Equatable, Sendable {
    case sound
    /// Buffers arrive, every sample exactly zero, for this many seconds.
    case zeros(seconds: Double)
    /// No buffer for this many seconds.
    case stalled(seconds: Double)

    /// How long either lasts before it counts: a mic starting up can send a few zero buffers, and buffers come
    /// every 10–100 ms.
    public static let threshold: Double = 1

    /// `zeroSamples` at `rate` is the zero run; `sinceLastBuffer` is how long ago the newest buffer came, in seconds.
    public init(zeroSamples: Int, rate: Double, sinceLastBuffer: Double) {
        let zeros = rate > 0 ? Double(zeroSamples) / rate : 0
        if sinceLastBuffer >= Self.threshold {
            self = .stalled(seconds: sinceLastBuffer)
        } else if zeros >= Self.threshold {
            self = .zeros(seconds: zeros)
        } else {
            self = .sound
        }
    }

    /// The red line, selectable, naming the mic, how long, its rate and its device id; nil for sound.
    public func message(mic: String, uid: String, rate: Double) -> String? {
        switch self {
        case .sound:
            return nil
        case .zeros(let s):
            return "\(mic) is sending digital silence: exact zeros for \(wholeSeconds(s)) at \(kiloHertz(rate)) kHz,"
                + " not a quiet room. Check its transmitter, cable or hub, or compare the built-in mic. (\(uid))"
        case .stalled(let s):
            return "\(mic) has sent no audio for \(wholeSeconds(s)): no buffers are arriving. (\(uid))"
        }
    }

    /// The session-log name of a change into this state.
    public var event: String {
        switch self {
        case .sound: "mic_audio_back"
        case .zeros: "mic_zeros"
        case .stalled: "mic_stalled"
        }
    }

    func sameKind(as other: MicSignal) -> Bool {
        switch (self, other) {
        case (.sound, .sound), (.zeros, .zeros), (.stalled, .stalled): true
        default: false
        }
    }
}

/// Seconds as the line shows them: whole, counting up.
func wholeSeconds(_ s: Double) -> String { "\(Int(s)) s" }

/// Turns the readings into changes: one event when the mic goes silent or stalls, one when sound comes back, carrying
/// how long the trouble lasted. Readings in between change nothing.
public struct MicSignalWatch: Sendable {
    public private(set) var signal: MicSignal = .sound
    private let rate: Double
    private var newest: Double
    private var zeros = ZeroRun()
    /// ad-2vu: whether a sample that is not zero has arrived since the mic went silent or stalled. Until one does, a
    /// short zero run is still silence, so buffers that resume all zero are never logged as sound coming back.
    private var heardSinceTrouble = true

    public struct Change: Equatable, Sendable {
        public let to: MicSignal
        /// On a return to sound or a switch between zeros and stalled: how long the trouble before it lasted.
        public let lasted: Double?
    }

    public init(rate: Double, openedAt: Double) {
        self.rate = rate
        newest = openedAt
    }

    /// `arrived` is the newest buffer's arrival stamp, which may not be taken in yet (ad-qmj). One newer than the
    /// watch's baseline ends the gap before it, and the gap since it counts on: a buffer still waiting for intake is
    /// a few ms old, and one a second old was never taken in (ad-abi). One stamped after `now` came after this
    /// check's cutoff, from whatever the mic became next (an iOS route switch), and is not this watch's (ad-6p7).
    /// Only intake can change a stalled signal to silence or sound.
    public mutating func check(at now: Double, arrived: Double = -.infinity) -> Change? {
        let gap = arrived > newest && arrived <= now ? max(arrived - newest, now - arrived) : now - newest
        let next = MicSignal(zeroSamples: zeros.samples, rate: rate, sinceLastBuffer: gap)
        guard case .stalled = next else { return nil }
        zeros = ZeroRun()
        return update(next)
    }

    /// Ignores buffers stamped before the watch's current baseline, which starts at `openedAt`.
    public mutating func receive<C: BidirectionalCollection>(_ buffer: C, at now: Double) -> [Change]
    where C.Element == Float {
        guard now >= newest, !buffer.isEmpty else { return [] }
        var changes: [Change] = []
        if let change = check(at: now) { changes.append(change) }
        newest = now

        var remaining = buffer[...]
        while Double(zeros.samples + remaining.count) >= rate * MicSignal.threshold,
            let sound = remaining.firstIndex(where: { $0 != 0 })
        {
            zeros.feed(remaining[..<sound])
            if let change = judge(MicSignal(zeroSamples: zeros.samples, rate: rate, sinceLastBuffer: 0)) {
                changes.append(change)
            }
            zeros = ZeroRun()
            heardSinceTrouble = true
            if let change = update(.sound) { changes.append(change) }
            remaining = remaining[remaining.index(after: sound)...]
        }
        if remaining.contains(where: { $0 != 0 }) { heardSinceTrouble = true }
        zeros.feed(remaining)
        if let change = judge(MicSignal(zeroSamples: zeros.samples, rate: rate, sinceLastBuffer: 0)) {
            changes.append(change)
        }
        return changes
    }

    /// Sound only once a sample that is not zero has been heard since the trouble began; until then, silence counted
    /// from the run so far.
    private mutating func judge(_ reading: MicSignal) -> Change? {
        var next = reading
        if next == .sound, signal != .sound, !heardSinceTrouble {
            next = .zeros(seconds: rate > 0 ? Double(zeros.samples) / rate : 0)
        }
        return update(next)
    }

    private mutating func update(_ next: MicSignal) -> Change? {
        if next != .sound { heardSinceTrouble = false }
        defer { signal = next }
        if next.sameKind(as: signal) { return nil }
        return Change(to: next, lasted: signal.seconds)
    }
}

/// The open mic as the red line names it: what it is delivering, read from its watch, and which input it is.
public struct MicSignalReading: Equatable, Sendable {
    public let signal: MicSignal
    public let mic: String
    public let uid: String
    public let rate: Double

    public init(signal: MicSignal, mic: String, uid: String, rate: Double) {
        self.signal = signal
        self.mic = mic
        self.uid = uid
        self.rate = rate
    }

    public var message: String? { signal.message(mic: mic, uid: uid, rate: rate) }
}

/// ad-8fq: the red line under the mic bar, kept from the readings the 30 Hz timer takes.
public struct MicSignalLine: Sendable {
    public private(set) var text: String?

    public init() {}

    /// Takes the newest reading (nil: no mic open); true when `text` changed, so the screen has something new to
    /// draw. Off screen (the iPhone app in the background) the reading is neither formatted nor kept: the line is
    /// redrawn from the reading of the moment the app is back. `format` makes the line's text from a reading.
    public mutating func update(
        _ reading: MicSignalReading?, onScreen: Bool,
        format: (MicSignalReading) -> String? = { $0.message }
    ) -> Bool {
        guard onScreen else { return false }
        let next = reading.flatMap(format)
        guard next != text else { return false }
        text = next
        return true
    }
}

extension MicSignal {
    var seconds: Double? {
        switch self {
        case .sound: nil
        case .zeros(let s), .stalled(let s): s
        }
    }
}
