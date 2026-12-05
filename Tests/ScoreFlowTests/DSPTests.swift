import XCTest
@testable import ScoreFlow

final class DSPTests: XCTestCase {
    let sr = 44_100.0

    private func sine(_ f: Double, seconds: Double, amp: Float = 0.5) -> [Float] {
        (0..<Int(seconds * sr)).map { amp * Float(sin(2 * .pi * f * Double($0) / sr)) }
    }

    private func db(_ x: Double) -> Double { 20 * log10(x) }

    func testBandFilterResponse() {
        let f = PianoBandFilter(sampleRate: sr)
        XCTAssertLessThan(db(f.magnitude(at: 20, sampleRate: sr)), -24, "rumble at 20 Hz is cut")
        XCTAssertLessThan(db(f.magnitude(at: 60, sampleRate: sr)), -30, "mains hum is notched")
        XCTAssertLessThan(db(f.magnitude(at: 120, sampleRate: sr)), -30, "2nd mains harmonic is notched")
        XCTAssertGreaterThan(db(f.magnitude(at: 261.63, sampleRate: sr)), -1, "middle C passes")
        XCTAssertGreaterThan(db(f.magnitude(at: 440, sampleRate: sr)), -0.5)
        XCTAssertGreaterThan(db(f.magnitude(at: 2093, sampleRate: sr)), -1, "C7 passes")
        XCTAssertGreaterThan(db(f.magnitude(at: 110, sampleRate: sr)), -3, "A2 (between the notches) passes")
        XCTAssertLessThan(db(f.magnitude(at: 12_000, sampleRate: sr)), -15, "hiss is cut")
    }

    func testBandFilterOnRealSignal() {
        var f = PianoBandFilter(sampleRate: sr)
        var rumble = sine(25, seconds: 1)
        var note = sine(440, seconds: 1)
        f.process(&rumble)
        var f2 = PianoBandFilter(sampleRate: sr)
        f2.process(&note)
        // Ignore the first 0.2 s (filter settling).
        let r = NoiseMaker.rms(Array(rumble[8820...])), n = NoiseMaker.rms(Array(note[8820...]))
        let sineRMS: Float = 0.5 / Float(2).squareRoot()
        XCTAssertLessThan(r, sineRMS * 0.12, "25 Hz rumble attenuated by more than 18 dB")
        XCTAssertEqual(n, sineRMS, accuracy: 0.02)
    }

    func testSemitoneSpectrumFindsTheNote() {
        let s = SemitoneSpectrum(fftSize: 2048, sampleRate: sr)
        for midi in [45, 57, 60, 69, 81, 96] {
            let x = sine(Pitch.frequency(midi: Double(midi)), seconds: 0.1)
            var out: [Float] = []
            x.withUnsafeBufferPointer { s.analyze($0.baseAddress!, into: &out) }
            let peak = out.indices.max { out[$0] < out[$1] }! + SemitoneSpectrum.lowestMIDI
            XCTAssertEqual(peak, midi, "sine at MIDI \(midi)")
            XCTAssertEqual(out.max()!, 0.5, accuracy: 0.1, "amplitude is normalised: a 0.5 sine reads ≈ 0.5")
        }
    }

    func testTemplatesSeparateChordsFromWrongChords() {
        let corr = PitchTemplates.correlation
        let cMajor = PitchTemplates.template(for: [48, 52, 55, 64])     // C3 E3 G3 + E4
        XCTAssertEqual(corr(cMajor, cMajor), 1, accuracy: 1e-5)
        // G major (B2 D3 G3 + D4) shares G3 with it, so some correlation is expected, but clearly less.
        XCTAssertLessThan(corr(cMajor, PitchTemplates.template(for: [47, 50, 55, 62])), 0.7)  // measured 0.63; a correct match on real audio scores ≥ 0.7
        XCTAssertLessThan(corr(PitchTemplates.template(for: [60]), PitchTemplates.template(for: [62])), 0.3,
                          "C4 vs D4: neighbouring notes look different")
        XCTAssertLessThan(corr(PitchTemplates.template(for: [69]), PitchTemplates.template(for: [70])), 0.3,
                          "A4 vs B♭4: a semitone apart")
        // An octave shares every other harmonic (inevitable), but is still below identity.
        XCTAssertLessThan(corr(PitchTemplates.template(for: [60]), PitchTemplates.template(for: [72])), 0.8)
        // A flat spectrum (broadband noise) correlates with nothing.
        XCTAssertEqual(corr(cMajor, [Float](repeating: 1, count: cMajor.count)), 0, accuracy: 1e-6)
    }

    /// Synthesised scale: one onset per note, within 25 ms of the truth, nothing else.
    func testOnsetDetectionOnSynthesisedScale() throws {
        let t = Timeline(score: try BundledScores.load(BundledScores.scale))
        let plan = PerformancePlan(timeline: t)
        let audio = PianoSynth.render(plan)
        let a = AudioAnalyzer()
        var obs: [OnsetObservation] = []
        for k in stride(from: 0, to: audio.count, by: 256) {
            obs += a.process(Array(audio[k..<min(k + 256, audio.count)]))
        }
        XCTAssertEqual(obs.count, plan.eventTimes.count, "one onset per note")
        for (o, truth) in zip(obs, plan.eventTimes) {
            XCTAssertEqual(o.time, truth, accuracy: 0.025)
            XCTAssertLessThan(o.decisionTime - truth, 0.08, "detection latency")
        }
    }

    func testClicksAloneDoNotMatchNotes() throws {
        // Broadband transients produce onsets, but their spectrum does not look like a pitch.
        let clicks = NoiseMaker.clicks(count: Int(sr * 4), perSecond: 3, peak: 0.3)
        let a = AudioAnalyzer()
        var obs: [OnsetObservation] = []
        for k in stride(from: 0, to: clicks.count, by: 256) { obs += a.process(Array(clicks[k..<min(k + 256, clicks.count)])) }
        let tmpl = PitchTemplates.template(for: [60])
        for o in obs { XCTAssertLessThan(PitchTemplates.correlation(o.newEnergy, tmpl), 0.45) }
    }

    func testArbitraryBufferSizesGiveSameResult() throws {
        let t = Timeline(score: try BundledScores.load(BundledScores.scale))
        let audio = PianoSynth.render(PerformancePlan(timeline: t))
        func run(_ size: Int) -> [Double] {
            let a = AudioAnalyzer()
            var o: [OnsetObservation] = []
            for k in stride(from: 0, to: audio.count, by: size) { o += a.process(Array(audio[k..<min(k + size, audio.count)])) }
            return o.map(\.time)
        }
        XCTAssertEqual(run(256), run(1000))
        XCTAssertEqual(run(256), run(4096))
    }
}
