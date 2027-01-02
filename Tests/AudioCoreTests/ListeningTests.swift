import Foundation
import Testing

@testable import AudioCore

// Stories 017, 019 and 028: how long a take runs, when a row is boosted, and zooming into a stretch.

@Test func takeEndsAtThePlanStopOrLimit() {
    var clock = TakeClock(planned: 10)
    #expect(!clock.isDone(at: 9.9))
    #expect(clock.isDone(at: 10))
    clock.keepGoing()
    #expect(!clock.isDone(at: 60))
    #expect(clock.isDone(at: TakeClock.limit))
    clock.stop()
    #expect(clock.isDone(at: 3))
}

private func reading(speech: Double?, peak: Double) -> MicScore.Reading {
    var r = MicScore.Reading()
    r.speechDB = speech
    r.peakDB = peak
    return r
}

@Test func quietRowsAreBoostedUntilIgorChooses() {
    var listening = RowListening()
    let quiet = reading(speech: -29.4, peak: -14.1), loud = reading(speech: -17.4, peak: 0.4)
    #expect(listening.boosts(quiet, automatic: true))
    #expect(listening.reason(quiet, automatic: true) == "speech is only -29 dB")
    #expect(!listening.boosts(loud, automatic: true))
    #expect(!listening.boosts(quiet, automatic: false))  // a dictation
    listening.setVoiceBoost(false)
    #expect(!listening.boosts(quiet, automatic: true))
    #expect(listening.reason(quiet, automatic: true) == nil)
    listening.setVoiceBoost(true)
    #expect(listening.boosts(loud, automatic: true))
}

@Test func withNoSpeechThePeakDecidesAndSilenceIsLeftAlone() {
    let listening = RowListening()
    #expect(listening.boosts(reading(speech: nil, peak: -23.3), automatic: true))
    #expect(!listening.boosts(reading(speech: nil, peak: -6), automatic: true))
    #expect(!listening.boosts(reading(speech: nil, peak: MicScore.silenceDB), automatic: true))
    #expect(!listening.boosts(nil, automatic: true))
}

@Test func dragSelectsEitherWayRoundAndTooShortIsNothing() throws {
    let w = TimeWindow(start: 2, end: 6)
    #expect(w.selection(from: 0.75, to: 0.25) == TimeWindow(start: 3, end: 5))
    #expect(w.selection(from: -1, to: 2) == w)  // dragged past both edges
    #expect(w.selection(from: 0.5, to: 0.501) == nil)
    #expect(w.fraction(of: 3) == 0.25)
}

@Test func windowMapsToEachStreamsOwnSamples() {
    let w = TimeWindow(start: 1, end: 2)
    #expect(w.samples(offset: 0.5, rate: 1000, count: 10_000) == 500..<1500)
    #expect(w.samples(offset: 1.5, rate: 1000, count: 10_000) == 0..<500)
    #expect(w.samples(offset: 0, rate: 1000, count: 900) == nil)
}

@Test func transportStaysInsideItsBounds() {
    var t = Transport(length: 1000, bounds: 200..<400, start: 900)
    #expect(t.position == 200)
    t.play()
    #expect(t.advance(frames: 500) == 200..<400)
    #expect(!t.playing)
    t.play()  // from the end: the stretch again, not the clip
    #expect(t.position == 200)
    t.seek(to: 0)
    #expect(t.position == 200)
    t.load(length: 1000)  // a processing swap keeps them
    #expect(t.bounds == 200..<400)
    _ = t.advance(frames: 50)
    t.setBounds(nil)
    #expect(t.position == 250)
    #expect(t.playing)
    #expect(t.advance(frames: 5000) == 250..<1000)
}

@Test func nearestSpectrumLineAndZoomedLane() throws {
    func row(_ index: Int, db: Float) -> Comparison.Row {
        Comparison.Row(
            stream: .init(index: index, name: "\(index)", uid: "\(index)", kind: .usb, rate: 1000, offset: 0.5),
            samples: [Float](repeating: 0.1, count: 4000), rate: 1000, reading: nil,
            spectrum: [.init(hz: 100, db: db), .init(hz: 1000, db: db)], problem: nil)
    }
    let c = Comparison(
        set: CaptureSet(created: Date(), mode: .together, seconds: 4), rows: [row(1, db: -40), row(2, db: -60)])
    #expect(c.row(nearHz: 120, db: -43) == 0)
    #expect(c.row(nearHz: 900, db: -55) == 1)
    #expect(c.row(nearHz: 900, db: -90) == nil)
    #expect(c.row(nearHz: 5000, db: -40) == nil)  // past the line's end
    let lane = try #require(c.rows[0].lane(in: TimeWindow(start: 0, end: 1.5)))
    #expect(lane.window == TimeWindow(start: 0.5, end: 1.5))
    #expect(c.rows[0].lane(in: TimeWindow(start: 9, end: 10)) == nil)
}

private func silentRow(_ index: Int, rate: Double, offset: Double) -> Comparison.Row {
    Comparison.Row(
        stream: .init(index: index, name: "\(index)", uid: "\(index)", kind: .usb, rate: rate, offset: offset),
        samples: [Float](repeating: 0, count: Int(rate) * 4), rate: rate, reading: nil, spectrum: [], problem: nil)
}

@Test func switchingMicAtTheEndOfAStretchPlaysItFromItsStart() throws {
    let a = silentRow(1, rate: 48000, offset: 0), b = silentRow(2, rate: 44100, offset: 0.25)
    for i in 0..<200 {
        let w = TimeWindow(start: 1, end: 2 + Double(i) * 0.00137)
        for (from, to) in [(a, b), (b, a), (a, a)] {
            let heard = try #require(w.samples(offset: from.offset, rate: from.rate, count: from.samples.count))
            let next = try #require(w.samples(offset: to.offset, rate: to.rate, count: to.samples.count))
            var t = Transport(length: from.samples.count, bounds: heard, start: heard.lowerBound)
            t.play()
            _ = t.advance(frames: from.samples.count)
            let start = Comparison.start(switching: t, from: from, to: to) ?? next.lowerBound
            #expect(Transport(length: to.samples.count, bounds: next, start: start).position == next.lowerBound)
        }
    }
}

@Test func switchingMicMidwayKeepsTheMoment() {
    let a = silentRow(1, rate: 48000, offset: 0), b = silentRow(2, rate: 44100, offset: 0.25)
    // 1.25 s into A is 1 s into B, which started 0.25 s later.
    #expect(Comparison.start(switching: Transport(length: 192_000, start: 60000), from: a, to: b) == 44100)
    #expect(Comparison.start(switching: Transport(length: 176_400, start: 44100), from: b, to: a) == 60000)
    for n in stride(from: 0, to: 176_400, by: 97) {
        #expect(Comparison.start(switching: Transport(length: 176_400, start: n), from: b, to: b) == n)
    }
}

// Story 029.

@Test func amplifyAndBoostNeverStack() {
    var listening = RowListening()
    let quiet = reading(speech: -29.4, peak: -14.1)
    listening.setAmplify(12.4)
    #expect(listening.amplifyDB == 12)
    #expect(!listening.boosts(quiet, automatic: true))
    listening.setVoiceBoost(true)
    #expect(listening.amplifyDB == 0)
    listening.setAmplify(99)
    #expect(listening.amplifyDB == 30)
    #expect(listening.voiceBoost == false)
}

@Test func amplifyIsExactAtZeroPlainGainBelowTheKneeAndNeverClips() {
    #expect(Amplify.apply(0.98, gain: Amplify.gain(0)) == 0.98)
    #expect(abs(Amplify.apply(-0.05, gain: Amplify.gain(20)) - -0.5) < 1e-6)
    var last: Float = 0
    for i in 0...100 {  // rises all the way, so the drawn envelope is the heard one
        let y = Amplify.apply(Float(i) / 100, gain: Amplify.gain(10))
        #expect(y >= last && y <= 1)
        last = y
    }
}
