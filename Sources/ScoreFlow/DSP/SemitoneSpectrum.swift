import Foundation
import Accelerate

/// Short-time Fourier transform → "semitone spectrum": one energy value per piano key.
///
/// A plain FFT gives linearly spaced bins (21.5 Hz apart for N = 2048 at 44.1 kHz), but music is
/// logarithmic: a semitone is 1.6 Hz wide at A0 and 240 Hz wide at C8. So we fold the FFT bins
/// into 1 bin per MIDI note (21 = A0 ... 108 = C8, plus a few octaves of overtones above).
/// Low notes are narrower than an FFT bin; they are still recognised through their overtones,
/// which is why the score templates (see `PitchTemplates`) include harmonics.
public final class SemitoneSpectrum {
    public static let lowestMIDI = 21          // A0
    public static let highestMIDI = 120        // up to ~8.4 kHz: room for overtones of high notes
    public static var binCount: Int { highestMIDI - lowestMIDI + 1 }

    public let fftSize: Int
    public let sampleRate: Double
    private let log2n: vDSP_Length
    private let setup: FFTSetup
    private var window: [Float]
    private var windowSum: Float = 1
    private var real: [Float]
    private var imag: [Float]
    private var magnitudes: [Float]
    /// For each FFT bin, which semitone bin it belongs to (-1 = outside the range).
    private var binToSemitone: [Int]

    public init(fftSize: Int = 2048, sampleRate: Double = 44_100) {
        precondition(fftSize.nonzeroBitCount == 1, "FFT size must be a power of two")
        self.fftSize = fftSize
        self.sampleRate = sampleRate
        log2n = vDSP_Length(log2(Double(fftSize)))
        setup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2))!
        window = [Float](repeating: 0, count: fftSize)
        vDSP_hann_window(&window, vDSP_Length(fftSize), Int32(vDSP_HANN_NORM))
        windowSum = window.reduce(0, +)
        real = [Float](repeating: 0, count: fftSize / 2)
        imag = [Float](repeating: 0, count: fftSize / 2)
        magnitudes = [Float](repeating: 0, count: fftSize / 2)
        binToSemitone = (0..<fftSize / 2).map { k in
            let f = Double(k) * sampleRate / Double(fftSize)
            guard f > 20 else { return -1 }
            let midi = Int((69 + 12 * log2(f / 440)).rounded())
            return (SemitoneSpectrum.lowestMIDI...SemitoneSpectrum.highestMIDI).contains(midi)
                ? midi - SemitoneSpectrum.lowestMIDI : -1
        }
    }

    deinit { vDSP_destroy_fftsetup(setup) }

    /// Analyse the most recent `fftSize` samples. `output` receives `binCount` values:
    /// the maximum FFT magnitude falling inside each semitone (or, for semitones narrower than an
    /// FFT bin, the magnitude of the nearest bin).
    public func analyze(_ frame: UnsafePointer<Float>, into output: inout [Float]) {
        if output.count != SemitoneSpectrum.binCount {
            output = [Float](repeating: 0, count: SemitoneSpectrum.binCount)
        }
        var windowed = [Float](repeating: 0, count: fftSize)
        vDSP_vmul(frame, 1, window, 1, &windowed, 1, vDSP_Length(fftSize))
        real.withUnsafeMutableBufferPointer { rp in
            imag.withUnsafeMutableBufferPointer { ip in
                var split = DSPSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
                windowed.withUnsafeBufferPointer { wp in
                    wp.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: fftSize / 2) {
                        vDSP_ctoz($0, 2, &split, 1, vDSP_Length(fftSize / 2))
                    }
                }
                vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                vDSP_zvabs(&split, 1, &magnitudes, 1, vDSP_Length(fftSize / 2))
            }
        }
        // Normalise so a sine of amplitude A reads ≈ A (zrip output is 2× the DFT; divide by Σwindow/2).
        var scale = 1 / windowSum
        vDSP_vsmul(magnitudes, 1, &scale, &magnitudes, 1, vDSP_Length(fftSize / 2))

        for i in output.indices { output[i] = 0 }
        for k in 1..<(fftSize / 2) {
            let s = binToSemitone[k]
            if s >= 0, magnitudes[k] > output[s] { output[s] = magnitudes[k] }
        }
        // Low semitones are narrower than an FFT bin: several share a bin, or have none. Read the
        // spectrum *at the semitone's centre frequency* by linear interpolation between bins, so
        // that A2 (110 Hz) and G2 (98 Hz) still get different values.
        for s in 0..<SemitoneSpectrum.binCount {
            let f = Pitch.frequency(midi: Double(s + SemitoneSpectrum.lowestMIDI))
            let pos = f * Double(fftSize) / sampleRate
            let k = Int(pos)
            guard k >= 1 && k + 1 < fftSize / 2 else { continue }
            if pos > 12 { break }          // above ~260 Hz every semitone has its own bins
            let frac = Float(pos - Double(k))
            output[s] = magnitudes[k] * (1 - frac) + magnitudes[k + 1] * frac
        }
    }
}

/// Expected spectra for a set of piano notes: fundamental + overtones with decaying weights.
/// Matching an observed spectrum against these is how we recognise chords (polyphony)
/// without having to transcribe each note separately.
///
/// Each harmonic is not a single spike: we run a pure sine at that frequency through the *same*
/// `SemitoneSpectrum` the analyzer uses, so the template includes the real spectral leakage
/// (at C3 an FFT bin is ~2.5 semitones wide; a naive one-bin template would not match).
public enum PitchTemplates {
    static let harmonicCount = 8
    /// FFT size of the analyzer's pitch spectrum; templates are computed with the same size.
    public static let fftSize = 4096

    /// Response of the analyzer to one sine, per MIDI note 21...108 and harmonic 1...8,
    /// cached per sample rate (devices run at 44.1 or 48 kHz).
    private static var cache: [Double: [[[Float]]]] = [:]
    private static let lock = NSLock()

    private static func responses(sampleRate sr: Double) -> [[[Float]]] {
        lock.lock(); defer { lock.unlock() }
        if let r = cache[sr] { return r }
        let fft = fftSize
        let spec = SemitoneSpectrum(fftSize: fft, sampleRate: sr)
        var table: [[[Float]]] = []
        var frame = [Float](repeating: 0, count: fft)
        var out: [Float] = []
        for midi in SemitoneSpectrum.lowestMIDI...108 {
            var perHarmonic: [[Float]] = []
            for h in 1...harmonicCount {
                let f = Pitch.frequency(midi: Double(midi)) * Double(h)
                if f > 8000 { perHarmonic.append([]); continue }
                for i in 0..<fft { frame[i] = Float(sin(2 * .pi * f * Double(i) / sr)) }
                frame.withUnsafeBufferPointer { spec.analyze($0.baseAddress!, into: &out) }
                perHarmonic.append(out)
            }
            table.append(perHarmonic)
        }
        cache[sr] = table
        return table
    }

    /// Call once at startup to build the cache off the audio path.
    public static func warmUp(sampleRate: Double = 44_100) { _ = responses(sampleRate: sampleRate) }

    public static func template(for pitches: [Int], sampleRate: Double = 44_100) -> [Float] {
        let responses = responses(sampleRate: sampleRate)
        var t = [Float](repeating: 0, count: SemitoneSpectrum.binCount)
        for p in pitches {
            let row = p - SemitoneSpectrum.lowestMIDI
            guard row >= 0 && row < responses.count else { continue }
            for h in 1...harmonicCount {
                let resp = responses[row][h - 1]
                if resp.isEmpty { continue }
                // Low notes have weak fundamentals on a real piano; lean on their overtones.
                var w = Float(1.0 / pow(Double(h), 0.9))
                if h == 1 && p < 40 { w *= 0.4 }
                for b in t.indices { t[b] += w * resp[b] }
            }
        }
        // Same compression as the observed feature (log1p), so loud and soft partials compare fairly.
        for b in t.indices { t[b] = log1p(20 * t[b]) }
        return t
    }

    /// Spectral flatness (geometric mean / arithmetic mean), 0 = a few sharp peaks (pitched),
    /// 1 = perfectly flat (noise, clicks, knocks). Used to reject mechanical transients.
    public static func flatness(_ x: [Float]) -> Float {
        var logSum: Double = 0, sum: Double = 0
        for v in x {
            let e = Double(v) + 1e-3
            logSum += log(e); sum += e
        }
        let n = Double(x.count)
        return Float(exp(logSum / n) / (sum / n))
    }

    /// Pearson correlation (cosine of the mean-centred vectors). Unlike a plain cosine, a flat
    /// broadband spectrum (noise, a knock on the piano lid) scores ~0 against every chord, and a
    /// chord that is *missing* expected partials is penalised, not just one that has extra ones.
    public static func correlation(_ a: [Float], _ b: [Float]) -> Float {
        let n = min(a.count, b.count)
        guard n > 1 else { return 0 }
        var ma: Float = 0, mb: Float = 0
        vDSP_meanv(a, 1, &ma, vDSP_Length(n))
        vDSP_meanv(b, 1, &mb, vDSP_Length(n))
        var dot: Float = 0, na: Float = 0, nb: Float = 0
        for i in 0..<n {
            let x = a[i] - ma, y = b[i] - mb
            dot += x * y; na += x * x; nb += y * y
        }
        guard na > 1e-12, nb > 1e-12 else { return 0 }
        return dot / (na.squareRoot() * nb.squareRoot())
    }

    public static func cosine(_ a: [Float], _ b: [Float]) -> Float {
        var dot: Float = 0, na: Float = 0, nb: Float = 0
        vDSP_dotpr(a, 1, b, 1, &dot, vDSP_Length(min(a.count, b.count)))
        vDSP_svesq(a, 1, &na, vDSP_Length(a.count))
        vDSP_svesq(b, 1, &nb, vDSP_Length(b.count))
        guard na > 0, nb > 0 else { return 0 }
        return dot / (na.squareRoot() * nb.squareRoot())
    }
}
