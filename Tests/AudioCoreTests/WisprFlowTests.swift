import Foundation
import Testing

@testable import AudioCore

#if canImport(SQLite3)
import SQLite3
#endif

// Story 022: Wispr Flow's recent dictations open as a set to compare, newest first, each with its transcript.

private func sine(_ amp: Float, _ n: Int, _ rate: Float) -> [Float] {
    (0..<n).map { amp * sin(2 * .pi * 440 * Float($0) / rate) }
}

/// Wispr Flow's own encoding: 16-bit PCM, 16 kHz, mono.
private func pcm16(_ x: [Float], rate: Int = 16000) -> Data {
    var d = Data()
    func put32(_ v: Int) { withUnsafeBytes(of: UInt32(v).littleEndian) { d.append(contentsOf: $0) } }
    func put16(_ v: Int) { withUnsafeBytes(of: UInt16(v).littleEndian) { d.append(contentsOf: $0) } }
    d.append(contentsOf: Array("RIFF".utf8))
    put32(36 + x.count * 2)
    d.append(contentsOf: Array("WAVEfmt ".utf8))
    put32(16)
    put16(1)
    put16(1)
    put32(rate)
    put32(rate * 2)
    put16(2)
    put16(16)
    d.append(contentsOf: Array("data".utf8))
    put32(x.count * 2)
    for s in x { put16(Int(UInt16(bitPattern: Int16(max(-1, min(1, s)) * 32767)))) }
    return d
}

/// Speech-like: loud and quiet seconds in turn, so the score has speech and a floor.
private func talk(_ loud: Float, quiet: Float, seconds: Int) -> [Float] {
    (0..<seconds).flatMap { s in sine(s % 2 == 0 ? loud : quiet, 16000, 16000) }
}

@Test func wisprTimestampsParse() throws {
    let utc = try #require(WisprFlow.date("2026-11-30 16:28:53.226 +00:00"))
    #expect(abs(utc.timeIntervalSince1970 - 1_796_056_133.226) < 0.001)
    #expect(WisprFlow.date("2026-11-30 16:28:53 +00:00") == Date(timeIntervalSince1970: 1_796_056_133))
    #expect(WisprFlow.date("2026-11-30 16:28:53.226") == utc)  // no offset: UTC
    #expect(WisprFlow.date("2026-11-30 08:28:53.226 -08:00") == utc)
    #expect(WisprFlow.date("yesterday") == nil)
}

@Test func wisprTextIsTheFirstNonBlank() {
    let audio = Data()
    #expect(
        WisprFlow.Dictation(timestamp: "", editedText: "edited", formattedText: "formatted", audio: audio).text
            == "edited")
    #expect(
        WisprFlow.Dictation(timestamp: "", editedText: "  ", formattedText: "", asrText: "heard", audio: audio).text
            == "heard")
    #expect(WisprFlow.Dictation(timestamp: "", editedText: nil, formattedText: "", audio: audio).text == nil)
}

@Test func wisprMicIsTidiedAndBlankWhenUnknown() {
    func mic(_ s: String?) -> String? { WisprFlow.Dictation(timestamp: "", audio: Data(), micDevice: s).mic }
    #expect(mic("Built-in mic (recommended)") == "Built-in mic")
    #expect(mic("Example  (USB)") == "Example (USB)")
    #expect(mic("Auto-detect (Example Mac)") == "Auto-detect (Example Mac)")
    #expect(mic("  ") == nil)
    #expect(mic(nil) == nil)
    let d = WisprFlow.Dictation(
        timestamp: "", audio: pcm16(talk(0.3, quiet: 0.1, seconds: 1)), micDevice: "Example  (USB)")
    let broken = WisprFlow.Dictation(timestamp: "", audio: Data(), micDevice: "Other")
    #expect(WisprFlow.comparison([d, broken]).rows.map(\.mic) == ["Example (USB)", "Other"])
}

@Test func wisprNamesAreLocalTimeAndAppNeverText() throws {
    let pacific = try #require(TimeZone(identifier: "America/Los_Angeles"))
    let d = WisprFlow.Dictation(
        timestamp: "2026-11-30 16:28:53.226 +00:00", app: "iTerm2", formattedText: "secret words", audio: Data())
    #expect(WisprFlow.name(d, timeZone: pacific) == "Nov 30 08:28:53 · iTerm2")
    var noApp = d
    noApp.app = ""
    #expect(WisprFlow.name(noApp, timeZone: pacific) == "Nov 30 08:28:53")
}

/// Three dictations, newest first, the newest the noisiest: the order must stay newest first (not ranked), each row
/// scored at 16 kHz with its transcript, and a broken blob a row saying why.
@Test func wisprDictationsKeepNewestFirstWithScoresAndText() throws {
    let utc = try #require(TimeZone(identifier: "UTC"))
    let dictations = [
        WisprFlow.Dictation(
            timestamp: "2026-11-30 16:30:00.000 +00:00", app: "iTerm2", formattedText: "noisy one",
            audio: pcm16(talk(0.3, quiet: 0.1, seconds: 4))),
        WisprFlow.Dictation(timestamp: "2026-11-30 16:29:00.000 +00:00", audio: Data("not audio".utf8)),
        WisprFlow.Dictation(
            timestamp: "2026-11-30 16:28:00.000 +00:00", app: "Notes", asrText: "clean one",
            audio: pcm16(talk(0.3, quiet: 0.0005, seconds: 2))),
    ]
    let c = WisprFlow.comparison(dictations, timeZone: utc)
    #expect(c.kind == .dictations)
    #expect(c.rows.map(\.stream.name) == ["Nov 30 16:30:00 · iTerm2", "Nov 30 16:29:00", "Nov 30 16:28:00 · Notes"])
    #expect(c.rows.map(\.text) == ["noisy one", nil, "clean one"])
    #expect(c.rows[0].rate == 16000)
    #expect(c.rows[0].stream.rate == 16000)
    #expect(c.rows[0].nyquist == 8000)
    #expect(abs(c.rows[0].seconds - 4) < 0.01)
    #expect(abs(c.rows[2].seconds - 2) < 0.01)
    let noisy = try #require(c.rows[0].reading?.score)
    let clean = try #require(c.rows[2].reading?.score)
    #expect(clean > noisy)  // ranked, the clean one would come first
    #expect(c.rows[1].reading == nil)
    #expect(c.rows[1].problem?.contains("not a WAV") == true)
    #expect(c.rows.allSatisfy { $0.offset == 0 })
    #expect(!c.rows[0].spectrum.isEmpty)
    #expect(c.set.created == WisprFlow.date("2026-11-30 16:30:00.000 +00:00"))
}

/// Story 022, "The log says which dictation": each row by name, score and length, and the one playing by name.
@Test func wisprDictationsAreNamedInTheLog() throws {
    let utc = try #require(TimeZone(identifier: "UTC"))
    let c = WisprFlow.comparison(
        [
            WisprFlow.Dictation(
                timestamp: "2026-11-30 16:30:00.000 +00:00", app: "iTerm2", formattedText: "what was said",
                audio: pcm16(talk(0.3, quiet: 0.1, seconds: 4))),
            WisprFlow.Dictation(timestamp: "2026-11-30 16:29:00.000 +00:00", app: "Notes", audio: Data()),
        ], timeZone: utc)
    let score = try #require(c.rows[0].reading?.score)
    #expect(c.logRows == ["Nov 30 16:30:00 · iTerm2 \(score) 4.0s", "Nov 30 16:29:00 · Notes — 0.0s"])
    #expect(c.dictation(0) == "Nov 30 16:30:00 · iTerm2")
    #expect(c.dictation(nil) == nil)
    let mics = Comparison(set: c.set, rows: c.rows)
    #expect(mics.dictation(0) == nil)  // a capture set's row is a mic
}

#if canImport(SQLite3)
/// A WAL-mode `History` table in a folder of its own (with a space in its name, as Wispr Flow's has).
private final class HistoryFile {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Wispr Flow \(UUID().uuidString)")
    var url: URL { folder.appendingPathComponent("flow.sqlite") }
    private var db: OpaquePointer?

    init() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try #require(sqlite3_open(url.path, &db) == SQLITE_OK)
        try run("pragma journal_mode = wal")
        try run(
            "create table History (id integer, audio blob, asrText text, formattedText text, editedText text, app text, timestamp text)"
        )
    }

    deinit {
        sqlite3_close(db)
        try? FileManager.default.removeItem(at: folder)
    }

    func run(_ sql: String) throws { try #require(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK) }

    func add(minute: Int, audio: String) throws {
        try run(
            "insert into History (timestamp, app, editedText, formattedText, asrText, audio) values ('\(stamp(minute))', 'app\(minute)', 'edited\(minute)', 'formatted\(minute)', 'asr\(minute)', \(audio))"
        )
    }

    /// As after Wispr Flow quits: everything in the database file, no `-wal` or `-shm` beside it.
    func quit() throws {
        try run("pragma wal_checkpoint(truncate)")
        sqlite3_close(db)
        db = nil
        for suffix in ["-wal", "-shm"] { try? FileManager.default.removeItem(atPath: url.path + suffix) }
    }
}

private func stamp(_ minute: Int) -> String { String(format: "2026-11-30 16:%02d:00.000 +00:00", minute) }

@Test func wisprHistoryReadsTheNewestNineWithAudio() throws {
    let file = try HistoryFile()
    for minute in [3, 11, 1, 7, 9, 2, 10, 5, 8, 4, 6] {
        try file.add(minute: minute, audio: String(format: "x'%02x00ff'", minute))
    }
    try file.add(minute: 12, audio: "null")
    try file.add(minute: 13, audio: "x''")
    let rows = try WisprHistory.recent(in: file.url)
    #expect(rows.map(\.timestamp) == [11, 10, 9, 8, 7, 6, 5, 4, 3].map(stamp))
    let newest = try #require(rows.first)
    #expect(newest.app == "app11")
    #expect(newest.editedText == "edited11")
    #expect(newest.formattedText == "formatted11")
    #expect(newest.asrText == "asr11")
    #expect(newest.audio == Data([11, 0, 255]))
}

@Test func wisprHistoryReadsTheMicWhenTheTableHasOne() throws {
    let file = try HistoryFile()
    try file.add(minute: 1, audio: "x'01'")
    #expect(try WisprHistory.recent(in: file.url).map(\.micDevice) == [nil])  // an older table, without the column
    try file.run("alter table History add column micDevice text")
    try file.add(minute: 2, audio: "x'02'")
    try file.run("update History set micDevice = 'Example  (USB)' where app = 'app2'")
    let rows = try WisprHistory.recent(in: file.url)
    #expect(rows.map(\.micDevice) == ["Example  (USB)", nil])
    #expect(rows.map(\.audio) == [Data([2]), Data([1])])
}

@Test func wisprHistoryReadsAfterWisprFlowQuits() throws {
    let file = try HistoryFile()
    try file.add(minute: 1, audio: "x'01'")
    try file.quit()
    #expect(try WisprHistory.recent(in: file.url).map(\.timestamp) == [stamp(1)])
    #expect(try FileManager.default.contentsOfDirectory(atPath: file.folder.path) == ["flow.sqlite"])
}
#endif

@Test func captureSetsStillRankBestFirst() {
    // The kind keeps the capture set's ranking: a comparison made without one still ranks.
    let stream = { (i: Int) in CaptureSet.Stream(index: i, name: "\(i)", uid: "\(i)", kind: .usb) }
    let rows = [1, 2].map { i in
        Comparison.Row.measured(
            stream(i), samples: talk(0.3, quiet: i == 1 ? 0.1 : 0.0005, seconds: 2), rate: 16000)
    }
    let set = CaptureSet(created: Date(), mode: .together, seconds: 2)
    #expect(Comparison(set: set, rows: rows).rows.map(\.stream.index) == [2, 1])
    #expect(Comparison(set: set, rows: rows, kind: .dictations).rows.map(\.stream.index) == [1, 2])
}
