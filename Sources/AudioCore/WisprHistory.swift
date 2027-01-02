#if canImport(SQLite3)
import Foundation
import SQLite3

/// Wispr Flow's `History` table, read through SQLite's C API (no package needed). Wispr Flow is usually running with
/// the database in WAL mode: this opens it read-only, never writes or checkpoints, copies the rows out and closes at
/// once so it never holds up Wispr Flow's own checkpoints.
public enum WisprHistory {
    public enum Problem: Error, CustomStringConvertible {
        case notInstalled(String), sqlite(Int32, String), noAudio

        public var description: String {
            switch self {
            case .notInstalled(let path): "Wispr Flow's history isn't on this Mac (no \(path))"
            case .sqlite(_, let why): "reading Wispr Flow's history failed: \(why)"
            case .noAudio: "Wispr Flow has no dictations with audio (it keeps audio only for recent ones)"
            }
        }
    }

    /// The newest dictations with audio in `database`, newest first, each app as stored (its bundle id). A WAL
    /// database whose `-wal` is gone (Wispr Flow quit cleanly) can't be opened read-only, as SQLite would have to
    /// create that file: it is read as immutable instead. Never while a `-wal` exists, whose rows that would miss.
    public static func recent(in database: URL) throws -> [WisprFlow.Dictation] {
        let path = database.path
        guard FileManager.default.fileExists(atPath: path) else {
            throw Problem.notInstalled(path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
        }
        do {
            return try read(path, flags: SQLITE_OPEN_READONLY)
        } catch Problem.sqlite(SQLITE_CANTOPEN, _) where !FileManager.default.fileExists(atPath: path + "-wal") {
            return try read(database.absoluteString + "?immutable=1", flags: SQLITE_OPEN_READONLY | SQLITE_OPEN_URI)
        }
    }

    private static func read(_ name: String, flags: Int32) throws -> [WisprFlow.Dictation] {
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        func check(_ code: Int32, is expected: Int32) throws {
            guard code == expected else {
                throw Problem.sqlite(code, db.map { String(cString: sqlite3_errmsg($0)) } ?? "could not open")
            }
        }
        try check(sqlite3_open_v2(name, &db, flags, nil), is: SQLITE_OK)
        sqlite3_busy_timeout(db, 2000)  // Wispr Flow writing a dictation just now
        // An older Wispr Flow's table has no micDevice.
        let hasMic =
            sqlite3_table_column_metadata(db, nil, "History", "micDevice", nil, nil, nil, nil, nil) == SQLITE_OK
        var statement: OpaquePointer?
        try check(sqlite3_prepare_v2(db, WisprFlow.query(hasMic: hasMic), -1, &statement, nil), is: SQLITE_OK)
        defer { sqlite3_finalize(statement) }
        func text(_ column: Int32) -> String? { sqlite3_column_text(statement, column).map { String(cString: $0) } }
        var rows: [WisprFlow.Dictation] = []
        while true {
            let step = sqlite3_step(statement)
            if step == SQLITE_DONE { break }
            try check(step, is: SQLITE_ROW)
            // The blob pointer first, then its length, as SQLite's docs order them.
            let blob = sqlite3_column_blob(statement, 5)
            let count = Int(sqlite3_column_bytes(statement, 5))
            let audio = blob.map { Data(bytes: $0, count: count) } ?? Data()
            rows.append(
                WisprFlow.Dictation(
                    timestamp: text(0) ?? "", app: text(1) ?? "", editedText: text(2), formattedText: text(3),
                    asrText: text(4), audio: audio, micDevice: text(6)))
        }
        guard !rows.isEmpty else { throw Problem.noAudio }
        return rows
    }
}
#endif
