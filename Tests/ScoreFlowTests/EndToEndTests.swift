import XCTest
@testable import ScoreFlow

/// Full pipeline on synthesised audio: notes → audio → analyzer → follower → page turns.
final class EndToEndTests: XCTestCase {

    private func evaluate(_ name: String, style: PerformancePlan.Style = .init(), noise: (([Float]) -> [Float])? = nil,
                          analyzer: AudioAnalyzer.Settings = .init()) throws -> EvaluationResult {
        let score = try BundledScores.load(name)
        let t = Timeline(score: score)
        let plan = PerformancePlan(timeline: t, style: style)
        var audio = PianoSynth.render(plan)
        if let noise { audio = noise(audio) }
        return Evaluator.run(timeline: t, layout: PageLayout(score: score), plan: plan, audio: audio, analyzer: analyzer)
    }

    func testMonophonicScaleCleanAudio() throws {
        let r = try evaluate(BundledScores.scale)
        XCTAssertEqual(r.eventsMatchedCorrectly, r.events)
        XCTAssertEqual(r.wrongMatches, 0)
        XCTAssertTrue(r.allTurnsCorrect, "turns: \(r.actualTurns)")
    }

    func testPolyphonicOdeToJoyWithRubatoTurnsEveryPageCorrectly() throws {
        var style = PerformancePlan.Style()
        style.rubatoDepth = 0.2
        style.seed = 42
        let r = try evaluate(BundledScores.odeToJoy, style: style)
        XCTAssertGreaterThan(r.accuracy, 0.95, "matched \(r.eventsMatchedCorrectly)/\(r.events)")
        XCTAssertEqual(r.expectedTurns.count, 4)
        XCTAssertTrue(r.allTurnsCorrect, "turns: \(r.actualTurns)")
        let worst = r.actualTurns.map(\.latency).max() ?? 1
        XCTAssertLessThan(worst, 0.2, "detection-to-turn latency")
    }

    func testOdeToJoyInRoomNoise() throws {
        let r = try evaluate(BundledScores.odeToJoy) { audio in
            let n = audio.count
            let signalRMS = NoiseMaker.rms(audio)
            // Pink noise 20 dB below the music + mains hum/HVAC rumble 6 dB below + clicks.
            var noisy = NoiseMaker.mix(audio, NoiseMaker.pink(count: n, rms: signalRMS * 0.1))
            noisy = NoiseMaker.mix(noisy, NoiseMaker.humAndRumble(count: n, rms: signalRMS * 0.5))
            return NoiseMaker.mix(noisy, NoiseMaker.clicks(count: n, perSecond: 0.5, peak: 0.2))
        }
        XCTAssertGreaterThan(r.accuracy, 0.9, "matched \(r.eventsMatchedCorrectly)/\(r.events)")
        XCTAssertTrue(r.allTurnsCorrect, "turns: \(r.actualTurns)")
    }

    func testFastTempo() throws {
        var style = PerformancePlan.Style()
        style.tempoScale = 1.4          // 140 bpm quarter notes, eighths at 214 ms
        let r = try evaluate(BundledScores.odeToJoy, style: style)
        XCTAssertTrue(r.allTurnsCorrect, "turns: \(r.actualTurns)")
    }
}

/// The recording bundled with the app (AAC-compressed sampled piano + noise) must be followed
/// to the end with every page turn, exactly as the app's demo mode does it.
final class DemoRecordingTests: XCTestCase {
    func testBundledDemoRecordingTurnsAllPages() throws {
        let url = try XCTUnwrap(BundledScores.demoRecordingURL)
        let (samples, sr) = try AudioFileLoader.loadMono(url: url)
        XCTAssertEqual(sr, 44_100)
        let score = try BundledScores.load(BundledScores.odeToJoy)
        let t = Timeline(score: score)
        let session = PerformanceSession(timeline: t, layout: PageLayout(score: score))
        var turns: [Int] = []
        var k = 0
        while k < samples.count {
            for u in session.process(Array(samples[k..<min(k + 256, samples.count)])) { if let p = u.turnToPage { turns.append(p) } }
            k += 256
        }
        XCTAssertEqual(turns, [1, 2, 1, 2])
        XCTAssertEqual(session.follower.position.eventIndex, t.events.count - 1)
    }
}
