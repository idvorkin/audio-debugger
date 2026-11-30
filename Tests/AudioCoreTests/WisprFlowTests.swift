import Foundation
import Testing

@testable import AudioCore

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
            timestamp: "2026-11-30 16:30:00.000 +00:00", duration: 4, app: "iTerm2", formattedText: "noisy one",
            audio: pcm16(talk(0.3, quiet: 0.1, seconds: 4))),
        WisprFlow.Dictation(timestamp: "2026-11-30 16:29:00.000 +00:00", audio: Data("not audio".utf8)),
        WisprFlow.Dictation(
            timestamp: "2026-11-30 16:28:00.000 +00:00", duration: 2, app: "Notes", asrText: "clean one",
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

@Test func wisprQueryAsksOnlyForRowsWithAudioNewestFirst() {
    #expect(WisprFlow.query.contains("audio is not null and length(audio) > 0"))
    #expect(WisprFlow.query.contains("order by timestamp desc limit 9"))
}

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
