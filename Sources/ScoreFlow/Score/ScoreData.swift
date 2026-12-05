import Foundation

/// Represents a single musical note with pitch and timing information
struct ScoreNote: Identifiable, Equatable {
    let id = UUID()
    let midiNoteNumber: Int        // MIDI note number (60 = middle C)
    let timestampSeconds: Double   // Offset from start of measure in seconds
    let durationSeconds: Double    // Note duration in seconds
    let isOrnament: Bool           // True if note represents a trill/tremolo/ornament

    init(midiNoteNumber: Int, timestampSeconds: Double, durationSeconds: Double, isOrnament: Bool = false) {
        self.midiNoteNumber = midiNoteNumber
        self.timestampSeconds = timestampSeconds
        self.durationSeconds = durationSeconds
        self.isOrnament = isOrnament
    }

    var pitchName: String {
        let noteNames = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
        let octave = (midiNoteNumber / 12) - 1
        let noteIndex = midiNoteNumber % 12
        return "\(noteNames[noteIndex])\(octave)"
    }
}

/// Represents a measure containing an array of ScoreNotes
struct Measure {
    let number: Int
    let notes: [ScoreNote]
    let timeSignature: (Int, Int)  // Beats per measure, beat value
    let tempoBPM: Double           // Beats per minute

    var durationSeconds: Double {
        guard !notes.isEmpty else { return 0 }
        let lastNote = notes.last!
        return lastNote.timestampSeconds + lastNote.durationSeconds
    }
}

/// Mock monophonic test melody: ascending C major scale (one octave)
/// 4/4 time, 60 BPM (1 beat = 1 second)
/// Each note is a quarter note spanning one beat
let mockMonophonicMelody: [Measure] = [
    Measure(
        number: 1,
        notes: [
            ScoreNote(midiNoteNumber: 60, timestampSeconds: 0.0, durationSeconds: 1.0), // C4
            ScoreNote(midiNoteNumber: 62, timestampSeconds: 1.0, durationSeconds: 1.0), // D4
            ScoreNote(midiNoteNumber: 64, timestampSeconds: 2.0, durationSeconds: 1.0), // E4
            ScoreNote(midiNoteNumber: 65, timestampSeconds: 3.0, durationSeconds: 1.0)  // F4
        ],
        timeSignature: (4, 4),
        tempoBPM: 60.0
    ),
    Measure(
        number: 2,
        notes: [
            ScoreNote(midiNoteNumber: 67, timestampSeconds: 0.0, durationSeconds: 1.0), // G4
            ScoreNote(midiNoteNumber: 69, timestampSeconds: 1.0, durationSeconds: 1.0), // A4
            ScoreNote(midiNoteNumber: 71, timestampSeconds: 2.0, durationSeconds: 1.0), // B4
            ScoreNote(midiNoteNumber: 72, timestampSeconds: 3.0, durationSeconds: 1.0)  // C5
        ],
        timeSignature: (4, 4),
        tempoBPM: 60.0
    )
]

/// Mock monophonic melody containing a trill (ornament) at the end of measure 1
let mockMonophonicMelodyWithTrill: [Measure] = [
    Measure(
        number: 1,
        notes: [
            ScoreNote(midiNoteNumber: 60, timestampSeconds: 0.0, durationSeconds: 1.0), // C4
            ScoreNote(midiNoteNumber: 62, timestampSeconds: 1.0, durationSeconds: 1.0), // D4
            ScoreNote(midiNoteNumber: 64, timestampSeconds: 2.0, durationSeconds: 1.0), // E4
            ScoreNote(midiNoteNumber: 65, timestampSeconds: 3.0, durationSeconds: 1.0, isOrnament: true)  // F4 (Trill)
        ],
        timeSignature: (4, 4),
        tempoBPM: 60.0
    ),
    Measure(
        number: 2,
        notes: [
            ScoreNote(midiNoteNumber: 67, timestampSeconds: 0.0, durationSeconds: 1.0), // G4
            ScoreNote(midiNoteNumber: 69, timestampSeconds: 1.0, durationSeconds: 1.0), // A4
            ScoreNote(midiNoteNumber: 71, timestampSeconds: 2.0, durationSeconds: 1.0), // B4
            ScoreNote(midiNoteNumber: 72, timestampSeconds: 3.0, durationSeconds: 1.0)  // C5
        ],
        timeSignature: (4, 4),
        tempoBPM: 60.0
    )
]

extension Array where Element == Measure {
    /// Flatten all measures into a single timeline of notes with absolute timestamps
    var flattenedNotesWithAbsoluteTime: [(ScoreNote, Double)] {
        var absoluteTime = 0.0
        var result: [(ScoreNote, Double)] = []

        for measure in self {
            for note in measure.notes {
                let absoluteTimestamp = absoluteTime + note.timestampSeconds
                result.append((note, absoluteTimestamp))
            }
            absoluteTime += measure.durationSeconds
        }

        return result
    }

    /// Get total duration of all measures in seconds
    var totalDurationSeconds: Double {
        reduce(0) { $0 + $1.durationSeconds }
    }
}