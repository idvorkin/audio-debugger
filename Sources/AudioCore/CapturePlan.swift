/// Story 021: what M is about to capture, chosen in the capture picker: which mics (a switch each), at once or in
/// turn, and for how long. Private Mic, every USB mic and the built-in one always start on; the rest start off unless
/// switched on last time, Bluetooth and Continuity with the reason (`risk`), since opening one changes something
/// outside the app. Those extras and the seconds (per mode) are remembered by the app and passed in.
public struct CapturePlan: Equatable, Sendable {
    public static let secondsRange: ClosedRange<Double> = 2...60  // under `TakeClock.limit`

    public let mics: [Mic]
    public private(set) var chosen: Set<String>
    public private(set) var mode: CaptureSet.Mode
    public private(set) var seconds: Double

    /// `extras`: the mics (UIDs) switched on last time beyond those that always start on. `seconds`: the seconds chosen
    /// last time in this mode, else the mode's default; clamped to `secondsRange`.
    public init(mics: [Mic], extras: Set<String> = [], mode: CaptureSet.Mode, seconds: Double? = nil) {
        self.mics = mics
        self.mode = mode
        self.seconds = Self.clamp(seconds ?? Self.defaultSeconds(mode))
        chosen = Set(mics.filter { Self.startsOn($0) || extras.contains($0.uid) }.map(\.uid))
    }

    public static func startsOn(_ mic: Mic) -> Bool {
        mic.uid == Mic.privateUID || mic.kind == .usb || mic.kind == .builtIn
    }

    /// The chosen mics that don't start on by themselves, to remember for next time.
    public var extras: [String] { selected.filter { !Self.startsOn($0) }.map(\.uid) }

    /// The chosen mics, in list order.
    public var selected: [Mic] { mics.filter { chosen.contains($0.uid) } }

    public func isOn(_ mic: Mic) -> Bool { chosen.contains(mic.uid) }

    /// 1–9: switch mic `index` (0-based) on or off.
    public mutating func toggle(_ index: Int) {
        guard mics.indices.contains(index) else { return }
        let uid = mics[index].uid
        if chosen.contains(uid) { chosen.remove(uid) } else { chosen.insert(uid) }
    }

    /// T: at once ⇄ in turn.
    public mutating func toggleMode() { mode = mode == .together ? .inTurn : .together }

    /// ← / →: a second shorter or longer, within `secondsRange`.
    public mutating func adjust(by delta: Double) { seconds = Self.clamp((seconds + delta).rounded()) }

    public mutating func setSeconds(_ value: Double) { seconds = Self.clamp(value.rounded()) }

    /// Why a mic starts off: opening it changes something outside the app.
    public static func risk(_ mic: Mic) -> String? {
        switch mic.kind {
        case .bluetooth: "opening it puts the headset in call mode: its music drops to phone quality"
        case .continuity: "opening it wakes the iPhone and takes its mic"
        default: nil
        }
    }

    public static func defaultSeconds(_ mode: CaptureSet.Mode) -> Double { mode == .together ? 30 : 6 }

    private static func clamp(_ s: Double) -> Double { min(max(s, secondsRange.lowerBound), secondsRange.upperBound) }
}
