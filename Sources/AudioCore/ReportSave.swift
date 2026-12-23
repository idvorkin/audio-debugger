import BugKit
import Foundation

/// How saving a bug report went. BugKit's `BugReportWriter.save` returns the report whether or not it reached the
/// disk, and says what failed only to its logger; this listens there. One per save.
public final class ReportSave: @unchecked Sendable {
    public enum Outcome: Equatable, Sendable {
        case saved
        /// The report is there, without part of its evidence.
        case incomplete(String)
        /// `bugs.jsonl` did not take it, so nothing will ever read it.
        case lost(String)
    }

    private let lock = NSLock()
    private var problems: [String] = []
    private var indexed = false

    public init() {}

    /// The logger to give the writer: passes everything on to `next`.
    public func logger(_ next: @escaping BugLogger) -> BugLogger {
        { event, fields in
            self.note(event, fields)
            next(event, fields)
        }
    }

    /// Read after `save` returns. A report the writer never said it indexed counts as lost.
    public var outcome: Outcome {
        lock.withLock {
            let why = problems.joined(separator: "; ")
            if !indexed { return .lost(why) }
            return problems.isEmpty ? .saved : .incomplete(why)
        }
    }

    private func note(_ event: String, _ fields: [String: JSONValue]) {
        lock.withLock {
            if event == "error" {
                problems.append("\(Self.part(fields["where"])): \(Self.text(fields["message"]))")
            } else if fields["index_written"] == .bool(true) {
                indexed = true
            }
        }
    }

    /// What a failed step of BugKit's writer leaves out of the report, in words.
    private static func part(_ step: JSONValue?) -> String {
        switch text(step) {
        case "bug_extra_files": "the sound"
        case "bug_session_log": "the session log"
        case "bug_report_json": "report.json"
        case "bug_folder": "the whole evidence folder"
        case let other: other
        }
    }

    private static func text(_ value: JSONValue?) -> String {
        if case .string(let s) = value { s } else { "unknown" }
    }
}
