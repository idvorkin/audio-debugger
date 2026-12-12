import Testing

@testable import AudioCore

// Story 024 (ad-a81): a mic sending exact zeros, or nothing, is told apart from a quiet room.

@Test func zeroRunCountsOnlyTheTrailingZeros() {
    var run = ZeroRun()
    run.feed([Float](repeating: 0, count: 480))
    run.feed([Float](repeating: 0, count: 480))
    #expect(run.samples == 960)
    run.feed([0, 0, 0.001, 0, 0] as [Float])
    #expect(run.samples == 2)  // a single non-zero sample ends the run; only the zeros after it count
    run.feed([0.2, -0.1, 0.05] as [Float])
    #expect(run.samples == 0)
}

@Test func aQuietRoomIsNeverAZeroRun() {
    // -140 dBFS noise: far below anything audible, still not zero.
    var run = ZeroRun()
    for _ in 0..<100 { run.feed((0..<480).map { i in i.isMultiple(of: 2) ? Float(1e-7) : Float(-1e-7) }) }
    #expect(run.samples == 0)
    #expect(MicSignal(zeroSamples: run.samples, rate: 48_000, sinceLastBuffer: 0.01) == .sound)
}

@Test func zerosCountOnlyFromASecond() {
    // A mic starting up: 0.9 s of zeros is not yet a dead mic; 1 s is.
    #expect(MicSignal(zeroSamples: 43_200, rate: 48_000, sinceLastBuffer: 0.01) == .sound)
    #expect(MicSignal(zeroSamples: 48_000, rate: 48_000, sinceLastBuffer: 0.01) == .zeros(seconds: 1))
    #expect(MicSignal(zeroSamples: 40_000, rate: 16_000, sinceLastBuffer: 0.05) == .zeros(seconds: 2.5))
}

@Test func noBuffersIsStalledNotSilence() {
    // A long zero run whose buffers then stop: what is wrong now is that nothing arrives.
    #expect(MicSignal(zeroSamples: 96_000, rate: 48_000, sinceLastBuffer: 1.5) == .stalled(seconds: 1.5))
    #expect(MicSignal(zeroSamples: 0, rate: 48_000, sinceLastBuffer: 0.99) == .sound)
    #expect(MicSignal(zeroSamples: 0, rate: 0, sinceLastBuffer: 0) == .sound)  // no rate yet: no judgement
}

@Test func theLineNamesTheMicTheRunTheRateAndTheDevice() {
    let uid = "AppleUSBAudioEngine:Jieli Technology:USB Composite Device:1201180C044AD10E:1"
    let zeros = MicSignal.zeros(seconds: 3.7).message(mic: "USBAudio1.0", uid: uid, rate: 48_000)
    #expect(
        zeros
            == "USBAudio1.0 is sending digital silence: exact zeros for 3 s at 48 kHz, not a quiet room. Check its "
            + "transmitter, cable or hub, or compare the built-in mic. (\(uid))")
    let stalled = MicSignal.stalled(seconds: 2.2).message(mic: "S70-RX-C", uid: "u", rate: 48_000)
    #expect(stalled == "S70-RX-C has sent no audio for 2 s: no buffers are arriving. (u)")
    #expect(MicSignal.sound.message(mic: "m", uid: "u", rate: 48_000) == nil)
}

@Test func theWatchRecordsSilenceAndRecoveryWithoutPolling() {
    var watch = MicSignalWatch(rate: 48_000, openedAt: 0)
    let zeros = [Float](repeating: 0, count: 4_800)
    for tenth in 1..<10 {
        #expect(watch.receive(zeros, at: Double(tenth) / 10).isEmpty)
    }
    #expect(watch.receive(zeros, at: 1) == [.init(to: .zeros(seconds: 1), lasted: nil)])
    #expect(watch.receive(zeros, at: 1.1).isEmpty)
    #expect(watch.receive([0.001], at: 1.2) == [.init(to: .sound, lasted: 1.1)])
    #expect(watch.signal == .sound)
    #expect(MicSignal.zeros(seconds: 1).event == "mic_zeros")
    #expect(MicSignal.sound.event == "mic_audio_back")
    #expect(MicSignal.stalled(seconds: 1).event == "mic_stalled")
}

@Test func theWatchBreaksTheZeroRunAcrossAnUnpolledStall() {
    var watch = MicSignalWatch(rate: 48_000, openedAt: 0)
    let zeros = [Float](repeating: 0, count: 4_800)
    for tenth in 1..<10 {
        #expect(watch.receive(zeros, at: Double(tenth) / 10).isEmpty)
    }
    // ad-2vu: the buffers that end the stall are still all zero, so this is silence counted afresh, not sound back.
    #expect(
        watch.receive(zeros, at: 2.9)
            == [.init(to: .stalled(seconds: 2), lasted: nil), .init(to: .zeros(seconds: 0.1), lasted: 2)])
    for tenth in 30..<39 {
        #expect(watch.receive(zeros, at: Double(tenth) / 10).isEmpty)
    }
    #expect(watch.signal == .zeros(seconds: 1))
    #expect(watch.receive([0.001], at: 3.9) == [.init(to: .sound, lasted: 1)])
}

@Test func silenceUnderASecondAfterTroubleIsNeverSoundBack() {
    // ad-2vu: a polled stall, then zero buffers and timer checks in between: no mic_audio_back until a non-zero sample.
    var watch = MicSignalWatch(rate: 48_000, openedAt: 0)
    #expect(watch.check(at: 1.5) == .init(to: .stalled(seconds: 1.5), lasted: nil))
    let zeros = [Float](repeating: 0, count: 480)
    #expect(watch.receive(zeros, at: 2) == [.init(to: .zeros(seconds: 0.01), lasted: 2)])
    #expect(watch.check(at: 2.05) == nil)
    #expect(watch.receive(zeros, at: 2.1).isEmpty)
    #expect(watch.check(at: 2.15) == nil)
    #expect(watch.signal == .zeros(seconds: 0.02))
    #expect(watch.receive([0, 0, 0.2, 0], at: 2.2) == [.init(to: .sound, lasted: 0.02)])
    #expect(watch.signal == .sound)
    // Once sound is back, a short zero run is a pause again, not silence.
    #expect(watch.receive(zeros, at: 2.3).isEmpty)
}

@Test func theWatchRecordsAZeroRunThatEndsInsideABuffer() {
    var watch = MicSignalWatch(rate: 48_000, openedAt: 0)
    #expect(watch.receive([Float](repeating: 0, count: 47_999), at: 0.99).isEmpty)
    #expect(
        watch.receive([0, 0.001], at: 1)
            == [.init(to: .zeros(seconds: 1), lasted: nil), .init(to: .sound, lasted: 1)])
    #expect(watch.signal == .sound)
}

@Test func theWatchReportsATimeoutOnceAndRecordsItsFullDuration() {
    var watch = MicSignalWatch(rate: 48_000, openedAt: 0)
    #expect(watch.check(at: 0.99) == nil)
    #expect(watch.check(at: 1) == .init(to: .stalled(seconds: 1), lasted: nil))
    #expect(watch.check(at: 2) == nil)
    #expect(watch.signal == .stalled(seconds: 2))
    #expect(watch.receive([0.001], at: 2.5) == [.init(to: .sound, lasted: 2.5)])
    #expect(watch.signal == .sound)
}

@Test func aBufferWaitingForTheLockIsNotAStall() {
    // ad-qmj: a buffer arrives at 0.995 s, 995 ms after the one before, and waits 10 ms for the ring lock; a check
    // that gets the lock first, at 1.005 s, counts the gap to the buffer's arrival, not its intake.
    var watch = MicSignalWatch(rate: 48_000, openedAt: 0)
    let zeros = [Float](repeating: 0, count: 4_800)
    #expect(watch.receive(zeros, at: 0).isEmpty)
    #expect(watch.check(at: 1.005, arrived: 0.995) == nil)
    #expect(watch.signal == .sound)
    // Its intake, at its arrival time, still finds the zero run in progress: 0.2 s now.
    #expect(watch.receive(zeros, at: 0.995).isEmpty)
    #expect(
        watch.receive([Float](repeating: 0, count: 38_400), at: 1.75) == [.init(to: .zeros(seconds: 1), lasted: nil)])
    // An arrival older than the newest buffer taken in changes nothing: a real gap is still a stall.
    #expect(watch.check(at: 3, arrived: 1.5) == .init(to: .stalled(seconds: 1.25), lasted: 1))
}

@Test(arguments: [false, true])
func aPendingBufferPreservesARealStall(alreadyReported: Bool) {
    var watch = MicSignalWatch(rate: 48_000, openedAt: 0)
    #expect(watch.receive([0.001], at: 0).isEmpty)
    if alreadyReported {
        #expect(watch.check(at: 1.25) == .init(to: .stalled(seconds: 1.25), lasted: nil))
    }
    let expectedChange: MicSignalWatch.Change? = alreadyReported ? nil : .init(to: .stalled(seconds: 1.5), lasted: nil)
    #expect(watch.check(at: 1.505, arrived: 1.5) == expectedChange)
    #expect(watch.signal == .stalled(seconds: 1.5))
    #expect(watch.check(at: 2.75, arrived: 1.5) == nil)
    #expect(watch.signal == .stalled(seconds: 1.5))

    let zeros = [Float](repeating: 0, count: 480)
    #expect(watch.receive(zeros, at: 1.5) == [.init(to: .zeros(seconds: 0.01), lasted: 1.5)])
    #expect(watch.receive([0.001], at: 2) == [.init(to: .sound, lasted: 0.01)])
}

@Test func aBufferFromBeforeTheWatchStartedDoesNotAffectIt() {
    var watch = MicSignalWatch(rate: 48_000, openedAt: 20.030)
    let oldZeros = [Float](repeating: 0, count: 47_999)
    #expect(watch.check(at: 20.040, arrived: 20) == nil)
    #expect(watch.receive(oldZeros, at: 20).isEmpty)
    #expect(watch.check(at: 21.010, arrived: 20) == nil)
    #expect(watch.signal == .sound)

    #expect(watch.receive([0], at: 21.010).isEmpty)
    #expect(watch.signal == .sound)
    #expect(watch.check(at: 22.010) == .init(to: .stalled(seconds: 1), lasted: nil))
}

@Test func aBufferFromTheNewInputDoesNotStallTheOldInputsWatch() {
    // ad-6p7, ad-5ty: the old input's last buffer came at 0; iOS switches inputs and the old watch is closed at
    // 0.995 s, its cutoff. A buffer from the new input, stamped at 1.005 s, is after that cutoff: it is the new
    // watch's, and the gap up to it is not the old input's stall.
    var old = MicSignalWatch(rate: 48_000, openedAt: 0)
    #expect(old.receive([0.001], at: 0).isEmpty)
    #expect(old.check(at: 0.995, arrived: 1.005) == nil)
    #expect(old.signal == .sound)
    var new = MicSignalWatch(rate: 48_000, openedAt: 0.995)
    #expect(new.receive([0.001], at: 1.005).isEmpty)
    #expect(new.signal == .sound)
}

@Test func anArrivalNeverTakenInStopsBeingPending() {
    // ad-abi: a buffer arrived at 0.75 s, after the watch's baseline, and intake dropped it (it was empty). Nothing
    // else comes. Its stamp stays the newest arrival, but a second later it is no longer waiting for intake: the
    // mic has sent nothing since it, and that is a stall counted from its arrival.
    var watch = MicSignalWatch(rate: 48_000, openedAt: 0.5)
    #expect(watch.check(at: 1.5, arrived: 0.75) == nil)
    #expect(watch.check(at: 5, arrived: 0.75) == .init(to: .stalled(seconds: 4.25), lasted: nil))
}

@Test func theLineIsNotFormattedOrChangedOffScreen() {
    // ad-8fq: the iPhone app in the background, a zero run going on: the 30 Hz timer still reads the watch (a stall
    // is found only by polling), but nothing is on screen, so the line is neither formatted nor changed.
    var line = MicSignalLine()
    var formatted = 0
    let format = { (reading: MicSignalReading) -> String? in
        formatted += 1
        return reading.message
    }
    let zeros = { (s: Double) in
        MicSignalReading(signal: .zeros(seconds: s), mic: "USBAudio1.0", uid: "u", rate: 48_000)
    }

    var changed = line.update(zeros(1), onScreen: true, format: format)
    #expect(changed)
    let shown = line.text
    #expect(shown?.hasPrefix("USBAudio1.0 is sending digital silence: exact zeros for 1 s") == true)
    #expect(formatted == 1)

    var changedOffScreen = 0
    for tick in 1...90 {  // three seconds in the background
        if line.update(zeros(1 + Double(tick) / 30), onScreen: false, format: format) { changedOffScreen += 1 }
    }
    #expect(changedOffScreen == 0)
    #expect(formatted == 1)
    #expect(line.text == shown)

    // Back on screen: the line as it stands now.
    changed = line.update(zeros(4), onScreen: true, format: format)
    #expect(changed)
    #expect(line.text?.contains("exact zeros for 4 s") == true)
    #expect(formatted == 2)
    // The same text again publishes nothing; no mic open clears it.
    changed = line.update(zeros(4.5), onScreen: true, format: format)
    #expect(!changed)
    changed = line.update(nil, onScreen: true, format: format)
    #expect(changed)
    #expect(line.text == nil)
}
