import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

public enum MusicXMLError: Error, LocalizedError, Equatable {
    case notMusicXML
    case malformed(String)
    case noMeasures
    case compressedNotSupported

    public var errorDescription: String? {
        switch self {
        case .notMusicXML: return "This file is not a MusicXML score (expected <score-partwise>)."
        case .malformed(let why): return "The MusicXML file could not be read: \(why)"
        case .noMeasures: return "The score contains no measures."
        case .compressedNotSupported: return "Compressed .mxl files are not supported yet. Export uncompressed MusicXML (.musicxml) from MuseScore or Finale."
        }
    }
}

/// Streaming (SAX) MusicXML reader for `score-partwise` documents.
///
/// What it understands: divisions, key, time, multi-staff parts, chords, `<backup>`/`<forward>`
/// (several voices in one measure), ties, grace notes, ornaments, tempo, repeats,
/// volta endings, segno/coda/fine/D.C./D.S., and engraver page/system breaks.
/// Several parts are merged measure-by-measure (a piano is usually one part with two staves).
public final class MusicXMLParser: NSObject, XMLParserDelegate {

    public static func parse(data: Data) throws -> Score {
        if data.starts(with: [0x50, 0x4B, 0x03, 0x04]) { throw MusicXMLError.compressedNotSupported } // "PK" zip header
        let p = MusicXMLParser()
        let xml = XMLParser(data: data)
        xml.shouldResolveExternalEntities = false   // never fetch the DTD from the network
        xml.delegate = p
        if !xml.parse() {
            if let e = p.error { throw e }
            throw MusicXMLError.malformed(xml.parserError?.localizedDescription ?? "unknown XML error")
        }
        if let e = p.error { throw e }
        return try p.buildScore()
    }

    public static func parse(url: URL) throws -> Score {
        try parse(data: Data(contentsOf: url))
    }

    // MARK: - Parser state

    private var error: MusicXMLError?
    private var path: [String] = []
    private var text = ""
    private var sawRoot = false

    private var title = ""
    private var movementTitle = ""
    private var composer = ""
    private var creatorType: String?

    /// Measures of the part being read.
    private var partMeasures: [Measure] = []
    /// All parts, to be merged.
    private var parts: [[Measure]] = []
    private var maxStaves = 1

    // Running attributes (they persist across measures within a part).
    private var divisions = 1.0
    private var keyFifths = 0
    private var time = TimeSignature(4, 4)
    private var tempo = 100.0
    private var staves = 1

    // Current measure.
    private var measure: Measure?
    private var cursor = 0.0           // in divisions
    private var maxCursor = 0.0
    private var lastNoteOnset = 0.0

    // Current note.
    private var note: ScoreNote?
    private var noteDuration = 0.0
    private var isChord = false
    private var step = "C", alter = 0, octave = 4
    private var hasPitch = false

    // Barline / direction scratch.
    private var endingNumber = ""
    private var endingType = ""
    private var pendingBackupOrForward: String?
    private var pendingDuration = 0.0
    private var timeBeats = 4, timeBeatType = 4

    private func fail(_ e: MusicXMLError) { if error == nil { error = e } }

    // MARK: - XMLParserDelegate

    public func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                       qualifiedName: String?, attributes a: [String: String] = [:]) {
        path.append(name)
        text = ""
        switch name {
        case "score-partwise":
            sawRoot = true
        case "score-timewise":
            fail(.malformed("score-timewise is not supported; re-export as partwise"))
            parser.abortParsing()
        case "creator":
            creatorType = a["type"]
        case "part":
            partMeasures = []
            divisions = 1; keyFifths = 0; time = TimeSignature(4, 4); staves = 1
            // tempo intentionally carries over from the previous part (it is global).
        case "measure":
            let index = partMeasures.count
            measure = Measure(index: index, number: a["number"] ?? "\(index + 1)", time: time,
                              keyFifths: keyFifths, tempoQPM: tempo, lengthBeats: time.quarterLength)
            cursor = 0; maxCursor = 0; lastNoteOnset = 0
        case "print":
            if a["new-page"] == "yes" { measure?.newPage = true }
            if a["new-system"] == "yes" { measure?.newSystem = true }
        case "note":
            note = ScoreNote(pitch: nil, onsetBeats: 0, durationBeats: 0)
            noteDuration = 0; isChord = false; hasPitch = false
            step = "C"; alter = 0; octave = 4
        case "grace":
            note?.isGrace = true
        case "chord":
            isChord = true
        case "rest":
            hasPitch = false
        case "tie":
            if a["type"] == "stop" { note?.tieStop = true }
            if a["type"] == "start" { note?.tieStart = true }
        case "tied":
            if a["type"] == "stop" { note?.tieStop = true }
            if a["type"] == "start" { note?.tieStart = true }
        case "trill-mark", "turn", "inverted-turn", "delayed-turn", "mordent", "inverted-mordent",
             "shake", "tremolo", "wavy-line":
            if path.contains("note") { note?.isOrnamented = true }
        case "dot":
            note?.dots += 1
        case "backup", "forward":
            pendingBackupOrForward = name
            pendingDuration = 0
        case "repeat":
            if a["direction"] == "forward" { measure?.repeatForward = true }
            if a["direction"] == "backward" {
                measure?.repeatBackward = true
                if let t = a["times"], let n = Int(t) { measure?.repeatTimes = max(1, n) }
            }
        case "ending":
            let numbers = (a["number"] ?? "1")
                .split(whereSeparator: { $0 == "," || $0 == " " })
                .compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
            let kind = Ending.Kind(rawValue: a["type"] ?? "start") ?? .start
            let e = Ending(numbers: numbers.isEmpty ? [1] : numbers, kind: kind)
            if kind == .start { measure?.endingStart = e } else { measure?.endingStop = e }
        case "sound":
            if let t = a["tempo"], let q = Double(t), q > 0 {
                tempo = q
                // A tempo at the very start of the measure applies to the whole measure.
                if cursor == 0 { measure?.tempoQPM = q }
            }
            if a["segno"] != nil { measure?.segno = true }
            if a["coda"] != nil { measure?.coda = true }
            if a["tocoda"] != nil { measure?.toCoda = true }
            if a["fine"] != nil { measure?.fine = true }
            if a["dacapo"] == "yes" { measure?.daCapo = true }
            if a["dalsegno"] != nil { measure?.dalSegno = true }
        case "segno":
            if path.contains("direction-type") { measure?.segno = true }
        default:
            break
        }
    }

    public func parser(_ parser: XMLParser, foundCharacters string: String) {
        text += string
    }

    public func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        defer { path.removeLast(); text = "" }
        let parent = path.count >= 2 ? path[path.count - 2] : ""

        switch name {
        case "work-title": title = value
        case "movement-title": movementTitle = value
        case "creator":
            if creatorType == "composer" || (creatorType == nil && composer.isEmpty) { composer = value }
        case "divisions":
            if let d = Double(value), d > 0 { divisions = d }
        case "fifths":
            if let f = Int(value) { keyFifths = f; measure?.keyFifths = f }
        case "beats":
            timeBeats = Int(value.split(separator: "+").compactMap { Int($0) }.reduce(0, +))
        case "beat-type":
            timeBeatType = Int(value) ?? 4
        case "time":
            if timeBeats > 0 {
                time = TimeSignature(timeBeats, timeBeatType)
                measure?.time = time
                measure?.lengthBeats = time.quarterLength
            }
        case "staves":
            if let s = Int(value) { staves = s; maxStaves = max(maxStaves, s) }
        case "per-minute":
            // <metronome> without <sound tempo>: only trust it for quarter-note beats.
            if let q = Double(value), q > 0, path.contains("metronome"), tempo == 100, measure?.index == 0 {
                tempo = q; measure?.tempoQPM = q
            }
        case "step": if parent == "pitch" { step = value; hasPitch = true }
        case "alter": if parent == "pitch" { alter = Int(Double(value)?.rounded() ?? 0) }
        case "octave": if parent == "pitch" { octave = Int(value) ?? 4 }
        case "duration":
            let d = Double(value) ?? 0
            if parent == "note" { noteDuration = d }
            else if parent == "backup" || parent == "forward" { pendingDuration = d }
        case "voice": if parent == "note" { note?.voice = Int(value) ?? 1 }
        case "staff": if parent == "note" { note?.staff = Int(value) ?? 1 }
        case "type": if parent == "note" { note?.type = value }
        case "accidental": if parent == "note" { note?.printedAccidental = value }
        case "words":
            // Textual jumps when the engraver did not add <sound> attributes.
            let w = value.lowercased()
            if w == "fine" { measure?.fine = true }
            if w.hasPrefix("d.c.") || w.hasPrefix("da capo") { measure?.daCapo = true }
            if w.hasPrefix("d.s.") || w.hasPrefix("dal segno") { measure?.dalSegno = true }
            if w.contains("to coda") { measure?.toCoda = true }
        case "note":
            finishNote()
        case "backup":
            cursor = max(0, cursor - pendingDuration)
            pendingBackupOrForward = nil
        case "forward":
            cursor += pendingDuration
            maxCursor = max(maxCursor, cursor)
            pendingBackupOrForward = nil
        case "measure":
            if var m = measure {
                if maxCursor > 0 { m.lengthBeats = maxCursor / divisions }
                m.notes.sort { ($0.onsetBeats, $0.staff, $0.pitch?.midi ?? 0) < ($1.onsetBeats, $1.staff, $1.pitch?.midi ?? 0) }
                partMeasures.append(m)
            }
            measure = nil
        case "part":
            parts.append(partMeasures)
        default:
            break
        }
    }

    private func finishNote() {
        guard var n = note else { return }
        note = nil
        if hasPitch { n.pitch = Pitch(step: step, alter: alter, octave: octave) }
        let onsetDiv: Double
        if n.isGrace {
            onsetDiv = cursor                // grace notes take no time
            n.durationBeats = 0
        } else if isChord {
            onsetDiv = lastNoteOnset         // same onset as the previous note
            n.durationBeats = noteDuration / divisions
        } else {
            onsetDiv = cursor
            lastNoteOnset = cursor
            cursor += noteDuration
            maxCursor = max(maxCursor, cursor)
            n.durationBeats = noteDuration / divisions
        }
        n.onsetBeats = onsetDiv / divisions
        measure?.notes.append(n)
    }

    public func parser(_ parser: XMLParser, parseErrorOccurred parseError: Error) {
        fail(.malformed(parseError.localizedDescription))
    }

    // MARK: - Assemble

    private func buildScore() throws -> Score {
        guard sawRoot else { throw MusicXMLError.notMusicXML }
        guard var merged = parts.first, !merged.isEmpty else { throw MusicXMLError.noMeasures }
        for other in parts.dropFirst() {
            for (i, m) in other.enumerated() where i < merged.count {
                let staffOffset = merged.map { $0.notes.map(\.staff).max() ?? 1 }.max() ?? 1
                merged[i].notes += m.notes.map { var n = $0; n.staff += staffOffset; return n }
                merged[i].notes.sort { $0.onsetBeats < $1.onsetBeats }
                merged[i].lengthBeats = max(merged[i].lengthBeats, m.lengthBeats)
            }
        }
        let staffCount = merged.flatMap(\.notes).map(\.staff).max() ?? maxStaves
        let t = !title.isEmpty ? title : (!movementTitle.isEmpty ? movementTitle : "Untitled")
        return Score(title: t, composer: composer, measures: merged, staves: max(maxStaves, staffCount))
    }
}
