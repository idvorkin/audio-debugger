import Foundation

/// Story 019: how an open capture set's rows are heard. As recorded to start with, so the mics compare fairly, except
/// that a quiet row gets voice boost by itself; once B is pressed or the
/// slider moved (story 029), that choice holds for every row of the open set.
public struct RowListening: Equatable, Sendable {
    public var noiseReduction = false
    /// B's choice, or off once the slider is moved; nil until either.
    public private(set) var voiceBoost: Bool?
    /// Story 029: plain gain in dB, in place of voice boost: never both.
    public private(set) var amplifyDB = 0.0

    public mutating func setVoiceBoost(_ on: Bool) {
        voiceBoost = on
        if on { amplifyDB = 0 }
    }

    public mutating func setAmplify(_ db: Double) {
        amplifyDB = Amplify.clamp(db)
        voiceBoost = false
    }

    /// Speech under this is quiet: 8 dB below the level voice boost brings it to (-16 dBFS).
    static let quietSpeechDB = -24.0
    /// With no speech standing out of the noise, a loudest moment under this is quiet.
    static let quietPeakDB = -12.0

    public init() {}

    /// Whether voice boost is on for a row. `automatic` is off for dictations, which always start as recorded.
    public func boosts(_ reading: MicScore.Reading?, automatic: Bool) -> Bool {
        voiceBoost ?? (automatic && Self.quiet(reading) != nil)
    }

    /// Why voice boost is on by itself, for the screen; nil when it isn't.
    public func reason(_ reading: MicScore.Reading?, automatic: Bool) -> String? {
        voiceBoost == nil && automatic ? Self.quiet(reading) : nil
    }

    /// What is quiet about a take; nil when it is loud enough, or digital silence.
    static func quiet(_ reading: MicScore.Reading?) -> String? {
        guard let r = reading, r.peakDB > MicScore.silenceDB else { return nil }
        if let speech = r.speechDB {
            return speech < quietSpeechDB ? String(format: "speech is only %.0f dB", speech) : nil
        }
        return r.peakDB < quietPeakDB ? String(format: "its peak is only %.0f dB", r.peakDB) : nil
    }
}
