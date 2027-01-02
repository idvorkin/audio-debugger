/// Story 028: the stretch of time a waveform shows, in seconds: on a capture set's shared timeline, or from a replay
/// clip's start. Dragging across a waveform picks a smaller one, which zooms the waveforms and bounds the playback.
public struct TimeWindow: Equatable, Sendable {
    /// Shorter than this is no selection: nothing to hear.
    public static let shortest = 0.05

    public let start: Double
    public let end: Double
    public var seconds: Double { end - start }

    public init(start: Double, end: Double) {
        self.start = start
        self.end = max(start, end)
    }

    /// The time at `fraction` of the width, clamped to the window.
    public func time(at fraction: Double) -> Double { start + min(1, max(0, fraction)) * seconds }

    /// Where `time` falls across the width; outside 0...1 when it is off screen.
    public func fraction(of time: Double) -> Double { seconds > 0 ? (time - start) / seconds : 0 }

    /// A drag between two fractions of the width, either way round; nil when it is shorter than `shortest`.
    public func selection(from a: Double, to b: Double) -> TimeWindow? {
        let w = TimeWindow(start: time(at: min(a, b)), end: time(at: max(a, b)))
        return w.seconds >= Self.shortest ? w : nil
    }

    /// The window's samples in a clip of `count` at `rate` that starts at `offset`; nil when it holds none of them.
    public func samples(offset: Double, rate: Double, count: Int) -> Range<Int>? {
        func index(_ t: Double) -> Int { Int(min(Double(count), max(0, ((t - offset) * rate).rounded()))) }
        let range = index(start)..<index(end)
        return range.isEmpty ? nil : range
    }
}
