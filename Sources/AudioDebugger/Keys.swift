import AudioCore
import BugKit
import SwiftUI

/// A bare key, as each platform names it: the Mac's `Keys` monitor and the iPad's hardware keyboard both land here.
enum BareKey: Equatable {
    case space, escape, left, right
    #if os(macOS)
    case up, down
    #endif
    case character(String)

    /// A `KeyTable` command's key ("space", "left", "r").
    init(command key: String) {
        switch key {
        case "space": self = .space
        case "escape": self = .escape
        case "left": self = .left
        case "right": self = .right
        default: self = .character(key)
        }
    }
}

extension AppModel {
    /// The bare keys (stories 01, 02, 016): true when one did something. What each key is called lives in
    /// AudioCore's `KeyTable`, which the key sheet shows.
    func press(_ key: BareKey, shift: Bool) -> Bool {
        // Behind the key sheet nothing else runs; Esc closes it.
        if showKeys {
            if key == .escape { showKeys = false }
            return true
        }
        // Stories 017/018: Esc stops a capture set being taken; while it records, Return ends the take and K keeps it
        // going past the planned seconds.
        if let run = captureRun {
            switch key {
            case .escape:
                stopCaptureSet()
                return true
            case .character("\r") where run.clock != nil:
                endTake()
                return true
            case .character("k") where run.clock != nil, .character("K") where run.clock != nil:
                keepTakeGoing()
                return true
            default: break
            }
        }
        #if os(macOS)
        // Story 021: the capture picker takes the keys while it is up: 1–9 switch a mic, T at once / in turn,
        // ← / → seconds, Return starts, Esc cancels. ? still shows the keys; anything else does nothing.
        if capturePlan != nil {
            switch key {
            case .character(let c) where Int(c).map { (1...9).contains($0) } == true:
                capturePlan?.toggle((Int(c) ?? 1) - 1)
            case .character("t"), .character("T"): capturePlan?.toggleMode()
            case .left: capturePlan?.adjust(by: -1)
            case .right: capturePlan?.adjust(by: 1)
            case .character("\r"): startCapturePlan()
            case .escape: capturePlan = nil
            case .character("?"): showKeys = true
            default: break
            }
            return true
        }
        // Story 028: Esc and Z zoom out first.
        if zoom != nil, key == .escape || key == .character("z") || key == .character("Z") {
            zoomOut()
            return true
        }
        // Story 019: a capture set open for comparison claims the digits (rows, not mics), ⇥, Space and Esc first.
        if comparison != nil {
            switch key {
            case .character(let c) where Int(c).map { (1...9).contains($0) } == true:
                playRow((Int(c) ?? 1) - 1)
                return true
            case .character("\t"):
                swapRows()
                return true
            case .space where !replayOpen:
                playRow(playingRow ?? 0)
                return true
            case .escape:
                if replayOpen { closeReplay() } else { closeComparison() }
                return true
            default: break
            }
        }
        #endif
        switch key {
        case .space: togglePlay()  // play/pause, or open the last 20 s
        case .escape: closeReplay()
        case .left: jump(seconds: shift ? -5 : -1)
        case .right: jump(seconds: shift ? 5 : 1)
        #if os(macOS)
        case .up, .down:  // story 029
            guard replayOpen else { return false }
            setAmplify(amplifyDB + (key == .up ? 1 : -1) * (shift ? 5 : 1))
        #endif
        case .character(let raw):
            // Opens only, never toggles: on the iPad a key can reach both a command and the screen.
            if raw == "?" {
                showKeys = true
                SessionLog.shared.event("key_sheet")
                return true
            }
            let c = raw.lowercased()
            if let n = Int(c), (1...9).contains(n) {
                select(index: n - 1)
                return true
            }
            if let seconds = KeyTable.replaySeconds[c] {
                replay(seconds: seconds)
                return true
            }
            switch c {
            case "a": restart()
            case "n": setNoiseReduction(!heard.noiseReduction)
            case "b": setVoiceBoost(!heard.voiceBoost)
            case "c": resetReadings()
            case "s": saveSample()
            case "h": openNoiseGuide()
            #if os(macOS)
            case "m": captureSet(shift ? .inTurn : .together)  // stories 017/018
            case "o": nextOutput()  // story 020
            case "w": loadRecentWispr()  // story 022
            #endif
            default: return false
            }
        }
        return true
    }

    /// ⌘. (the iPad's Folio has no Esc): the key sheet first, then a capture set being taken, then the zoom, the replay, and
    /// the capture set open for comparison.
    func cancel() {
        if showKeys {
            showKeys = false
        } else if capturePlan != nil {
            capturePlan = nil
        } else if captureRun != nil {
            stopCaptureSet()
        } else if zoom != nil {
            zoomOut()
        } else if replayOpen {
            closeReplay()
        } else {
            #if os(macOS)
            closeComparison()
            #endif
        }
    }
}

/// Story 016: ?, every key and what it does, on BugKit's shared sheet.
struct KeySheet: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        // BugKit's sheet is as tall as its rows and scrolls when they don't fit (bug-kit #175).
        KeyHelpSheet(table: KeyTable.all) { model.showKeys = false }
            #if os(macOS)
        .frame(width: 560)
            #endif
    }
}

#if !os(macOS)
/// The bare keys and ⌘. as keyboard commands, so an iPad lists them when ⌘ is held (story 016). Each goes through
/// `AppModel.press`, as the Mac's key monitor does. On iPadOS 15 and later a focused text field sees a key before
/// these, so typing a bug note never reaches the transport. The Mac's bare keys are its key monitor's, not menus.
struct KeyCommands: Commands {
    let model: AppModel
    let reporter: BugReporter

    /// As the Mac's key monitor: nothing reaches the transport behind What's new, About or a bug report. The key
    /// sheet is `press`'s own.
    private var behindSheet: Bool { model.showWhatsNew || model.showAbout || reporter.flow.isPresented }

    var body: some Commands {
        CommandMenu("Replay") {
            ForEach(KeyTable.all.commands, id: \.title) { command in
                Button(command.title) {
                    guard !behindSheet else { return }
                    _ = model.press(BareKey(command: command.key), shift: command.shift)
                }
                .keyboardShortcut(command.equivalent.map { KeyboardShortcut($0, modifiers: command.modifiers) })
            }
            Divider()
            Button("Close Replay") {
                guard !behindSheet else { return }
                model.cancel()
            }
            .keyboardShortcut(".", modifiers: .command)
        }
    }

    /// The bare keys these commands own; the screen's own key handler leaves them alone, so none fires twice. Not
    /// "?": typed with ⇧, it may not match a command without one, so the screen opens the sheet too (opening twice
    /// is harmless).
    static let owned: Set<String> = Set(KeyTable.all.commands.map(\.key)).subtracting(["?"])
}
#endif
