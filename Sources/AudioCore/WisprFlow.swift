import Foundation

/// Story 022: Wispr Flow's recent dictations, as a set to compare. Wispr Flow keeps each dictation in
/// `~/Library/Application Support/Wispr Flow/flow.sqlite`, table `History`, its audio a whole WAV file (16-bit PCM,
/// 16 kHz, mono) in a blob. `WisprHistory` reads the rows (read-only); this turns them into a `Comparison`,
/// newest first, each row with its transcript. No audio or transcript is written to disk.
public enum WisprFlow {
    /// One dictation per digit key.
    public static let limit = 9

    /// The newest dictations that still have their audio (Wispr Flow drops it from older ones), in column order:
    /// timestamp, app, editedText, formattedText, asrText, audio, micDevice (null from a database without that column).
    static func query(hasMic: Bool) -> String {
        """
        select timestamp, app, editedText, formattedText, asrText, audio, \(hasMic ? "micDevice" : "null") from History
        where audio is not null and length(audio) > 0 order by timestamp desc limit \(limit)
        """
    }

    /// One `History` row, as read.
    public struct Dictation: Sendable {
        /// As stored: "2026-11-30 16:28:53.226 +00:00".
        public var timestamp: String
        /// The app dictated into: its name, or its bundle id; empty when Wispr Flow didn't record one.
        public var app: String
        public var editedText: String?
        public var formattedText: String?
        public var asrText: String?
        public var audio: Data
        /// The mic as Wispr Flow names it: "Built-in mic (recommended)", "Wireless  (USB)"; empty when it didn't say.
        public var micDevice: String?

        public init(
            timestamp: String, app: String = "", editedText: String? = nil,
            formattedText: String? = nil, asrText: String? = nil, audio: Data, micDevice: String? = nil
        ) {
            self.timestamp = timestamp
            self.app = app
            self.editedText = editedText
            self.formattedText = formattedText
            self.asrText = asrText
            self.audio = audio
            self.micDevice = micDevice
        }

        /// The mic for the screen: single spaces, without Wispr Flow's "(recommended)"; nil when unknown.
        public var mic: String? {
            let tidy = (micDevice ?? "").replacingOccurrences(of: "(recommended)", with: "")
                .split(whereSeparator: \.isWhitespace).joined(separator: " ")
            return tidy.isEmpty ? nil : tidy
        }

        /// What was said: the edited text, else the formatted, else the raw recognition; nil when all are blank.
        public var text: String? {
            [editedText, formattedText, asrText].lazy.compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .first { !$0.isEmpty }
        }
    }

    /// The stored timestamp, with or without milliseconds and offset; no offset reads as UTC.
    public static func date(_ timestamp: String) -> Date? {
        for format in [
            "yyyy-MM-dd HH:mm:ss.SSS xxx", "yyyy-MM-dd HH:mm:ss xxx", "yyyy-MM-dd HH:mm:ss.SSS", "yyyy-MM-dd HH:mm:ss",
        ] {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.timeZone = TimeZone(identifier: "UTC")
            f.dateFormat = format
            if let d = f.date(from: timestamp) { return d }
        }
        return nil
    }

    /// A row's name: local time and app, "Nov 30 08:28:53 · iTerm2". Never the transcript. The log and bug
    /// reports use it too.
    public static func name(_ d: Dictation, timeZone: TimeZone = .current) -> String {
        let when =
            date(d.timestamp).map { t -> String in
                let f = DateFormatter()
                f.locale = Locale(identifier: "en_US_POSIX")
                f.timeZone = timeZone
                f.dateFormat = "MMM d HH:mm:ss"
                return f.string(from: t)
            } ?? d.timestamp
        return d.app.isEmpty ? when : "\(when) · \(d.app)"
    }

    /// The dictations as a comparison, in the order given (the query's newest first): each scored from its own
    /// audio; one whose audio won't decode is a row saying why.
    public static func comparison(_ dictations: [Dictation], timeZone: TimeZone = .current) -> Comparison {
        let rows = dictations.enumerated().map { i, d -> Comparison.Row in
            var stream = CaptureSet.Stream(
                index: i + 1, name: name(d, timeZone: timeZone), uid: "wispr-\(i + 1)", kind: .other, offset: 0)
            do {
                let wav = try WAV.decode(d.audio)
                stream.rate = wav.rate
                return .measured(stream, samples: wav.samples, rate: wav.rate, text: d.text, mic: d.mic)
            } catch {
                stream.error = "audio: \(error)"
                return Comparison.Row(
                    stream: stream, samples: [], rate: 0, reading: nil, spectrum: [], problem: stream.error,
                    text: d.text, mic: d.mic)
            }
        }
        let newest = dictations.first.flatMap { date($0.timestamp) } ?? Date()
        var set = CaptureSet(created: newest, mode: .inTurn, seconds: rows.map(\.seconds).max() ?? 0)
        set.phrase = ""
        set.streams = rows.map(\.stream)
        return Comparison(set: set, rows: rows, kind: .dictations)
    }
}
