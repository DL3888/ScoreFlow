import Foundation

/// The performer's choices about structure, made *before* playing (CLAUDE.md "preset contract").
public struct PlaybackOptions: Hashable, Codable, Sendable {
    /// Take written repeats. If false, repeats are skipped and the last volta ending is played.
    public var takeRepeats: Bool = true
    /// Classical convention: after D.C./D.S., play repeats only once (i.e. ignore them).
    public var repeatsAfterJump: Bool = false
    public init(takeRepeats: Bool = true, repeatsAfterJump: Bool = false) {
        self.takeRepeats = takeRepeats
        self.repeatsAfterJump = repeatsAfterJump
    }
}

/// One "attack moment" of the score: every note struck at the same instant
/// (a melody note plus a left-hand chord = one event with several pitches).
/// This is what the microphone can actually detect: tied continuations make no sound.
public struct ScoreEvent: Hashable, Sendable {
    public var id: Int                    // index in `Timeline.events`
    public var occurrence: Int            // index in the play order (measure occurrence)
    public var measureIndex: Int          // index in the written score
    public var beatInMeasure: Double
    public var absoluteBeat: Double       // quarter notes since the start of the performance
    public var absoluteSeconds: Double    // at the written tempo
    public var pitches: [Int]             // MIDI numbers of NEW attacks, sorted
    public var isOrnamented: Bool         // has a trill/mordent or grace notes before it
    public var durationBeats: Double      // until the next event (or end of measure)
}

/// A score flattened into one straight line: repeats unrolled, jumps resolved.
/// After this step the tracker never has to think about structure ("zero structural CPU").
public struct Timeline: Sendable {
    public let score: Score
    public let options: PlaybackOptions
    /// Written measure index for each measure *occurrence*, in performance order.
    public let playOrder: [Int]
    /// Start of each occurrence, in beats and seconds.
    public let occurrenceStartBeat: [Double]
    public let occurrenceStartSeconds: [Double]
    public let events: [ScoreEvent]
    /// Index of the first event of each occurrence (or nil if the measure is all rests/ties).
    public let firstEventOfOccurrence: [Int?]

    public init(score: Score, options: PlaybackOptions = PlaybackOptions()) {
        self.score = score
        self.options = options
        let order = Timeline.flatten(score.measures, options: options)
        self.playOrder = order

        var startBeats: [Double] = []
        var startSecs: [Double] = []
        var events: [ScoreEvent] = []
        var firstEvent: [Int?] = []
        var beat = 0.0, secs = 0.0
        var pendingGrace = false

        for (occ, mi) in order.enumerated() {
            let m = score.measures[mi]
            startBeats.append(beat)
            startSecs.append(secs)
            let secPerBeat = 60.0 / m.tempoQPM
            firstEvent.append(nil)

            // Group attacks by onset (rounded to avoid floating point noise from divisions).
            var graceAtBarEnd = false
            var groups: [Double: (pitches: Set<Int>, ornament: Bool)] = [:]
            for n in m.notes {
                if n.isGrace {
                    // A grace note at the very end of a bar belongs to the next bar's first note.
                    if n.onsetBeats >= m.lengthBeats - 0.001 { graceAtBarEnd = true }
                    continue
                }
                guard n.isAttack, let p = n.pitch else { continue }
                let key = (n.onsetBeats * 1000).rounded() / 1000
                var g = groups[key] ?? ([], false)
                g.pitches.insert(p.midi)
                g.ornament = g.ornament || n.isOrnamented
                groups[key] = g
            }
            // Grace notes belong to the next main note; mark that event as ornamented.
            let onsets = groups.keys.sorted()
            for (k, onset) in onsets.enumerated() {
                let g = groups[onset]!
                let next = k + 1 < onsets.count ? onsets[k + 1] : m.lengthBeats
                let ornamented = g.ornament || (k == 0 && pendingGrace) || m.notes.contains {
                    $0.isGrace && abs($0.onsetBeats - onset) < 0.001
                }
                let e = ScoreEvent(id: events.count, occurrence: occ, measureIndex: mi,
                                   beatInMeasure: onset, absoluteBeat: beat + onset,
                                   absoluteSeconds: secs + onset * secPerBeat,
                                   pitches: g.pitches.sorted(), isOrnamented: ornamented,
                                   durationBeats: max(0.05, next - onset))
                if firstEvent[occ] == nil { firstEvent[occ] = e.id }
                events.append(e)
            }
            pendingGrace = graceAtBarEnd
            beat += m.lengthBeats
            secs += m.lengthBeats * secPerBeat
        }
        self.occurrenceStartBeat = startBeats
        self.occurrenceStartSeconds = startSecs
        self.events = events
        self.firstEventOfOccurrence = firstEvent
    }

    public var totalBeats: Double {
        guard let last = playOrder.last else { return 0 }
        return (occurrenceStartBeat.last ?? 0) + score.measures[last].lengthBeats
    }

    public var totalSeconds: Double {
        guard let last = playOrder.last else { return 0 }
        return (occurrenceStartSeconds.last ?? 0) + score.measures[last].lengthBeats * 60 / score.measures[last].tempoQPM
    }

    /// Unroll repeats, volta endings, D.C./D.S. (al Fine / al Coda) into a play order.
    public static func flatten(_ measures: [Measure], options: PlaybackOptions = PlaybackOptions()) -> [Int] {
        let n = measures.count
        guard n > 0 else { return [] }
        var order: [Int] = []
        var i = 0
        var repeatStart = 0
        var pass = 1                       // which time through the current repeated section
        var taken = [Int](repeating: 0, count: n)
        var afterJump = false
        let segnoIndex = measures.firstIndex { $0.segno } ?? 0
        /// Highest ending number in the volta group starting at `start` (for "skip repeats" mode).
        func maxEndingInGroup(from start: Int) -> Int {
            var best = 1
            var j = start
            while j < n {
                if let e = measures[j].endingStart { best = max(best, e.numbers.max() ?? 1) }
                if j > start, measures[j - 1].endingStop != nil, measures[j].endingStart == nil { break }
                j += 1
            }
            return best
        }
        var maxEnding = 1
        var guardSteps = 0

        func repeatsActive() -> Bool { options.takeRepeats && (!afterJump || options.repeatsAfterJump) }

        while i < n {
            guardSteps += 1
            if guardSteps > n * 20 { break }   // malformed structure: never loop forever
            let m = measures[i]

            if m.repeatForward && i != repeatStart {
                repeatStart = i
                pass = 1
            }

            if let e = m.endingStart {
                // Endings are numbered in order, so scanning forward from here finds the last one.
                maxEnding = maxEndingInGroup(from: i)
                let wanted = repeatsActive() ? pass : maxEnding
                if !e.numbers.contains(wanted) {
                    // Skip this ending: jump past the measure where it stops.
                    var j = i
                    while j < n && !(measures[j].endingStop != nil && j >= i) { j += 1 }
                    i = min(j + 1, n)
                    continue
                }
            }

            order.append(i)

            if m.fine && afterJump { break }
            if m.toCoda && afterJump {
                if let target = measures.indices.first(where: { $0 > i && measures[$0].coda }) {
                    i = target
                    continue
                }
            }
            if m.repeatBackward && repeatsActive() {
                if taken[i] < m.repeatTimes - 1 {
                    taken[i] += 1
                    pass += 1
                    i = repeatStart
                    continue
                }
                taken[i] = 0
                // The section is finished; the next one starts right after (unless an ending follows).
                if m.endingStart == nil && m.endingStop == nil {
                    repeatStart = i + 1
                    pass = 1
                }
            }
            if let stop = m.endingStop, !m.repeatBackward, stop.numbers.contains(pass) || !repeatsActive() {
                // Final ending done.
                repeatStart = i + 1
                pass = 1
            }
            if (m.daCapo || m.dalSegno) && !afterJump {
                afterJump = true
                pass = 1
                i = m.daCapo ? 0 : segnoIndex
                repeatStart = i
                continue
            }
            i += 1
        }
        return order
    }
}
