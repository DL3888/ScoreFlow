import Foundation

/// A detected note attack, ready to be matched against the score.
public struct OnsetObservation: Sendable {
    /// Estimated time of the attack in the audio stream (seconds since the stream started).
    public var time: Double
    /// Time at which the analyzer had enough audio to emit this observation
    /// (`decisionTime - time` is the algorithmic detection latency).
    public var decisionTime: Double
    /// Energy that *appeared* at the attack, per semitone (log-compressed, ≥ 0).
    /// Notes that were already ringing (held, pedalled) are mostly subtracted out.
    public var newEnergy: [Float]
    /// Height of the onset-detection-function peak (how sharp the attack was).
    public var strength: Float
    /// Overall level of the frame (for the UI's input meter).
    public var level: Float
}

/// Streaming analysis pipeline. Feed it microphone (or file) samples in any buffer size:
///
///     samples → PianoBandFilter ─┬→ STFT 2048 (hop 256) → semitone spectrum → noise floor
///                                │      → spectral-flux onset detection ("when")
///                                └→ STFT 4096 (hop 256) → semitone spectrum → noise floor
///                                       → "new energy" at each onset ("what") → OnsetObservation
///
/// It is a plain class (no threads inside). The caller decides which thread runs it; in the
/// app that is a serial background queue fed by the AVAudioEngine input tap.
public final class AudioAnalyzer {
    public struct Settings: Sendable {
        public var sampleRate: Double = 44_100
        /// Short window for *when* (onset detection): good time resolution.
        public var onsetFFTSize = 2048
        /// Long window for *what* (which notes): 10.8 Hz bins, so neighbouring semitones are
        /// separable down to about C4. Must match `PitchTemplates.fftSize`.
        public var pitchFFTSize = PitchTemplates.fftSize
        public var hopSize = 256                     // = the 256-sample I/O buffer (5.8 ms)
        public var useBandFilter = true
        public var filter = PianoBandFilter.Settings()
        public var useNoiseSubtraction = true
        /// How far above the learned noise floor energy must be to count (× floor).
        public var noiseOverSubtraction: Float = 2.0
        /// Hops to wait after the onset peak before taking the pitch snapshot, so that the new
        /// notes fill enough of the long window. More = cleaner spectrum, more latency.
        /// 6 hops = 35 ms at 44.1 kHz.
        public var featureDelayHops = 6
        /// Minimum time between two onsets (fast repeated notes are rarely < 50 ms apart).
        public var minInterOnset: Double = 0.05
        /// Onset threshold = mean of recent detection function × multiplier + offset.
        public var thresholdMultiplier: Float = 1.6
        public var thresholdOffset: Float = 1.0
        public init() {}
    }

    public let settings: Settings
    private let onsetLowestBin = 60 - SemitoneSpectrum.lowestMIDI
    private var filter: PianoBandFilter
    private let onsetSpectrum: SemitoneSpectrum
    private let pitchSpectrum: SemitoneSpectrum
    private var ring: [Float]
    private var ringFill = 0
    private var pendingHop = 0
    private var samplesConsumed = 0

    private var noiseFloor: [Float]
    private var pitchNoiseFloor: [Float]
    private var noiseInitialised = false
    private var history: [[Float]] = []              // denoised onset spectra of recent frames
    private var pitchHistory: [[Float]] = []         // denoised pitch spectra of recent frames
    private var odf: [Float] = []                    // onset detection function history
    private var lastOnsetTime = -1.0
    private var pendingOnsets: [(frame: Int, time: Double, strength: Float)] = []
    private var frameIndex = 0
    private var scratch = [Float](repeating: 0, count: SemitoneSpectrum.binCount)
    public private(set) var lastLevel: Float = 0

    public init(settings: Settings = Settings()) {
        self.settings = settings
        filter = PianoBandFilter(settings: settings.filter, sampleRate: settings.sampleRate)
        onsetSpectrum = SemitoneSpectrum(fftSize: settings.onsetFFTSize, sampleRate: settings.sampleRate)
        pitchSpectrum = SemitoneSpectrum(fftSize: settings.pitchFFTSize, sampleRate: settings.sampleRate)
        ring = [Float](repeating: 0, count: max(settings.onsetFFTSize, settings.pitchFFTSize))
        noiseFloor = [Float](repeating: 0, count: SemitoneSpectrum.binCount)
        pitchNoiseFloor = noiseFloor
    }

    /// Process a buffer; returns any onsets that became decidable during it.
    public func process(_ input: [Float]) -> [OnsetObservation] {
        var samples = input
        if settings.useBandFilter { filter.process(&samples) }
        var out: [OnsetObservation] = []
        let n = ring.count, hop = settings.hopSize
        var offset = 0
        while offset < samples.count {
            // Fill the current hop.
            let take = min(hop - pendingHop, samples.count - offset)
            hopBuffer.append(contentsOf: samples[offset..<offset + take])
            pendingHop += take
            offset += take
            samplesConsumed += take
            if pendingHop == hop {
                // Slide the analysis window left by one hop and append the new samples.
                ring.withUnsafeMutableBufferPointer { p in
                    let base = p.baseAddress!
                    base.update(from: base + hop, count: n - hop)
                    hopBuffer.withUnsafeBufferPointer { h in (base + n - hop).update(from: h.baseAddress!, count: hop) }
                }
                hopBuffer.removeAll(keepingCapacity: true)
                pendingHop = 0
                ringFill = min(n, ringFill + hop)
                if ringFill == n { analyzeFrame(into: &out) }
            }
        }
        return out
    }

    private var hopBuffer: [Float] = []

    /// Adaptive noise floor ("minimum statistics"-lite): falls fast, rises very slowly, so steady
    /// sounds (fan, hum, hiss) are learned while music (which keeps changing) is not. Returns the
    /// spectrum minus the floor, log-compressed (so a soft left-hand note is visible next to a loud
    /// melody note).
    private func denoise(_ x: [Float], floor: inout [Float]) -> [Float] {
        var out = x
        for b in x.indices {
            if x[b] < floor[b] { floor[b] = 0.7 * floor[b] + 0.3 * x[b] }
            else { floor[b] += 0.0015 * (x[b] - floor[b]) }
            let v = settings.useNoiseSubtraction ? max(0, x[b] - settings.noiseOverSubtraction * floor[b]) : x[b]
            out[b] = log1p(200 * v)
        }
        return out
    }

    private func analyzeFrame(into out: inout [OnsetObservation]) {
        let sr = settings.sampleRate
        let frameEndTime = Double(samplesConsumed) / sr
        var onsetRaw: [Float] = [], pitchRaw: [Float] = []
        ring.withUnsafeBufferPointer { p in
            onsetSpectrum.analyze(p.baseAddress! + (p.count - settings.onsetFFTSize), into: &onsetRaw)
            pitchSpectrum.analyze(p.baseAddress! + (p.count - settings.pitchFFTSize), into: &pitchRaw)
        }
        lastLevel = onsetRaw.max() ?? 0
        if !noiseInitialised { noiseFloor = onsetRaw; pitchNoiseFloor = pitchRaw; noiseInitialised = true }
        let denoised = denoise(onsetRaw, floor: &noiseFloor)
        pitchHistory.append(denoise(pitchRaw, floor: &pitchNoiseFloor))
        if pitchHistory.count > settings.featureDelayHops + 12 { pitchHistory.removeFirst() }

        // Spectral flux ("SuperFlux", Böck & Widmer 2013): sum of energy *increases* across
        // semitones, compared with a frame `lag` hops back that is max-filtered over ±1 semitone.
        // The max filter and the lag stop beating partials and slow swells from looking like attacks.
        var flux: Float = 0
        let lag = 2
        if history.count >= lag {
            let ref = history[history.count - lag]
            let last = ref.count - 1
            // Only semitones from C4 up: below that a 2048-point FFT bin (21.5 Hz) spans several
            // semitones, so notes of a bass chord leak into the same bin and *beat* against each
            // other, which looks like a stream of fake attacks. Bass notes are still detected
            // through their overtones, which are strong on a piano.
            for b in onsetLowestBin..<denoised.count {
                let m = max(ref[b], ref[max(0, b - 1)], ref[min(last, b + 1)])
                flux += max(0, denoised[b] - m)
            }
        }
        history.append(denoised)
        if history.count > 12 { history.removeFirst() }
        odf.append(flux)
        if odf.count > 24 { odf.removeFirst() }

        // Peak picking on the previous frame (needs one frame of look-ahead = 1 hop).
        if odf.count >= 3 {
            let c = odf[odf.count - 2], before = odf[odf.count - 3], after = odf[odf.count - 1]
            let recent = odf.dropLast(2)
            let mean = recent.isEmpty ? 0 : recent.reduce(0, +) / Float(recent.count)
            let threshold = mean * settings.thresholdMultiplier + settings.thresholdOffset
            if c > before && c >= after && c > threshold {
                // Attack time ≈ when the attack reached the middle of the previous frame's window.
                let onsetTime = frameEndTime - Double(settings.hopSize) / sr - Double(settings.onsetFFTSize) / (2 * sr)
                if onsetTime - lastOnsetTime >= settings.minInterOnset {
                    lastOnsetTime = onsetTime
                    pendingOnsets.append((frameIndex - 1, onsetTime, c))
                }
            }
        }

        // Emit onsets whose pitch snapshot is now available: long-window spectrum now, minus the
        // long-window spectrum from just before the attack ("what is new").
        while let p = pendingOnsets.first, frameIndex >= p.frame + settings.featureDelayHops {
            pendingOnsets.removeFirst()
            // The onset peak happens when the attack is ~half an onset window inside; go back far
            // enough that the reference window ends before the attack.
            let back = (frameIndex - p.frame) + settings.onsetFFTSize / (2 * settings.hopSize) + 1
            let current = pitchHistory[pitchHistory.count - 1]
            let before = pitchHistory.count > back ? pitchHistory[pitchHistory.count - 1 - back]
                : [Float](repeating: 0, count: current.count)
            var feature = [Float](repeating: 0, count: current.count)
            for b in feature.indices { feature[b] = max(0, current[b] - before[b]) }
            out.append(OnsetObservation(time: p.time, decisionTime: frameEndTime,
                                        newEnergy: feature, strength: p.strength, level: lastLevel))
        }
        frameIndex += 1
    }

    /// Total audio consumed, in seconds.
    public var streamTime: Double { Double(samplesConsumed) / settings.sampleRate }
}
