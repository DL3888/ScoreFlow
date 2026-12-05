import Foundation

// MARK: - Pitch

/// A written pitch, spelled the way MusicXML spells it (step + alter + octave).
/// We keep the spelling (F# vs Gb) for display, and derive the MIDI number for matching.
public struct Pitch: Hashable, Codable, Sendable {
    public var step: String      // "C" ... "B"
    public var alter: Int        // -2 ... +2 (flats / sharps)
    public var octave: Int       // scientific pitch notation: middle C = C4

    public init(step: String, alter: Int = 0, octave: Int) {
        self.step = step.uppercased()
        self.alter = alter
        self.octave = octave
    }

    private static let stepSemitones: [String: Int] = ["C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11]

    /// MIDI note number (middle C = 60, A4 = 69). Note B#3 == C4 == 60, as on a piano.
    public var midi: Int { (octave + 1) * 12 + (Pitch.stepSemitones[step] ?? 0) + alter }

    /// Diatonic position (C0 = 0, D0 = 1 ...), used to place noteheads on a staff.
    public var diatonicIndex: Int {
        let order = ["C", "D", "E", "F", "G", "A", "B"]
        return octave * 7 + (order.firstIndex(of: step) ?? 0)
    }

    public var name: String {
        let acc: String
        switch alter {
        case 2: acc = "𝄪"
        case 1: acc = "♯"
        case -1: acc = "♭"
        case -2: acc = "𝄫"
        default: acc = ""
        }
        return "\(step)\(acc)\(octave)"
    }

    /// Spell a MIDI number with sharps (used only for debug output of *heard* notes,
    /// where we have no key context).
    public static func nameForMIDI(_ midi: Int) -> String {
        let names = ["C", "C♯", "D", "D♯", "E", "F", "F♯", "G", "G♯", "A", "A♯", "B"]
        return "\(names[((midi % 12) + 12) % 12])\(midi / 12 - 1)"
    }

    /// Equal-temperament frequency, A4 = 440 Hz.
    public static func frequency(midi: Double) -> Double { 440.0 * pow(2.0, (midi - 69.0) / 12.0) }
}

// MARK: - Notes and measures

public struct ScoreNote: Hashable, Codable, Sendable {
    /// nil for rests.
    public var pitch: Pitch?
    /// Onset inside the measure, in quarter-note beats.
    public var onsetBeats: Double
    /// Written duration in quarter-note beats (0 for grace notes).
    public var durationBeats: Double
    public var staff: Int = 1
    public var voice: Int = 1
    /// This note continues a tied note: it is NOT re-struck, so it produces no onset.
    public var tieStop = false
    public var tieStart = false
    public var isGrace = false
    /// Trill, mordent, turn or tremolo: produces extra onsets the score does not list.
    public var isOrnamented = false
    /// Written duration type ("quarter", "eighth"...) for rendering.
    public var type: String?
    public var dots = 0
    /// The accidental printed in the score, if any (MusicXML <accidental>).
    public var printedAccidental: String?

    public var isRest: Bool { pitch == nil }
    /// True when this note is actually struck (what the microphone can hear as an onset).
    public var isAttack: Bool { pitch != nil && !tieStop }

    public init(pitch: Pitch?, onsetBeats: Double, durationBeats: Double, staff: Int = 1, voice: Int = 1) {
        self.pitch = pitch
        self.onsetBeats = onsetBeats
        self.durationBeats = durationBeats
        self.staff = staff
        self.voice = voice
    }
}

public struct TimeSignature: Hashable, Codable, Sendable {
    public var beats: Int
    public var beatType: Int
    public init(_ beats: Int, _ beatType: Int) { self.beats = beats; self.beatType = beatType }
    /// Nominal measure length in quarter notes (3/4 → 3, 6/8 → 3, 2/2 → 4).
    public var quarterLength: Double { Double(beats) * 4.0 / Double(beatType) }
}

/// Volta bracket ("1." / "2." endings) attached to a measure.
public struct Ending: Hashable, Codable, Sendable {
    public enum Kind: String, Codable, Sendable { case start, stop, discontinue }
    public var numbers: [Int]
    public var kind: Kind
}

public struct Measure: Hashable, Codable, Sendable {
    /// 0-based position in the written score.
    public var index: Int
    /// The printed measure number ("0" for a pickup, "12a"...).
    public var number: String
    public var notes: [ScoreNote] = []
    public var time: TimeSignature
    /// Key signature as number of sharps (+) or flats (-).
    public var keyFifths: Int
    /// Tempo in quarter notes per minute in effect at the start of this measure.
    public var tempoQPM: Double
    /// Actual length in quarter notes (pickup measures are shorter than the time signature).
    public var lengthBeats: Double

    // Structure (used to flatten repeats into a single play order).
    public var repeatForward = false
    public var repeatBackward = false
    public var repeatTimes = 2
    public var endingStart: Ending?
    public var endingStop: Ending?
    public var segno = false
    public var coda = false          // jump target of "To Coda"
    public var toCoda = false        // "To Coda" jump point
    public var fine = false
    public var daCapo = false
    public var dalSegno = false

    // Layout hints from the engraver (MusicXML <print>).
    public var newPage = false
    public var newSystem = false

    public init(index: Int, number: String, time: TimeSignature, keyFifths: Int, tempoQPM: Double, lengthBeats: Double) {
        self.index = index
        self.number = number
        self.time = time
        self.keyFifths = keyFifths
        self.tempoQPM = tempoQPM
        self.lengthBeats = lengthBeats
    }
}

public struct Score: Hashable, Codable, Sendable {
    public var title: String
    public var composer: String
    public var measures: [Measure]
    public var staves: Int

    public init(title: String, composer: String, measures: [Measure], staves: Int) {
        self.title = title
        self.composer = composer
        self.measures = measures
        self.staves = staves
    }

    /// True if the engraver marked page breaks (so pages match the printed PDF).
    public var hasEngravedPageBreaks: Bool { measures.dropFirst().contains { $0.newPage } }
}
