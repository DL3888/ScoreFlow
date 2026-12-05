import XCTest
@testable import ScoreFlow

final class MusicXMLParserTests: XCTestCase {

    func testPitchSpellingAndMIDI() {
        XCTAssertEqual(Pitch(step: "C", octave: 4).midi, 60)
        XCTAssertEqual(Pitch(step: "A", octave: 4).midi, 69)
        XCTAssertEqual(Pitch(step: "A", octave: 0).midi, 21)            // lowest piano key
        XCTAssertEqual(Pitch(step: "C", octave: 8).midi, 108)           // highest piano key
        XCTAssertEqual(Pitch(step: "B", alter: 1, octave: 3).midi, 60)  // B#3 is enharmonic to C4
        XCTAssertEqual(Pitch(step: "C", alter: -1, octave: 4).midi, 59) // Cb4 is enharmonic to B3
        XCTAssertEqual(Pitch(step: "F", alter: 1, octave: 5).name, "F♯5")
        XCTAssertEqual(Pitch.frequency(midi: 69), 440, accuracy: 1e-9)
    }

    func testBundledOdeToJoy() throws {
        let s = try BundledScores.load(BundledScores.odeToJoy)
        XCTAssertEqual(s.title, "Ode to Joy (theme)")
        XCTAssertTrue(s.composer.contains("Beethoven"))
        XCTAssertEqual(s.measures.count, 16)
        XCTAssertEqual(s.staves, 2)
        XCTAssertEqual(s.measures[0].tempoQPM, 100)
        XCTAssertEqual(s.measures[0].time, TimeSignature(4, 4))
        // Bar 1: RH E4 E4 F4 G4, LH C major triad as a whole note.
        let rh = s.measures[0].notes.filter { $0.staff == 1 }.map { $0.pitch!.midi }
        XCTAssertEqual(rh, [64, 64, 65, 67])
        let lh = s.measures[0].notes.filter { $0.staff == 2 }
        XCTAssertEqual(Set(lh.map { $0.pitch!.midi }), [48, 52, 55])
        XCTAssertTrue(lh.allSatisfy { $0.onsetBeats == 0 && $0.durationBeats == 4 })
        // Bar 4: dotted quarter E, eighth D, half D.
        let bar4 = s.measures[3].notes.filter { $0.staff == 1 }
        XCTAssertEqual(bar4.map(\.onsetBeats), [0, 1.5, 2])
        XCTAssertEqual(bar4.map(\.durationBeats), [1.5, 0.5, 2])
        // Structure and engraved page breaks.
        XCTAssertTrue(s.measures[8].repeatForward)
        XCTAssertTrue(s.measures[15].repeatBackward)
        XCTAssertTrue(s.hasEngravedPageBreaks)
        XCTAssertEqual(s.measures.indices.filter { s.measures[$0].newPage }, [6, 12])
        XCTAssertTrue(s.measures.allSatisfy { $0.lengthBeats == 4 })
    }

    func testChordsBackupAndVoices() throws {
        // RH: half-note C-E-G chord then two quarters; LH (after <backup>): whole note C3.
        let m = XML.note("C4", 2) + XML.note("E4", 2, chord: true) + XML.note("G4", 2, chord: true)
            + XML.note("F4") + XML.note("A4")
            + "<backup><duration>4</duration></backup>" + XML.note("C3", 4, extra: "<voice>2</voice><staff>2</staff>")
        let s = try MusicXMLParser.parse(data: XML.score([m]))
        let notes = s.measures[0].notes
        XCTAssertEqual(notes.count, 6)
        XCTAssertEqual(notes.filter { $0.onsetBeats == 0 }.compactMap { $0.pitch?.midi }.sorted(), [48, 60, 64, 67])
        XCTAssertEqual(notes.first { $0.pitch?.midi == 65 }?.onsetBeats, 2)
        XCTAssertEqual(notes.first { $0.pitch?.midi == 69 }?.onsetBeats, 3)
        XCTAssertEqual(notes.first { $0.pitch?.midi == 48 }?.staff, 2)
        XCTAssertEqual(s.measures[0].lengthBeats, 4)
    }

    func testDivisionsAccidentalsTiesGraceAndOrnaments() throws {
        let m1 = XML.note("F#4", 2) + XML.note("Bb3", 2)
            + XML.note("C5", 4, extra: "<tie type=\"start\"/>")
        let m2 = XML.note("C5", 4, extra: "<tie type=\"stop\"/>")
            + "<note><grace/><pitch><step>E</step><octave>5</octave></pitch><type>eighth</type></note>"
            + XML.note("D5", 4, notations: "<ornaments><trill-mark/></ornaments>")
        let s = try MusicXMLParser.parse(data: XML.score([m1, m2], divisions: 2))
        let n1 = s.measures[0].notes
        XCTAssertEqual(n1.map { $0.pitch!.midi }, [66, 58, 72])
        XCTAssertEqual(n1.map(\.durationBeats), [1, 1, 2])
        XCTAssertTrue(n1[2].tieStart)
        let n2 = s.measures[1].notes
        XCTAssertTrue(n2[0].tieStop)
        XCTAssertFalse(n2[0].isAttack, "a tied continuation is not struck again")
        let grace = n2.first { $0.isGrace }!
        XCTAssertEqual(grace.durationBeats, 0)
        XCTAssertEqual(grace.onsetBeats, 2, "grace note sits right before the main note")
        XCTAssertTrue(n2.first { $0.pitch?.midi == 74 }!.isOrnamented)
    }

    func testPickupMeasureLength() throws {
        let pickup = XML.note("G4")                     // one-beat anacrusis
        let s = try MusicXMLParser.parse(data: XML.score([pickup, XML.bar("C5", "D5", "E5", "F5")]))
        XCTAssertEqual(s.measures[0].lengthBeats, 1)
        XCTAssertEqual(s.measures[1].lengthBeats, 4)
    }

    func testThreeFourAndSixEight() throws {
        let s = try MusicXMLParser.parse(data: XML.score([XML.note("C4") + XML.note("D4") + XML.note("E4")], time: (3, 4)))
        XCTAssertEqual(s.measures[0].time.quarterLength, 3)
        XCTAssertEqual(TimeSignature(6, 8).quarterLength, 3)
        XCTAssertEqual(TimeSignature(2, 2).quarterLength, 4)
    }

    func testMultiplePartsAreMerged() throws {
        let xml = """
        <score-partwise version="4.0"><part-list>
        <score-part id="P1"><part-name>Violin</part-name></score-part>
        <score-part id="P2"><part-name>Piano</part-name></score-part></part-list>
        <part id="P1"><measure number="1"><attributes><divisions>1</divisions></attributes>\(XML.note("A4", 4))</measure></part>
        <part id="P2"><measure number="1"><attributes><divisions>1</divisions></attributes>\(XML.note("C3", 4))</measure></part>
        </score-partwise>
        """
        let s = try MusicXMLParser.parse(data: Data(xml.utf8))
        XCTAssertEqual(s.measures.count, 1)
        XCTAssertEqual(Set(s.measures[0].notes.map { $0.pitch!.midi }), [69, 48])
        XCTAssertEqual(s.staves, 2)
    }

    func testErrors() {
        XCTAssertThrowsError(try MusicXMLParser.parse(data: Data("<html><body/></html>".utf8))) {
            XCTAssertEqual($0 as? MusicXMLError, .notMusicXML)
        }
        XCTAssertThrowsError(try MusicXMLParser.parse(data: Data([0x50, 0x4B, 0x03, 0x04, 0, 0]))) {
            XCTAssertEqual($0 as? MusicXMLError, .compressedNotSupported)
        }
        XCTAssertThrowsError(try MusicXMLParser.parse(data: Data("<score-partwise><part".utf8)))
        XCTAssertThrowsError(try MusicXMLParser.parse(data: Data("<score-partwise version=\"4.0\"></score-partwise>".utf8))) {
            XCTAssertEqual($0 as? MusicXMLError, .noMeasures)
        }
    }
}
