/// ad-j1k: when the replay's engine is (re)built and at what rate, apart from AVAudioEngine so it is host-tested.
///
/// The rate is the clip's, remembered the moment replay asks for it, before the engine is started: a start that
/// fails (a call still holds the audio session) leaves no engine but keeps that rate, so the next Play rebuilds at
/// it rather than staying silent or playing at an earlier clip's rate. A rate of 0 means closed: nothing brings a
/// closed replay back.
public struct ReplayEngine: Equatable, Sendable {
    public private(set) var rate: Double = 0

    public init() {}

    /// A clip at `sampleRate` is loaded. Remembers its rate; returns the rate to build the engine at, or nil when
    /// the engine is already running at it.
    public mutating func load(sampleRate: Double, running: Bool) -> Double? {
        let build = !running || rate != sampleRate
        rate = sampleRate
        return build ? sampleRate : nil
    }

    /// Play, pause or restart: the rate to rebuild a stopped engine at (an interruption stopped it, or its start
    /// failed); nil while it runs or once replay is closed.
    public func resume(running: Bool) -> Double? {
        running ? nil : rebuild
    }

    /// The rate to rebuild an open replay at when its output changes; nil once closed.
    public var rebuild: Double? { rate > 0 ? rate : nil }

    /// Closed on purpose: nothing rebuilds it until the next load.
    public mutating func close() { rate = 0 }
}
