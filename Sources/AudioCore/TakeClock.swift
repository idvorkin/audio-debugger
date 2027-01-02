/// Story 017: how long a capture set's take runs: the seconds planned in the picker, until stopped early, or, once told
/// to keep going, until stopped (at most `limit`).
public struct TakeClock: Equatable, Sendable {
    /// Each mic's capture ring holds this much, so a take never outgrows it.
    public static let limit = 120.0

    public let planned: Double
    public private(set) var keepsGoing = false
    public private(set) var stopped = false

    public init(planned: Double) { self.planned = min(planned, Self.limit) }

    public var target: Double { keepsGoing ? Self.limit : planned }

    public mutating func keepGoing() { keepsGoing = true }
    public mutating func stop() { stopped = true }

    public func isDone(at elapsed: Double) -> Bool { stopped || elapsed >= target }

    public func status(at elapsed: Double) -> String {
        keepsGoing
            ? "\(Int(elapsed)) s, until you stop it (\(Int(Self.limit)) s at most)"
            : "\(Int(elapsed)) of \(Int(planned)) s"
    }
}
