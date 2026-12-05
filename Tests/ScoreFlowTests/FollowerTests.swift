import XCTest
@testable import ScoreFlow

/// Score-following logic with *synthetic observations* (spectra built from templates), so these
/// tests isolate the alignment algorithm from the audio front-end.
final class FollowerTests: XCTestCase {

    private func ode() throws -> Timeline { Timeline(score: try BundledScores.load(BundledScores.odeToJoy)) }

    func testPerfectPerformanceVisitsEveryEvent() throws {
        let t = try ode()
        let f = ScoreFollower(timeline: t)
        for e in t.events {
            let r = f.process(observation(e.pitches, at: e.absoluteSeconds, noise: 0.05))
            XCTAssertEqual(r.outcome, .advanced(skipped: 0), "event \(e.id)")
        }
        XCTAssertEqual(f.position.eventIndex, t.events.count - 1)
        XCTAssertEqual(f.position.occurrence, 23)
    }

    func testRubatoAndTempoChangeAreFollowed() throws {
        let t = try ode()
        let f = ScoreFollower(timeline: t)
        // Start 30 % slower, accelerate to 20 % faster, with a ritardando at the end.
        var time = 0.0
        for (k, e) in t.events.enumerated() {
            if k > 0 {
                let gap = e.absoluteSeconds - t.events[k - 1].absoluteSeconds
                let progress = Double(k) / Double(t.events.count)
                let factor = progress < 0.85 ? 1.3 - 0.5 * progress / 0.85 : 0.8 + 2 * (progress - 0.85)
                time += gap * factor
            }
            f.process(observation(e.pitches, at: time, noise: 0.05))
        }
        XCTAssertEqual(f.position.eventIndex, t.events.count - 1)
    }

    func testRecoversFromMissedNotes() throws {
        let t = try ode()
        let f = ScoreFollower(timeline: t)
        var rng = SplitMix64(seed: 3)
        var missed = 0
        for e in t.events {
            if rng.nextDouble() < 0.15 && e.id > 0 && e.id < t.events.count - 1 { missed += 1; continue }   // detector missed it
            f.process(observation(e.pitches, at: e.absoluteSeconds, noise: 0.05))
        }
        XCTAssertGreaterThan(missed, 5)
        XCTAssertEqual(f.position.eventIndex, t.events.count - 1)
    }

    func testIgnoresWrongNotesAndNoise() throws {
        let t = try ode()
        let f = ScoreFollower(timeline: t)
        for e in t.events.prefix(10) {
            f.process(observation(e.pitches, at: e.absoluteSeconds, noise: 0.05))
            // A stray wrong note (F#1 + C#7: nowhere near the score) between every note.
            let r = f.process(observation([30, 97], at: e.absoluteSeconds + 0.25))
            if case .advanced = r.outcome { XCTFail("wrong note advanced the follower") }
            // Pure noise, no pitch structure.
            let noise = OnsetObservation(time: e.absoluteSeconds + 0.3, decisionTime: 0,
                                         newEnergy: (0..<SemitoneSpectrum.binCount).map { _ in 1 }, strength: 5, level: 0.1)
            if case .advanced = f.process(noise).outcome { XCTFail("noise advanced the follower") }
        }
        XCTAssertEqual(f.position.eventIndex, 9)
    }

    func testLocalWindowPreventsTeleporting() throws {
        let t = try ode()
        let f = ScoreFollower(timeline: t)
        // Play bar 1, then the material of bar 11 (B section): it is outside current+2 → ignored.
        for e in t.events where e.occurrence == 0 { f.process(observation(e.pitches, at: e.absoluteSeconds)) }
        let bar11 = t.events.filter { $0.occurrence == 10 }
        for (k, e) in bar11.enumerated() {
            let r = f.process(observation(e.pitches, at: 3 + Double(k) * 0.6))
            if case .advanced = r.outcome, f.position.occurrence > 2 { XCTFail("jumped outside the window") }
        }
        XCTAssertLessThanOrEqual(f.position.occurrence, 2)
    }

    func testRepeatedPassagesAreDisambiguatedByOrder() throws {
        // Bars 1 and 5 are identical; bar 13 too. The follower must not confuse them.
        let t = try ode()
        let f = ScoreFollower(timeline: t)
        var occurrences: [Int] = []
        for e in t.events {
            f.process(observation(e.pitches, at: e.absoluteSeconds, noise: 0.05))
            occurrences.append(f.position.occurrence)
        }
        XCTAssertEqual(occurrences, t.events.map(\.occurrence))
    }

    func testTrillDoesNotPushTheFollowerForward() throws {
        // C4 (trill, half note) D4 E4 | F4 G4 A4 B4
        let m1 = XML.note("C4", 2, notations: "<ornaments><trill-mark/></ornaments>") + XML.note("D4") + XML.note("E4")
        let t = Timeline(score: try MusicXMLParser.parse(data: XML.score([m1, XML.bar("F4", "G4", "A4", "B4")], tempo: 60)))
        XCTAssertTrue(t.events[0].isOrnamented)
        let f = ScoreFollower(timeline: t)
        f.process(observation([60], at: 0))
        // Trill: D4 C4 D4 C4 ... for 1.5 s. D4 is also the NEXT note of the score: the trap.
        var time = 0.1
        var upper = true
        while time < 1.5 {
            f.process(observation([upper ? 62 : 60], at: time, noise: 0.05))
            upper.toggle(); time += 0.1
        }
        XCTAssertEqual(f.position.eventIndex, 0, "still on the trilled note")
        f.process(observation([62], at: 2.0))
        XCTAssertEqual(f.position.eventIndex, 1)
    }

    func testDuplicateDetectionOfSameChordIsIgnored() throws {
        let t = try ode()
        let f = ScoreFollower(timeline: t)
        f.process(observation(t.events[0].pitches, at: 0))
        let r = f.process(observation(t.events[0].pitches, at: 0.05))
        XCTAssertEqual(r.outcome, .repeatedCurrent)
        XCTAssertEqual(f.position.eventIndex, 0)
    }

    func testTempoEstimateConverges() throws {
        let t = try ode()
        let f = ScoreFollower(timeline: t)
        for e in t.events.prefix(30) { f.process(observation(e.pitches, at: e.absoluteSeconds * 100 / 80)) }  // played at 80 bpm
        XCTAssertEqual(f.position.tempoQPM, 80, accuracy: 4)
    }
}
