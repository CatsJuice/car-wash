import Foundation
import AVFoundation

/// audio.js presets: biquad type, frequency (Hz), Q, gain.
public struct SoundPreset: Sendable {
    public enum Filter: Sendable { case bandpass, highpass, lowpass }
    public var filter: Filter
    public var frequency: Double
    public var q: Double
    public var gain: Double

    public static func of(_ name: SoundName) -> SoundPreset {
        switch name {
        case .water: return SoundPreset(filter: .bandpass, frequency: 2600, q: 0.6, gain: 0.22)
        case .foam: return SoundPreset(filter: .bandpass, frequency: 1500, q: 0.8, gain: 0.2)
        case .mist: return SoundPreset(filter: .highpass, frequency: 3800, q: 0.7, gain: 0.07)
        case .air: return SoundPreset(filter: .bandpass, frequency: 700, q: 0.5, gain: 0.3)
        case .scrub: return SoundPreset(filter: .bandpass, frequency: 1900, q: 2.5, gain: 0.09)
        case .wipe: return SoundPreset(filter: .lowpass, frequency: 600, q: 0.7, gain: 0.08)
        }
    }
}

/// The DSP state rendered on the audio thread: looped white noise → RBJ biquad (WebAudio formulas) → gain.
/// Parameter targets are written from the game thread under a lock; smoothing happens per sample
/// (setTargetAtTime: frequency τ 0.02 s, gain τ 0.04 s on / 0.06 s off; pulse: 20 ms linear attack then
/// exponential decay to 0.0001 over `dur`).
final class NoiseSynth: @unchecked Sendable {
    private let lock = NSLock()
    let sampleRate: Double
    private var noise: [Float]
    private var noiseIndex = 0

    // targets (guarded by lock)
    private var tFilter = SoundPreset.Filter.bandpass
    private var tFreq = 1000.0, tQ = 0.7, tGain = 0.0, tGainTau = 0.06
    private var pulseRequest: (gain: Double, dur: Double)?

    // audio-thread state
    private var freq = 1000.0, q = 0.7, gain = 0.0
    private var filter = SoundPreset.Filter.bandpass
    private var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0
    private var b0 = 0.0, b1 = 0.0, b2 = 0.0, a1 = 0.0, a2 = 0.0
    private var coefFreq = -1.0, coefQ = -1.0, coefFilter = SoundPreset.Filter.bandpass
    private var pulsePeak = 0.0, pulseDur = 0.0, pulseT = -1.0

    init(sampleRate: Double, seed: UInt64 = 0x5EED) {
        self.sampleRate = sampleRate
        var r = SimRandom(seed: seed)
        noise = (0..<Int(sampleRate * 2)).map { _ in Float(r.next() * 2 - 1) }
    }

    func setTarget(filter: SoundPreset.Filter, frequency: Double, q: Double, gain: Double, tau: Double, snapFilter: Bool) {
        lock.lock(); defer { lock.unlock() }
        tFilter = filter; tFreq = frequency; tQ = q; tGain = gain; tGainTau = tau
        if snapFilter { pendingSnap = true }
    }
    private var pendingSnap = false

    func fadeOut() {
        lock.lock(); defer { lock.unlock() }
        tGain = 0; tGainTau = 0.06
    }

    func pulse(_ p: SoundPreset, dur: Double) {
        lock.lock(); defer { lock.unlock() }
        tFilter = p.filter; tFreq = p.frequency; tQ = p.q; pendingSnap = true
        tGain = 0; tGainTau = 0.06
        pulseRequest = (p.gain * 3.2, dur)
    }

    /// True while a pulse is still sounding (audio.js ignores `set` then).
    var pulsing: Bool { lock.lock(); defer { lock.unlock() }; return pulseT >= 0 || pulseRequest != nil }

    private func updateCoefficients() {
        // WebAudio BiquadFilterNode (RBJ cookbook)
        let w0 = 2 * Double.pi * min(freq, sampleRate * 0.49) / sampleRate
        let cw = cos(w0), sw = sin(w0), alpha = sw / (2 * max(q, 1e-4))
        var nb0 = 0.0, nb1 = 0.0, nb2 = 0.0
        let na0 = 1 + alpha, na1 = -2 * cw, na2 = 1 - alpha
        switch filter {
        case .bandpass: nb0 = alpha; nb1 = 0; nb2 = -alpha
        case .lowpass: nb0 = (1 - cw) / 2; nb1 = 1 - cw; nb2 = (1 - cw) / 2
        case .highpass: nb0 = (1 + cw) / 2; nb1 = -(1 + cw); nb2 = (1 + cw) / 2
        }
        b0 = nb0 / na0; b1 = nb1 / na0; b2 = nb2 / na0; a1 = na1 / na0; a2 = na2 / na0
        coefFreq = freq; coefQ = q; coefFilter = filter
    }

    /// Fill `count` mono samples.
    func render(into out: UnsafeMutablePointer<Float>, count: Int) {
        lock.lock()
        let tf = tFilter, tfr = tFreq, tq = tQ, tg = tGain, tau = tGainTau, snap = pendingSnap
        let pr = pulseRequest
        pendingSnap = false; pulseRequest = nil
        lock.unlock()
        if snap { filter = tf; freq = tfr }
        filter = tf; q = tq
        if let pr { pulsePeak = pr.gain; pulseDur = max(0.03, pr.dur); pulseT = 0; gain = 0.0001 }
        let dt = 1 / sampleRate
        let kf = 1 - exp(-dt / 0.02), kg = 1 - exp(-dt / tau)
        for n in 0..<count {
            freq += (tfr - freq) * kf
            if abs(freq - coefFreq) > 0.5 || q != coefQ || filter != coefFilter { updateCoefficients() }
            if pulseT >= 0 {
                if pulseT < 0.02 { gain = 0.0001 + (pulsePeak - 0.0001) * pulseT / 0.02 }
                else { let u = (pulseT - 0.02) / max(1e-3, pulseDur - 0.02); gain = pulsePeak * pow(0.0001 / pulsePeak, min(1, u)) }
                pulseT += dt
                if pulseT >= pulseDur { pulseT = -1; gain = 0 }
            } else {
                gain += (tg - gain) * kg
            }
            let x = Double(noise[noiseIndex]); noiseIndex += 1; if noiseIndex == noise.count { noiseIndex = 0 }
            let y = b0 * x + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
            x2 = x1; x1 = x; y2 = y1; y1 = y
            out[n] = Float(y * gain)
        }
    }
}

/// Configures and activates the shared AVAudioSession away from the main thread. `setCategory` / `setActive`
/// can block while the hardware reconfigures, and doing that on the main thread raises AVAudioSession's
/// "Hang Risk" fault at launch; an actor's executor runs on the cooperative pool instead.
actor AudioSessionBroker {
    static let shared = AudioSessionBroker()

    #if os(iOS)
    private var categorySet = false
    #endif

    /// Sets the category once, then activates. `setActive(true)` is idempotent, so calling this again after the
    /// session was torn down (`stop()`, or the system deactivating it) puts it back the way the game expects.
    func activate() {
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        if !categorySet {
            try? session.setCategory(.ambient, options: [.mixWithOthers])
            categorySet = true
        }
        try? session.setActive(true)
        #endif
    }

    func deactivate() {
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
        #endif
    }
}

/// audio.js `Sound`: one AVAudioSourceNode playing filtered noise. Create it on the first touch (`ensure()`).
@MainActor
public final class ProceduralSound {
    private var engine: AVAudioEngine?
    private var synth: NoiseSynth?
    private var current: SoundName?
    private var starting = false
    /// Sounds asked for before the engine finished coming up (the session activates off the main thread,
    /// so the first touch returns first). Replayed once the graph is running.
    private var pending: [SoundCommand] = []
    public var muted = false { didSet { if muted { synth?.fadeOut(); current = nil } } }

    public init() {}

    /// audio.js `ensure()`: start the engine lazily. The audio session is configured off the main thread first.
    public func ensure() {
        if engine != nil || starting { return }
        starting = true
        Task { [weak self] in
            await AudioSessionBroker.shared.activate()
            self?.startEngine()
        }
    }

    private func startEngine() {
        starting = false
        if engine != nil { return }
        let engine = AVAudioEngine()
        let rate = engine.outputNode.outputFormat(forBus: 0).sampleRate
        let sr = rate > 0 ? rate : 48000
        let synth = NoiseSynth(sampleRate: sr)
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sr, channels: 1) else { return }
        let node = Self.makeSourceNode(synth: synth, format: format)
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
        do { try engine.start() } catch { return }
        self.engine = engine
        self.synth = synth
        let queued = pending
        pending.removeAll()
        if !queued.isEmpty { apply(queued) }
    }

    /// Built outside the main actor so the render block is not MainActor-isolated (it runs on the audio thread).
    nonisolated private static func makeSourceNode(synth: NoiseSynth, format: AVAudioFormat) -> AVAudioSourceNode {
        AVAudioSourceNode(format: format) { @Sendable _, _, frameCount, abl -> OSStatus in
            let list = UnsafeMutableAudioBufferListPointer(abl)
            guard let first = list.first, let data = first.mData?.assumingMemoryBound(to: Float.self) else { return noErr }
            synth.render(into: data, count: Int(frameCount))
            for b in list.dropFirst() {
                if let d = b.mData?.assumingMemoryBound(to: Float.self) { d.update(from: data, count: Int(frameCount)) }
            }
            return noErr
        }
    }

    public func pulse(_ name: SoundName, duration: Double = 0.16) {
        guard let synth, !muted else { return }
        synth.pulse(.of(name), dur: duration)
        current = name
    }

    public func set(_ name: SoundName?, level: Double = 1) {
        guard let synth else { return }
        if synth.pulsing { return }
        if let name, !muted {
            let p = SoundPreset.of(name)
            synth.setTarget(filter: p.filter, frequency: p.frequency, q: p.q, gain: p.gain * level, tau: 0.04, snapFilter: false)
        } else {
            synth.fadeOut()
        }
        current = name
    }

    /// Applies the session's queued commands (only the last `set` of a frame matters, like the web).
    public func apply(_ commands: [SoundCommand]) {
        guard synth != nil else {
            // Still coming up: hold the commands so the first press is not silent.
            pending.append(contentsOf: commands)
            if pending.count > 8 { pending.removeFirst(pending.count - 8) }
            return
        }
        for c in commands {
            switch c {
            case let .set(n, level): set(n, level: level)
            case let .pulse(n, d): pulse(n, duration: d)
            }
        }
    }

    public func stop() {
        engine?.stop(); engine = nil; synth = nil; starting = false; pending.removeAll()
        Task { await AudioSessionBroker.shared.deactivate() }
    }
}
