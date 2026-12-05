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
///     samples → PianoBandFilter → STFT (2048, hop 256) → semitone spectrum
///             → adaptive noise-floor subtraction → spectral-flux onset detection
///             → "new energy" feature for each onset → OnsetObservation
///
/// It is a plain class (no threads inside). The caller decides which thread runs it; in the
/// app that is a serial background queue fed by the AVAudioEngine input tap.
public final class AudioAnalyzer {
    public struct Settings: Sendable {
        public var sampleRate: Double = 44_100
        public var fftSize = 2048
        public var hopSize = 256                     // = the 256-sample I/O buffer (5.8 ms)
        public var useBandFilter = true
        public var filter = PianoBandFilter.Settings()
        public var useNoiseSubtraction = true
        /// How far above the learned noise floor energy must be to count (× floor).
        public var noiseOverSubtraction: Float = 2.0
        /// Hops to wait after the onset peak before taking the pitch snapshot. More = cleaner
        /// spectrum of the new chord, but more latency. 2 hops = 11.6 ms at 44.1 kHz.
        public var featureDelayHops = 2
        /// Minimum time between two onsets (fast repeated notes are rarely < 50 ms apart).
        public var minInterOnset: Double = 0.05
        /// Onset threshold = mean of recent detection function × multiplier + offset.
        public var thresholdMultiplier: Float = 1.6
        public var thresholdOffset: Float = 1.0
        public init() {}
    }

    public let settings: Settings
    private var filter: PianoBandFilter
    private let spectrum: SemitoneSpectrum
    private var ring: [Float]
    private var ringFill = 0
    private var pendingHop = 0
    private var samplesConsumed = 0

    private var noiseFloor: [Float]
    private var noiseInitialised = false
    private var history: [[Float]] = []              // denoised spectra of recent frames
    private var odf: [Float] = []                    // onset detection function history
    private var lastOnsetTime = -1.0
    private var pendingOnsets: [(frame: Int, time: Double, strength: Float)] = []
    private var frameIndex = 0
    private var scratch = [Float](repeating: 0, count: SemitoneSpectrum.binCount)
    public private(set) var lastLevel: Float = 0

    public init(settings: Settings = Settings()) {
        self.settings = settings
        filter = PianoBandFilter(settings: settings.filter, sampleRate: settings.sampleRate)
        spectrum = SemitoneSpectrum(fftSize: settings.fftSize, sampleRate: settings.sampleRate)
        ring = [Float](repeating: 0, count: settings.fftSize)
        noiseFloor = [Float](repeating: 0, count: SemitoneSpectrum.binCount)
    }

    /// Process a buffer; returns any onsets that became decidable during it.
    public func process(_ input: [Float]) -> [OnsetObservation] {
        var samples = input
        if settings.useBandFilter { filter.process(&samples) }
        var out: [OnsetObservation] = []
        let n = settings.fftSize, hop = settings.hopSize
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

    private func analyzeFrame(into out: inout [OnsetObservation]) {
        let sr = settings.sampleRate
        let frameEndTime = Double(samplesConsumed) / sr
        ring.withUnsafeBufferPointer { spectrum.analyze($0.baseAddress!, into: &scratch) }

        // 1. Level meter
        var peak: Float = 0
        for v in scratch where v > peak { peak = v }
        lastLevel = peak

        // 2. Adaptive noise floor ("minimum statistics"-lite): falls fast, rises very slowly,
        //    so steady sounds (fan, hum, hiss) are learned, while music (which changes) is not.
        if !noiseInitialised { noiseFloor = scratch; noiseInitialised = true }
        var denoised = scratch
        for b in scratch.indices {
            let x = scratch[b]
            if x < noiseFloor[b] { noiseFloor[b] = 0.7 * noiseFloor[b] + 0.3 * x }
            else { noiseFloor[b] += 0.0015 * (x - noiseFloor[b]) }
            if settings.useNoiseSubtraction {
                denoised[b] = max(0, x - settings.noiseOverSubtraction * noiseFloor[b])
            }
        }

        // 3. Log compression: makes a soft left-hand note visible next to a loud melody note.
        for b in denoised.indices { denoised[b] = log1p(200 * denoised[b]) }

        // 4. Spectral flux: sum of energy *increases* across semitones.
        var flux: Float = 0
        if let prev = history.last {
            for b in denoised.indices { flux += max(0, denoised[b] - prev[b]) }
        }
        history.append(denoised)
        if history.count > 12 { history.removeFirst() }
        odf.append(flux)
        if odf.count > 24 { odf.removeFirst() }

        // 5. Peak picking on the previous frame (needs one frame of look-ahead = 1 hop).
        if odf.count >= 3 {
            let c = odf[odf.count - 2], before = odf[odf.count - 3], after = odf[odf.count - 1]
            let recent = odf.dropLast(2)
            let mean = recent.isEmpty ? 0 : recent.reduce(0, +) / Float(recent.count)
            let threshold = mean * settings.thresholdMultiplier + settings.thresholdOffset
            if c > before && c >= after && c > threshold {
                // Attack time ≈ when the attack reached the middle of the previous frame's window.
                let onsetTime = frameEndTime - Double(settings.hopSize) / sr - Double(settings.fftSize) / (2 * sr)
                if onsetTime - lastOnsetTime >= settings.minInterOnset {
                    lastOnsetTime = onsetTime
                    pendingOnsets.append((frameIndex - 1, onsetTime, c))
                }
            }
        }

        // 6. Emit onsets whose pitch snapshot is now available.
        while let p = pendingOnsets.first, frameIndex >= p.frame + settings.featureDelayHops {
            pendingOnsets.removeFirst()
            let back = frameIndex - p.frame + 2              // two frames before the peak
            let current = history[history.count - 1]
            let before = history.count > back ? history[history.count - 1 - back] : [Float](repeating: 0, count: current.count)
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
