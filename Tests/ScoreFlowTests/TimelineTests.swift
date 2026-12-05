import XCTest
@testable import ScoreFlow

final class TimelineTests: XCTestCase {

    private func order(_ s: Score, _ o: PlaybackOptions = .init()) -> [Int] {
        Timeline.flatten(s.measures, options: o).map { $0 + 1 }   // 1-based for readability
    }

    func testNoStructureIsLinear() {
        XCTAssertEqual(order(distinctScore(count: 4)), [1, 2, 3, 4])
    }

    func testSimpleRepeatFromStart() {
        let s = distinctScore(count: 4, structure: [1: ("", XML.bwd)])
        XCTAssertEqual(order(s), [1, 2, 1, 2, 3, 4])
    }

    func testForwardAndBackwardRepeat() {
        let s = distinctScore(count: 5, structure: [1: (XML.fwd, ""), 2: ("", XML.bwd)])
        XCTAssertEqual(order(s), [1, 2, 3, 2, 3, 4, 5])
    }

    func testRepeatTimesThree() {
        let s = distinctScore(count: 3, structure: [1: ("", "<barline location=\"right\"><repeat direction=\"backward\" times=\"3\"/></barline>")])
        XCTAssertEqual(order(s), [1, 2, 1, 2, 1, 2, 3])
    }

    func testFirstAndSecondEndings() {
        // |: 1 2 |1. 3 :|2. 4 | 5
        let s = distinctScore(count: 5, structure: [
            2: (XML.endingStart("1"), XML.endingStop("1") + XML.bwd),
            3: (XML.endingStart("2"), XML.endingStop("2", "discontinue")),
        ])
        XCTAssertEqual(order(s), [1, 2, 3, 1, 2, 4, 5])
        XCTAssertEqual(order(s, PlaybackOptions(takeRepeats: false)), [1, 2, 4, 5], "skip repeats → play the last ending only")
    }

    func testTwoBarFirstEnding() {
        // |: 1 |1. 2 3 :|2. 4 | 5
        let s = distinctScore(count: 5, structure: [
            1: (XML.endingStart("1"), ""),
            2: ("", XML.endingStop("1") + XML.bwd),
            3: (XML.endingStart("2"), XML.endingStop("2")),
        ])
        XCTAssertEqual(order(s), [1, 2, 3, 1, 4, 5])
    }

    func testDaCapoAlFine() {
        // 1 2(Fine) 3 4(D.C.) → 1 2 3 4 1 2
        let s = distinctScore(count: 4, structure: [1: ("", XML.sound("fine=\"yes\"")), 3: ("", XML.sound("dacapo=\"yes\""))])
        XCTAssertEqual(order(s), [1, 2, 3, 4, 1, 2])
    }

    func testDalSegnoAlCodaIgnoresRepeatsAfterJump() {
        // 1 |: 2(segno) 3(To Coda) :| 4(D.S.) 5(Coda) 6
        let s = distinctScore(count: 6, structure: [
            1: (XML.fwd + XML.sound("segno=\"s1\""), ""),
            2: ("", XML.sound("tocoda=\"c1\"") + XML.bwd),
            3: ("", XML.sound("dalsegno=\"s1\"")),
            4: (XML.sound("coda=\"c1\""), ""),
        ])
        XCTAssertEqual(order(s), [1, 2, 3, 2, 3, 4, 2, 3, 5, 6])
    }

    func testOdeToJoyPlayOrderAndTimes() throws {
        let t = Timeline(score: try BundledScores.load(BundledScores.odeToJoy))
        XCTAssertEqual(t.playOrder.map { $0 + 1 }, Array(1...16) + Array(9...16))
        XCTAssertEqual(t.totalBeats, 24 * 4)
        XCTAssertEqual(t.totalSeconds, 24 * 4 * 0.6, accuracy: 1e-9)      // 100 bpm = 0.6 s per beat
        // Bar 1: first event = E4 + C major triad together.
        XCTAssertEqual(t.events[0].pitches, [48, 52, 55, 64])
        XCTAssertEqual(t.events[1].pitches, [64])
        XCTAssertEqual(t.events[1].absoluteSeconds, 0.6, accuracy: 1e-9)
        // Every occurrence has at least one event; the second pass through bar 9 starts at beat 64.
        XCTAssertTrue(t.firstEventOfOccurrence.allSatisfy { $0 != nil })
        let secondBar9 = t.events[t.firstEventOfOccurrence[16]!]
        XCTAssertEqual(secondBar9.measureIndex, 8)
        XCTAssertEqual(secondBar9.absoluteBeat, 64)
    }

    func testTiedNotesProduceNoEventAndChordsGroup() throws {
        let m1 = XML.note("C4", 2) + XML.note("E4", 2, chord: true) + XML.note("G4", 2, extra: "<tie type=\"start\"/>")
        let m2 = XML.note("G4", 2, extra: "<tie type=\"stop\"/>") + XML.note("A4", 2)
        let t = Timeline(score: try MusicXMLParser.parse(data: XML.score([m1, m2])))
        XCTAssertEqual(t.events.map(\.pitches), [[60, 64], [67], [69]])
        XCTAssertEqual(t.events.map(\.absoluteBeat), [0, 2, 6])
        // Bar 2's first *event* is the A4 on beat 3 (beat 1 is a tied continuation).
        XCTAssertEqual(t.firstEventOfOccurrence[1], 2)
    }

    func testGraceNoteMarksNextEventOrnamented() throws {
        let m = XML.note("C4") + "<note><grace/><pitch><step>E</step><octave>4</octave></pitch><type>eighth</type></note>"
            + XML.note("D4") + XML.note("E4") + XML.note("F4")
        let t = Timeline(score: try MusicXMLParser.parse(data: XML.score([m])))
        XCTAssertEqual(t.events.map(\.isOrnamented), [false, true, false, false])
        XCTAssertEqual(t.events.count, 4, "grace notes are not separate score events")
    }
}
