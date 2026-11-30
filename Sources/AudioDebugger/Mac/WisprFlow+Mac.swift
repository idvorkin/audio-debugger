import AppKit
import AudioCore
import Foundation
import SQLite3

/// Story 022: W (or ⇧⌘O) loads Wispr Flow's most recent dictations into the compare view (AudioCore's `WisprFlow`),
/// to hear and see what Wispr Flow actually captured. Read-only: nothing is written, here or in Wispr Flow's database.
extension AppModel {
    static let wisprName = "Wispr Flow"

    func loadRecentWispr() {
        Task.detached(priority: .userInitiated) {
            let result = Result { WisprFlow.comparison(try WisprHistory.recent()) }
            await MainActor.run {
                switch result {
                case .success(let c): self.showComparison(c, name: Self.wisprName, folder: nil)
                case .failure(let error):
                    Log.app.error("wispr flow: \(String(describing: error), privacy: .public)")
                    SessionLog.shared.event("wispr_failed", ["error": String(describing: error)])
                    self.comparisonError = "Could not load Wispr Flow's dictations: \(error)"
                }
            }
        }
    }
}

/// Wispr Flow's `History` table, read through SQLite's C API (no package needed). Wispr Flow is usually running with
/// the database in WAL mode: this opens it read-only, never writes or checkpoints, copies the rows out and closes at
/// once so it never holds up Wispr Flow's own checkpoints.
enum WisprHistory {
    enum Problem: Error, CustomStringConvertible {
        case notInstalled(String), sqlite(String), noAudio

        var description: String {
            switch self {
            case .notInstalled(let path): "Wispr Flow's history isn't on this Mac (no \(path))"
            case .sqlite(let why): "reading Wispr Flow's history failed: \(why)"
            case .noAudio: "Wispr Flow has no dictations with audio (it keeps audio only for recent ones)"
            }
        }
    }

    static var database: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Wispr Flow/flow.sqlite")
    }

    /// The newest dictations with audio, newest first, each app's bundle id turned into its name.
    static func recent() throws -> [WisprFlow.Dictation] {
        let path = database.path
        guard FileManager.default.fileExists(atPath: path) else {
            throw Problem.notInstalled(path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
        }
        var db: OpaquePointer?
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let db else {
            let why = db.map { String(cString: sqlite3_errmsg($0)) } ?? "could not open"
            sqlite3_close(db)
            throw Problem.sqlite(why)
        }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 2000)  // Wispr Flow writing a dictation just now
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, WisprFlow.query, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw Problem.sqlite(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(statement) }
        func text(_ column: Int32) -> String? { sqlite3_column_text(statement, column).map { String(cString: $0) } }
        var rows: [WisprFlow.Dictation] = []
        while true {
            let step = sqlite3_step(statement)
            if step == SQLITE_DONE { break }
            guard step == SQLITE_ROW else { throw Problem.sqlite(String(cString: sqlite3_errmsg(db))) }
            // The blob pointer first, then its length, as SQLite's docs order them.
            let blob = sqlite3_column_blob(statement, 6)
            let count = Int(sqlite3_column_bytes(statement, 6))
            let audio = blob.map { Data(bytes: $0, count: count) } ?? Data()
            rows.append(
                WisprFlow.Dictation(
                    timestamp: text(0) ?? "",
                    duration: sqlite3_column_type(statement, 1) == SQLITE_NULL
                        ? nil : sqlite3_column_double(statement, 1),
                    app: appName(text(2) ?? ""), editedText: text(3), formattedText: text(4), asrText: text(5),
                    audio: audio))
        }
        guard !rows.isEmpty else { throw Problem.noAudio }
        return rows
    }

    /// "com.googlecode.iterm2" → "iTerm2"; the bundle id when no app has it.
    private static func appName(_ bundleID: String) -> String {
        guard !bundleID.isEmpty, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            return bundleID
        }
        return (FileManager.default.displayName(atPath: url.path) as NSString).deletingPathExtension
    }
}
