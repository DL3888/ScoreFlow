import Foundation

/// A note as performed (seconds, MIDI), with ground truth for evaluation.
public struct PerformedNote: Sendable {
    public var midi: Int
    public var start: Double
    public var duration: Double
    public var velocity: Float      // 0...1
    public var eventIndex: Int      // which ScoreEvent it belongs to
}

/// Turns a timeline into a "human" performance: tempo drifts (rubato), small onset jitter between
/// the hands, velocity variation, optional trills on ornamented notes. Deterministic (seeded) so
/// tests and benchmarks are reproducible.
public struct PerformancePlan: Sendable {
    public var notes: [PerformedNote] = []
    /// True onset time of each score event (the first note of the chord).
    public var eventTimes: [Double] = []
    public var duration: Double = 0

    public struct Style: Sendable {
        public var tempoScale = 1.0             // 1.2 = 20 % faster than written
        public var rubatoDepth = 0.15           // ± fraction of tempo, slow sine drift
        public var rubatoPeriodBeats = 12.0
        public var jitter = 0.012               // seconds, random per note (hands not perfectly together)
        public var playTrills = true
        /// Sustain pedal held through each bar (changed at the barline): every note rings
        /// until the end of its measure, so chords pile up on top of each other.
        public var pedal = false
        public var seed: UInt64 = 1
        public init() {}
    }

    public init(timeline: Timeline, style: Style = Style(), leadIn: Double = 1.0) {
        var rng = SplitMix64(seed: style.seed)
        let events = timeline.events
        guard !events.isEmpty else { return }
        // Integrate a tempo curve over beats → seconds.
        var t = leadIn
        var lastBeat = 0.0
        func advance(to beat: Double) {
            // numeric integration in small steps for a smooth tempo curve
            var b = lastBeat
            while b < beat {
                let step = min(0.05, beat - b)
                let mi = timeline.playOrder.first.map { timeline.score.measures[$0].tempoQPM } ?? 100
                let rub = 1 + style.rubatoDepth * sin(2 * .pi * b / style.rubatoPeriodBeats)
                t += step * 60 / (mi * style.tempoScale * rub)
                b += step
            }
            lastBeat = beat
        }
        for (k, e) in events.enumerated() {
            advance(to: e.absoluteBeat)
            let tempo = timeline.score.measures[e.measureIndex].tempoQPM * style.tempoScale
            let spb = 60 / tempo
            let nextBeat = k + 1 < events.count ? events[k + 1].absoluteBeat : e.absoluteBeat + e.durationBeats
            var dur = max(0.08, (nextBeat - e.absoluteBeat) * spb * 0.95)
            if style.pedal {
                let barEnd = timeline.occurrenceStartBeat[e.occurrence] + timeline.score.measures[e.measureIndex].lengthBeats
                dur = max(dur, (barEnd - e.absoluteBeat) * spb)
            }
            var first = Double.infinity
            for p in e.pitches {
                let j = (rng.nextDouble() * 2 - 1) * style.jitter
                let start = max(0, t + j)
                first = min(first, start)
                let vel = Float(0.55 + 0.3 * rng.nextDouble()) * (p < 55 ? 0.8 : 1.0)  // melody a bit louder
                notes.append(PerformedNote(midi: p, start: start, duration: dur, velocity: vel, eventIndex: k))
            }
            eventTimes.append(first)
            if e.isOrnamented && style.playTrills, let top = e.pitches.last {
                // Trill: alternate upper neighbour (a whole step) and main note every 80 ms.
                var tt = first + 0.08
                var upper = true
                while tt < first + dur - 0.08 {
                    notes.append(PerformedNote(midi: upper ? top + 2 : top, start: tt, duration: 0.09,
                                               velocity: 0.5, eventIndex: k))
                    upper.toggle(); tt += 0.08
                }
            }
        }
        duration = (notes.map { $0.start + $0.duration }.max() ?? t) + 1.0
    }
}

/// Additive piano-like synthesizer: 10 partials with slight inharmonicity (stiff strings),
/// higher partials decaying faster, a fast attack and a short hammer "thump". Not a real
/// piano, but it has the properties that matter for the detector: a sharp attack, rich overtones,
/// and notes that ring on (and overlap) after the next attack.
public enum PianoSynth {
    public static func render(_ plan: PerformancePlan, sampleRate: Double = 44_100) -> [Float] {
        let total = Int(plan.duration * sampleRate)
        var out = [Float](repeating: 0, count: total)
        for n in plan.notes {
            let f0 = Pitch.frequency(midi: Double(n.midi))
            let start = Int(n.start * sampleRate)
            let ring = n.duration + 0.4                        // release
            let len = min(total - start, Int(ring * sampleRate))
            guard len > 0 else { continue }
            let B = 0.0004                                      // inharmonicity coefficient
            for h in 1...10 {
                let fh = f0 * Double(h) * sqrt(1 + B * Double(h * h))
                if fh > sampleRate / 2.2 { break }
                let amp = Double(n.velocity) * 0.12 / pow(Double(h), 1.1) * (f0 < 100 && h == 1 ? 0.5 : 1)
                let decay = 1.2 + 0.6 * Double(h) + f0 / 400     // per second
                let w = 2 * Double.pi * fh / sampleRate
                for i in 0..<len {
                    let tt = Double(i) / sampleRate
                    var env = exp(-decay * tt) * min(1, tt / 0.003)
                    if tt > n.duration { env *= exp(-12 * (tt - n.duration)) }   // damper
                    out[start + i] += Float(amp * env * sin(w * Double(i)))
                }
            }
        }
        return out
    }
}

/// Room-noise generators for robustness tests.
public enum NoiseMaker {
    /// Pink-ish noise (Paul Kellet's filter) at the given RMS.
    public static func pink(count: Int, rms: Float, seed: UInt64 = 7) -> [Float] {
        var rng = SplitMix64(seed: seed)
        var b0 = 0.0, b1 = 0.0, b2 = 0.0
        var out = [Float](repeating: 0, count: count)
        for i in 0..<count {
            let w = rng.nextDouble() * 2 - 1
            b0 = 0.99765 * b0 + w * 0.0990460
            b1 = 0.96300 * b1 + w * 0.2965164
            b2 = 0.57000 * b2 + w * 1.0526913
            out[i] = Float(b0 + b1 + b2 + w * 0.1848)
        }
        return normalise(out, rms: rms)
    }

    /// Mains hum (60 Hz + harmonics) plus low HVAC rumble (~25 Hz).
    public static func humAndRumble(count: Int, rms: Float, sampleRate: Double = 44_100, mains: Double = 60) -> [Float] {
        var out = [Float](repeating: 0, count: count)
        for i in 0..<count {
            let t = Double(i) / sampleRate
            out[i] = Float(sin(2 * .pi * mains * t) + 0.5 * sin(2 * .pi * 2 * mains * t + 1)
                           + 0.25 * sin(2 * .pi * 3 * mains * t + 2) + 1.2 * sin(2 * .pi * 25 * t))
        }
        return normalise(out, rms: rms)
    }

    /// Mechanical transients: short broadband clicks (page rustle, pedal/bench knocks).
    public static func clicks(count: Int, perSecond: Double, peak: Float, sampleRate: Double = 44_100, seed: UInt64 = 11) -> [Float] {
        var rng = SplitMix64(seed: seed)
        var out = [Float](repeating: 0, count: count)
        var t = 0.0
        while true {
            t += -log(max(1e-9, rng.nextDouble())) / perSecond
            let s = Int(t * sampleRate)
            if s >= count { break }
            for k in 0..<min(400, count - s) {
                out[s + k] += Float((rng.nextDouble() * 2 - 1) * exp(-Double(k) / 60)) * peak
            }
        }
        return out
    }

    public static func rms(_ x: [Float]) -> Float {
        guard !x.isEmpty else { return 0 }
        return (x.reduce(0) { $0 + $1 * $1 } / Float(x.count)).squareRoot()
    }

    static func normalise(_ x: [Float], rms target: Float) -> [Float] {
        let r = rms(x)
        guard r > 0 else { return x }
        return x.map { $0 * target / r }
    }

    public static func mix(_ a: [Float], _ b: [Float]) -> [Float] {
        var out = a
        for i in 0..<min(a.count, b.count) { out[i] += b[i] }
        return out
    }
}

/// Small deterministic PRNG so tests are reproducible.
public struct SplitMix64: RandomNumberGenerator, Sendable {
    private var state: UInt64
    public init(seed: UInt64) { state = seed }
    public mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
    public mutating func nextDouble() -> Double { Double(next() >> 11) / Double(1 << 53) }
}
