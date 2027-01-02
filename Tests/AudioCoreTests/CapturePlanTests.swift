import Testing

@testable import AudioCore

// Stories 017/018: the capture picker's choices.

private let airpods = Mic(uid: "a", name: "AirPods", kind: .bluetooth)
private let macbook = Mic(uid: "b", name: "MacBook", kind: .builtIn)
private let iphone = Mic(uid: "c", name: "iPhone", kind: .continuity)
private let usbMic = Mic(uid: "d", name: "USB", kind: .usb)
private let all = [airpods, macbook, iphone, usbMic]

@Test func privateUsbAndBuiltInStartOnTheRestOff() {
    let mine = Mic(uid: Mic.privateUID, name: "Private Mic", kind: .other)
    let virtual = Mic(uid: "v", name: "Some Virtual Mic", kind: .other)
    let p = CapturePlan(mics: all + [mine, virtual], mode: .together)
    #expect(p.selected == [macbook, usbMic, mine])
    #expect(CapturePlan.risk(airpods) != nil)
    #expect(CapturePlan.risk(iphone) != nil)
    #expect(CapturePlan.risk(usbMic) == nil)
}

@Test func extrasAreRememberedAndNeverReplaceTheDefaults() {
    var p = CapturePlan(mics: all, mode: .together)
    p.toggle(0)  // AirPods on
    p.toggle(1)  // MacBook off, this time only
    #expect(p.extras == ["a"])
    #expect(CapturePlan(mics: all, extras: Set(p.extras), mode: .together).selected == [airpods, macbook, usbMic])
    #expect(CapturePlan(mics: all, extras: ["gone"], mode: .together).selected == [macbook, usbMic])
}

@Test func digitsSwitchMicsInListOrder() {
    var p = CapturePlan(mics: all, mode: .together)
    p.toggle(0)  // AirPods on
    p.toggle(1)  // MacBook off
    p.toggle(9)  // no such mic: nothing
    #expect(p.selected == [airpods, usbMic])
}

@Test func modeAndSecondsStayInRange() {
    var p = CapturePlan(mics: all, mode: .together)
    #expect(p.seconds == 30)
    p.toggleMode()
    #expect(p.mode == .inTurn)
    for _ in 0..<80 { p.adjust(by: 1) }
    #expect(p.seconds == 60)
    for _ in 0..<80 { p.adjust(by: -1) }
    #expect(p.seconds == 2)
    #expect(CapturePlan(mics: all, mode: .inTurn).seconds == 6)
}

@Test func rememberedSecondsStartTheSliderWithinRange() {
    #expect(CapturePlan(mics: all, mode: .together, seconds: [.together: 13]).seconds == 13)
    #expect(CapturePlan(mics: all, mode: .inTurn, seconds: [.inTurn: 90]).seconds == 60)
    #expect(CapturePlan(mics: all, mode: .inTurn, seconds: [.inTurn: 0]).seconds == 2)
}

@Test func switchingTheModeSwitchesToItsOwnSeconds() {
    var p = CapturePlan(mics: all, mode: .together, seconds: [.together: 20])
    p.toggleMode()
    #expect(p.seconds == 6)  // in turn's default, not at once's 20
    p.adjust(by: 2)
    p.toggleMode()
    #expect(p.seconds == 20)
    p.toggleMode()
    #expect(p.seconds == 8)

    p = CapturePlan(mics: all, mode: .inTurn, seconds: [.inTurn: 9])
    p.toggleMode()
    #expect(p.seconds == 30)
}
