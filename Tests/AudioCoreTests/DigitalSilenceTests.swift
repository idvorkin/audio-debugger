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

@Test func theWatchSpeaksOnceOnEachChangeWithHowLongItLasted() {
    var watch = MicSignalWatch()
    #expect(watch.update(.sound) == nil)
    #expect(watch.update(.zeros(seconds: 1)) == .init(to: .zeros(seconds: 1), lasted: nil))
    #expect(watch.update(.zeros(seconds: 2)) == nil)  // the run growing is not a change
    #expect(watch.update(.zeros(seconds: 4.5)) == nil)
    #expect(watch.update(.sound) == .init(to: .sound, lasted: 4.5))
    #expect(watch.signal == .sound)
    #expect(watch.update(.stalled(seconds: 1.2)) == .init(to: .stalled(seconds: 1.2), lasted: nil))
    #expect(watch.update(.zeros(seconds: 1)) == .init(to: .zeros(seconds: 1), lasted: 1.2))
    #expect(watch.signal.event == "mic_zeros")
    #expect(MicSignal.sound.event == "mic_audio_back")
    #expect(MicSignal.stalled(seconds: 1).event == "mic_stalled")
}
