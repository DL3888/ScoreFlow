import Foundation

/// A second-order IIR filter ("biquad"), coefficients from the RBJ Audio EQ Cookbook.
///
///     y[n] = b0·x[n] + b1·x[n-1] + b2·x[n-2] − a1·y[n-1] − a2·y[n-2]
///
/// Each biquad costs 5 multiplies per sample, so a whole filter chain runs comfortably on
/// every 256-sample buffer.
public struct Biquad: Sendable {
    public enum Kind: Sendable { case highPass, lowPass, notch }

    private var b0 = 1.0, b1 = 0.0, b2 = 0.0, a1 = 0.0, a2 = 0.0
    private var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0
    public let kind: Kind
    public let frequency: Double
    public let q: Double

    public init(_ kind: Kind, frequency: Double, q: Double = 0.7071, sampleRate: Double) {
        self.kind = kind
        self.frequency = frequency
        self.q = q
        let w0 = 2 * Double.pi * frequency / sampleRate
        let cosw = cos(w0), alpha = sin(w0) / (2 * q)
        var nb0, nb1, nb2: Double
        switch kind {
        case .lowPass:
            nb0 = (1 - cosw) / 2; nb1 = 1 - cosw; nb2 = (1 - cosw) / 2
        case .highPass:
            nb0 = (1 + cosw) / 2; nb1 = -(1 + cosw); nb2 = (1 + cosw) / 2
        case .notch:
            nb0 = 1; nb1 = -2 * cosw; nb2 = 1
        }
        let a0 = 1 + alpha
        b0 = nb0 / a0; b1 = nb1 / a0; b2 = nb2 / a0
        a1 = (-2 * cosw) / a0; a2 = (1 - alpha) / a0
    }

    @inline(__always)
    public mutating func process(_ x: Double) -> Double {
        let y = b0 * x + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
        x2 = x1; x1 = x; y2 = y1; y1 = y
        return y
    }

    public mutating func reset() { x1 = 0; x2 = 0; y1 = 0; y2 = 0 }

    /// Theoretical magnitude response |H(e^jw)| at `f` Hz (used by tests and the README).
    public func magnitude(at f: Double, sampleRate: Double) -> Double {
        let w = 2 * Double.pi * f / sampleRate
        // H = (b0 + b1 z^-1 + b2 z^-2) / (1 + a1 z^-1 + a2 z^-2), z = e^jw
        let c1 = cos(w), s1 = sin(w), c2 = cos(2 * w), s2 = sin(2 * w)
        let nr = b0 + b1 * c1 + b2 * c2, ni = -(b1 * s1 + b2 * s2)
        let dr = 1 + a1 * c1 + a2 * c2, di = -(a1 * s1 + a2 * s2)
        return sqrt((nr * nr + ni * ni) / (dr * dr + di * di))
    }
}

/// The "piano isolation" pre-filter: a band-pass made of cascaded biquads plus mains-hum notches.
///
/// * High-pass (2 × 2nd order = 24 dB/octave) at 45 Hz: removes HVAC rumble, footsteps,
///   desk/stand handling noise. Piano notes below ~A1 lose some fundamental, but the
///   tracker matches their upper partials, which are much stronger on a real piano anyway.
/// * Low-pass (2nd order) at 5 kHz: removes hiss and key/mechanism clicks above the region
///   where piano partials carry pitch information. (The top note C8 is 4186 Hz.)
/// * Notches at the mains frequency and its 2nd harmonic (60/120 Hz in North America).
public struct PianoBandFilter: Sendable {
    public struct Settings: Hashable, Codable, Sendable {
        public var highPassHz = 45.0
        public var lowPassHz = 5000.0
        public var mainsHz: Double? = 60.0
        public init() {}
        public init(highPassHz: Double, lowPassHz: Double, mainsHz: Double?) {
            self.highPassHz = highPassHz; self.lowPassHz = lowPassHz; self.mainsHz = mainsHz
        }
    }

    private var stages: [Biquad]
    public let settings: Settings

    public init(settings: Settings = Settings(), sampleRate: Double) {
        self.settings = settings
        var s: [Biquad] = [
            Biquad(.highPass, frequency: settings.highPassHz, q: 0.5412, sampleRate: sampleRate), // Butterworth 4th order
            Biquad(.highPass, frequency: settings.highPassHz, q: 1.3066, sampleRate: sampleRate),
            Biquad(.lowPass, frequency: settings.lowPassHz, sampleRate: sampleRate),
        ]
        if let mains = settings.mainsHz {
            s.append(Biquad(.notch, frequency: mains, q: 30, sampleRate: sampleRate))
            s.append(Biquad(.notch, frequency: mains * 2, q: 30, sampleRate: sampleRate))
        }
        stages = s
    }

    public mutating func process(_ buffer: inout [Float]) {
        for i in buffer.indices {
            var v = Double(buffer[i])
            for k in stages.indices { v = stages[k].process(v) }
            buffer[i] = Float(v)
        }
    }

    public func magnitude(at f: Double, sampleRate: Double) -> Double {
        stages.reduce(1.0) { $0 * $1.magnitude(at: f, sampleRate: sampleRate) }
    }
}
