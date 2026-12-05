import Foundation
@testable import ScoreFlow

/// Tiny MusicXML builder for tests: each measure is raw inner XML.
enum XML {
    static func score(_ measures: [String], divisions: Int = 1, time: (Int, Int) = (4, 4), tempo: Int = 120) -> Data {
        var body = ""
        for (i, m) in measures.enumerated() {
            body += "<measure number=\"\(i + 1)\">"
            if i == 0 {
                body += "<attributes><divisions>\(divisions)</divisions><key><fifths>0</fifths></key>"
                    + "<time><beats>\(time.0)</beats><beat-type>\(time.1)</beat-type></time></attributes>"
                    + "<direction><direction-type><words>Allegro</words></direction-type><sound tempo=\"\(tempo)\"/></direction>"
            }
            body += m + "</measure>"
        }
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE score-partwise PUBLIC "-//Recordare//DTD MusicXML 4.0 Partwise//EN" "http://www.musicxml.org/dtds/partwise.dtd">
        <score-partwise version="4.0"><work><work-title>Test</work-title></work>
        <part-list><score-part id="P1"><part-name>Piano</part-name></score-part></part-list>
        <part id="P1">\(body)</part></score-partwise>
        """
        return Data(xml.utf8)
    }

    static func note(_ p: String, _ dur: Int = 1, chord: Bool = false, extra: String = "", notations: String = "") -> String {
        let step = String(p.first!)
        let octave = String(p.last!)
        let mid = p.dropFirst().dropLast()
        let alter = mid == "#" ? "<alter>1</alter>" : (mid == "b" ? "<alter>-1</alter>" : "")
        let n = notations.isEmpty ? "" : "<notations>\(notations)</notations>"
        return "<note>\(chord ? "<chord/>" : "")<pitch><step>\(step)</step>\(alter)<octave>\(octave)</octave></pitch>"
            + "<duration>\(dur)</duration>\(extra)<type>quarter</type>\(n)</note>"
    }

    static func rest(_ dur: Int = 1) -> String { "<note><rest/><duration>\(dur)</duration></note>" }

    /// A measure of four quarter notes.
    static func bar(_ a: String, _ b: String, _ c: String, _ d: String) -> String {
        note(a) + note(b) + note(c) + note(d)
    }

    static let fwd = "<barline location=\"left\"><repeat direction=\"forward\"/></barline>"
    static let bwd = "<barline location=\"right\"><repeat direction=\"backward\"/></barline>"
    static func endingStart(_ n: String) -> String { "<barline location=\"left\"><ending number=\"\(n)\" type=\"start\"/></barline>" }
    static func endingStop(_ n: String, _ type: String = "stop") -> String { "<barline location=\"right\"><ending number=\"\(n)\" type=\"\(type)\"/></barline>" }
    static func sound(_ attr: String) -> String { "<direction><direction-type><words>x</words></direction-type><sound \(attr)/></direction>" }
}

/// A score of `count` 4/4 measures, measure k = four quarter notes starting at MIDI 48 + k
/// (distinct pitches per measure so that misalignment is visible).
func distinctScore(count: Int, structure: [Int: (start: String, end: String)] = [:]) -> Score {
    let names = ["C", "D", "E", "F", "G", "A", "B"]
    var ms: [String] = []
    for k in 0..<count {
        let base = k % 7
        let oct = 3 + (k / 7) % 3
        let notes = (0..<4).map { "\(names[(base + $0) % 7])\(oct + (base + $0) / 7)" }
        let s = structure[k]
        ms.append((s?.start ?? "") + XML.bar(notes[0], notes[1], notes[2], notes[3]) + (s?.end ?? ""))
    }
    return try! MusicXMLParser.parse(data: XML.score(ms))
}

/// Fake an onset observation that "sounds like" the given pitches.
func observation(_ pitches: [Int], at time: Double, noise: Float = 0, seed: UInt64 = 1) -> OnsetObservation {
    var f = PitchTemplates.template(for: pitches)
    var rng = SplitMix64(seed: seed &+ UInt64(time * 1000))
    if noise > 0 { for i in f.indices { f[i] += Float(rng.nextDouble()) * noise } }
    return OnsetObservation(time: time, decisionTime: time + 0.03, newEnergy: f, strength: 10, level: 0.5)
}
