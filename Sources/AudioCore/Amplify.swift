import Foundation

/// Story 029: plain gain on the replay, in dB, with peaks rounded off instead of clipped. One sample in, one out, so the
/// render thread applies it live and the waveform is drawn through the same curve.
public enum Amplify {
    public static let range: ClosedRange<Double> = 0...30

    /// Under this nothing but the gain is applied; over it, the curve bends towards full scale and never passes it.
    static let knee: Float = 0.7

    public static func clamp(_ db: Double) -> Double { min(max(db.rounded(), range.lowerBound), range.upperBound) }

    /// The factor for `db`; 1 at 0 dB.
    public static func gain(_ db: Double) -> Float { Float(pow(10, db / 20)) }

    /// `x` times `gain`, limited. At a gain of 1 it is `x` exactly: as recorded.
    public static func apply(_ x: Float, gain: Float) -> Float {
        guard gain != 1 else { return x }
        let y = x * gain, size = abs(y)
        guard size > knee else { return y }
        let bent = knee + (1 - knee) * tanh((size - knee) / (1 - knee))
        return y < 0 ? -bent : bent
    }
}
