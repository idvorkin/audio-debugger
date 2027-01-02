import AVFoundation
import AudioCore
import os

/// The replay side: its own engine on the default output, pulling from a clip through `Transport` on the render
/// thread, so pause, seek and swapping in a processed clip are just state changes. Mono into the main mixer, which
/// feeds both ears.
///
/// Real-time safety: the render callback only *tries* the lock (a busy lock costs one silent buffer, never a wait),
/// and replaced clips are released after the lock is dropped, so freeing megabytes never happens under it.
final class Player {
    private struct State {
        var clip: [Float] = []
        var transport = Transport()
        var gain: Float = 1
        /// The gain the last buffer ended at: a change ramps over one buffer, so moving the slider doesn't click.
        var lastGain: Float = 1
    }

    private let state = OSAllocatedUnfairLock(initialState: State())
    private var engine: AVAudioEngine?
    /// ad-j1k: the clip's rate, remembered before the engine starts, so a start a call refused rebuilds at it.
    private var rates = ReplayEngine()
    private var configObserver: NSObjectProtocol?
    var muted = false {
        didSet { engine?.mainMixerNode.outputVolume = muted ? 0 : 1 }
    }
    #if os(macOS)
    /// Story 020: the Core Audio device replay plays on; nil is the system default. Changing it rebuilds an open
    /// engine on the same transport, so the replay carries on where it was, on the new output.
    var outputDevice: AudioDeviceID? {
        didSet {
            guard outputDevice != oldValue, engine != nil, let rate = rates.rebuild else { return }
            do {
                try makeEngine(sampleRate: rate)
            } catch {
                Log.replay.error("output switch failed: \(String(describing: error), privacy: .public)")
            }
        }
    }
    #endif

    var transport: Transport { state.withLock { $0.transport } }

    /// Swap in a clip and its gain together, with no ramp from the old clip's gain. `keepPlace` keeps position,
    /// bounds and play state (a processing toggle); otherwise start at `start`, within `bounds` (nil: the whole clip).
    func load(
        _ clip: [Float], gain: Float, sampleRate: Double, keepPlace: Bool, bounds: Range<Int>? = nil, start: Int = 0
    ) throws {
        var old: [Float] = []
        state.withLock { s in
            old = s.clip
            s.clip = clip
            s.gain = gain
            s.lastGain = gain
            if keepPlace {
                s.transport.load(length: clip.count)
            } else {
                s.transport = Transport(length: clip.count, bounds: bounds, start: start)
            }
        }
        old = []  // released here, outside the lock
        if let rate = rates.load(sampleRate: sampleRate, running: engine?.isRunning == true) {
            try makeEngine(sampleRate: rate)
        }
    }

    func play() {
        resume()
        state.withLock { $0.transport.play() }
    }
    func togglePlay() {
        resume()
        state.withLock { $0.transport.togglePlay() }
    }
    func restart() {
        resume()
        state.withLock { $0.transport.restart() }
    }
    /// Story 029: live, on the render thread; 1 is the clip as it is.
    func setGain(_ gain: Float) { state.withLock { $0.gain = gain } }
    func setBounds(_ range: Range<Int>?) { state.withLock { $0.transport.setBounds(range) } }
    func seek(to sample: Int) { state.withLock { $0.transport.seek(to: sample) } }

    func close() {
        var old = State()
        state.withLock { swap(&old, &$0) }
        old = State()  // released outside the lock
        stopEngine()
        rates.close()  // closed on purpose: `resume` must not bring it back
    }

    /// An interruption (a call, Siri, an alarm) stops the engine and nothing restarts it; without this, Play would
    /// show Pause over silence with the playhead frozen. Rebuilt on the same transport, as an output change is.
    /// A rebuild that failed (pressed while the interruption still holds the session) leaves no engine, so the next
    /// press tries again. The transport is paused first: the interruption stopped the sound, so Play must play.
    private func resume() {
        guard let rate = rates.resume(running: engine?.isRunning == true) else { return }
        state.withLock { $0.transport.pause() }
        do {
            try makeEngine(sampleRate: rate)
            Log.replay.info("playback engine was stopped; rebuilt")
        } catch {
            Log.replay.error("playback engine rebuild failed: \(String(describing: error), privacy: .public)")
        }
    }

    private func stopEngine() {
        if let configObserver { NotificationCenter.default.removeObserver(configObserver) }
        configObserver = nil
        engine?.stop()
        engine = nil
    }

    private func makeEngine(sampleRate: Double) throws {
        stopEngine()
        let engine = AVAudioEngine()
        #if os(macOS)
        // Before anything is connected, so the output's format is the chosen device's.
        if var device = outputDevice, let unit = engine.outputNode.audioUnit {
            let status = AudioUnitSetProperty(
                unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &device,
                UInt32(MemoryLayout<AudioDeviceID>.size))
            if status != noErr {
                Log.replay.error("could not play on device \(device): status \(status); using the system default")
            }
        }
        #endif
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1) else {
            throw CaptureError.noFormat
        }
        let source = AVAudioSourceNode(format: format) { [state] _, _, frameCount, data -> OSStatus in
            let out = UnsafeMutableAudioBufferListPointer(data)
            guard let dst = out.first?.mData?.assumingMemoryBound(to: Float.self) else { return noErr }
            let frames = Int(frameCount)
            dst.initialize(repeating: 0, count: frames)
            _ = state.withLockIfAvailable { s in
                let range = s.transport.advance(frames: frames)
                let from = s.lastGain, to = s.gain
                s.lastGain = to
                s.clip.withUnsafeBufferPointer { src in
                    guard let base = src.baseAddress, !range.isEmpty else { return }
                    dst.update(from: base + range.lowerBound, count: range.count)
                    guard from != 1 || to != 1 else { return }
                    let step = (to - from) / Float(range.count)
                    for i in 0..<range.count {
                        dst[i] = Amplify.apply(dst[i], gain: from == to ? to : from + step * Float(i + 1))
                    }
                }
            }
            return noErr
        }
        engine.attach(source)
        engine.connect(source, to: engine.mainMixerNode, format: format)
        engine.mainMixerNode.outputVolume = muted ? 0 : 1
        // A new output device (AirPods connecting, a different rate) stops the engine: rebuild it on the same
        // transport, so the replay carries on where it was.
        configObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { [weak self, weak engine] _ in
            guard let self, let engine, engine === self.engine, !engine.isRunning, let rate = self.rates.rebuild
            else { return }
            do {
                try self.makeEngine(sampleRate: rate)
                Log.replay.info("output changed; playback engine rebuilt")
            } catch {
                Log.replay.error("output changed; rebuild failed: \(String(describing: error), privacy: .public)")
            }
        }
        engine.prepare()
        try engine.start()
        self.engine = engine
        #if os(macOS)
        // Story 020: read back where the engine really plays, so the log shows a switch took (or didn't).
        var playing = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        if let unit = engine.outputNode.audioUnit,
            AudioUnitGetProperty(
                unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &playing, &size)
                == noErr
        {
            Log.replay.info(
                "playback engine on \(Mics.name(of: playing) ?? "device \(playing)", privacy: .public) at \(sampleRate, privacy: .public) Hz"
            )
        }
        #endif
    }
}
