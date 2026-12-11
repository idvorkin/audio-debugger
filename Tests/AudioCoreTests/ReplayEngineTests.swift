import Testing

@testable import AudioCore

// ad-j1k (story 009, "Replay opened during a call"): the replay engine's rate is remembered when replay asks for
// it, not once the engine starts, so a build that fails while a call holds the session still leaves Play the
// clip's rate to rebuild at.

@Test func aReplayOpenedDuringACallRebuildsAtItsRateOnPlay() {
    var engine = ReplayEngine()
    #expect(engine.load(sampleRate: 48_000, running: false) == 48_000)
    // The build failed: the call holds the session, so no engine runs. The call ends; Play rebuilds.
    #expect(engine.resume(running: false) == 48_000)
}

@Test func aFailedBuildAfterARateChangeRebuildsAtTheNewRate() {
    var engine = ReplayEngine()
    #expect(engine.load(sampleRate: 44_100, running: false) == 44_100)
    // That one started. The mic changes to 48 kHz; a call holds the session when the next replay opens.
    #expect(engine.load(sampleRate: 48_000, running: true) == 48_000)
    #expect(engine.resume(running: false) == 48_000)
    #expect(engine.rebuild == 48_000)
}

@Test func aRunningEngineAtTheClipsRateIsKept() {
    var engine = ReplayEngine()
    _ = engine.load(sampleRate: 48_000, running: false)
    #expect(engine.load(sampleRate: 48_000, running: true) == nil)
    #expect(engine.resume(running: true) == nil)
}

@Test func aStoppedEngineIsRebuiltEvenAtTheSameRate() {
    var engine = ReplayEngine()
    _ = engine.load(sampleRate: 48_000, running: false)
    #expect(engine.load(sampleRate: 48_000, running: false) == 48_000)
}

@Test func aClosedReplayIsNeverBroughtBack() {
    var engine = ReplayEngine()
    #expect(engine.resume(running: false) == nil)
    #expect(engine.rebuild == nil)
    _ = engine.load(sampleRate: 48_000, running: false)
    engine.close()
    #expect(engine.resume(running: false) == nil)
    #expect(engine.rebuild == nil)
}
