import Foundation

/// Where the follower thinks the performer is.
public struct FollowerPosition: Equatable, Sendable {
    public var eventIndex: Int           // last matched ScoreEvent (-1 = not started)
    public var occurrence: Int           // measure occurrence in the play order
    public var measureIndex: Int         // written measure
    public var confidence: Float         // similarity of the last match, 0...1
    public var tempoQPM: Double          // current tempo estimate
}

/// Result of feeding one onset to the follower (useful for debugging and the UI).
public struct MatchResult: Sendable {
    public enum Outcome: Sendable, Equatable { case advanced(skipped: Int), repeatedCurrent, ignored(reason: String) }
    public var outcome: Outcome
    public var bestSimilarity: Float
    public var position: FollowerPosition
}

/// Aligns detected onsets to the flattened score, one onset at a time.
///
/// Design (see CLAUDE.md "Performance Tracking Rules"):
/// * **Local window only.** Candidates are the events after the current one, limited to the
///   current measure occurrence + the next two. The performer cannot "teleport"; this keeps the
///   cost per onset tiny and makes false jumps far away impossible.
/// * **Polyphonic matching.** Each candidate event (a chord, or a single note) is turned into a
///   harmonic template; the observed "new energy" spectrum is compared to it by cosine similarity.
/// * **Timing prior with tempo tracking.** Inter-onset intervals are compared with the score's
///   note values at the *current* estimated tempo, on a log scale, so rubato up to ~±50% costs little.
/// * **Skips are allowed but penalised** (a soft note may be missed by the detector).
/// * **Ornaments.** While an ornamented event is sounding (trill, grace notes), extra onsets are
///   expected; the bar to advance is raised so the trill's repeated attacks do not push the
///   tracker forward ("envelope mode" from CLAUDE.md).
public final class ScoreFollower {
    public struct Settings: Sendable {
        public var windowMeasures = 2              // current measure + this many more
        public var minSimilarity: Float = 0.45     // below this, the onset is not a note of the window
        public var acceptScore: Float = 0.40
        public var skipPenalty: Float = 0.80       // multiplied once per skipped event
        public var timingWeight: Float = 0.35
        public var timingSigma: Double = 0.55      // log-ratio std-dev of inter-onset intervals
        public var ornamentExtraSimilarity: Float = 0.15
        /// Sample rate of the analyzer feeding this follower (templates depend on it).
        public var sampleRate: Double = 44_100
        public init() {}
    }

    public let timeline: Timeline
    public let settings: Settings
    private let templates: [[Float]]
    public private(set) var position: FollowerPosition
    private var lastMatchTime: Double?
    private var secondsPerBeat: Double

    public init(timeline: Timeline, settings: Settings = Settings()) {
        self.timeline = timeline
        self.settings = settings
        templates = timeline.events.map { PitchTemplates.template(for: $0.pitches, sampleRate: settings.sampleRate) }
        let firstTempo = timeline.playOrder.first.map { timeline.score.measures[$0].tempoQPM } ?? 100
        secondsPerBeat = 60 / firstTempo
        position = FollowerPosition(eventIndex: -1, occurrence: 0, measureIndex: timeline.playOrder.first ?? 0,
                                    confidence: 0, tempoQPM: firstTempo)
    }

    public func reset() {
        lastMatchTime = nil
        let firstTempo = timeline.playOrder.first.map { timeline.score.measures[$0].tempoQPM } ?? 100
        secondsPerBeat = 60 / firstTempo
        position = FollowerPosition(eventIndex: -1, occurrence: 0, measureIndex: timeline.playOrder.first ?? 0,
                                    confidence: 0, tempoQPM: firstTempo)
    }

    /// Manually place the follower (e.g. the performer taps a measure before starting).
    public func jump(toOccurrence occ: Int) {
        reset()
        let occ = max(0, min(occ, timeline.playOrder.count - 1))
        position.occurrence = occ
        position.measureIndex = timeline.playOrder[occ]
        if let first = timeline.firstEventOfOccurrence[occ] { position.eventIndex = first - 1 }
    }

    /// Candidate events: after the current one, inside the local window.
    func candidateRange() -> Range<Int> {
        let events = timeline.events
        let start = position.eventIndex + 1
        guard start < events.count else { return start..<start }
        let lastOcc = position.occurrence + settings.windowMeasures
        var end = start
        while end < events.count && events[end].occurrence <= lastOcc { end += 1 }
        return start..<end
    }

    @discardableResult
    public func process(_ obs: OnsetObservation) -> MatchResult {
        let events = timeline.events
        let range = candidateRange()
        guard !range.isEmpty else {
            return MatchResult(outcome: .ignored(reason: "end of score"), bestSimilarity: 0, position: position)
        }

        // Is the current event ornamented and still sounding? Then expect extra onsets.
        // A trill alternates the main note with its upper neighbour (1 or 2 semitones up); a
        // mordent/turn also uses the lower neighbour. Those pitches are "absorbed" while the
        // ornamented note lasts (85 % of its expected duration at the current tempo).
        var inOrnament = false
        var ornamentPitches = Set<Int>()
        if position.eventIndex >= 0, let t0 = lastMatchTime {
            let cur = events[position.eventIndex]
            if cur.isOrnamented && obs.time - t0 < cur.durationBeats * secondsPerBeat * 0.85 {
                inOrnament = true
                for p in cur.pitches { for d in -2...2 { ornamentPitches.insert(p + d) } }
            }
        }

        var best: (index: Int, score: Float, sim: Float)?
        var bestSim: Float = 0
        for j in range {
            let sim = max(0, PitchTemplates.correlation(obs.newEnergy, templates[j]))
            bestSim = max(bestSim, sim)
            let skipped = j - range.lowerBound
            var timing: Float = 1
            if let t0 = lastMatchTime, position.eventIndex >= 0 {
                let expectedGap = (events[j].absoluteBeat - events[position.eventIndex].absoluteBeat) * secondsPerBeat
                let actualGap = max(0.02, obs.time - t0)
                if expectedGap > 0 {
                    let r = log(actualGap / expectedGap)
                    timing = Float(exp(-0.5 * (r / settings.timingSigma) * (r / settings.timingSigma)))
                }
            }
            let score = sim * ((1 - settings.timingWeight) + settings.timingWeight * timing)
                * pow(settings.skipPenalty, Float(skipped))
            if best == nil || score > best!.score { best = (j, score, sim) }
        }

        // A re-detection of the event we just matched (e.g. a second flux peak from the same chord)
        // must not push us forward.
        if position.eventIndex >= 0, let t0 = lastMatchTime, obs.time - t0 < 0.08 {
            return MatchResult(outcome: .repeatedCurrent, bestSimilarity: bestSim, position: position)
        }

        if inOrnament, let b = best, Set(events[b.index].pitches).isSubset(of: ornamentPitches) {
            return MatchResult(outcome: .ignored(reason: "ornament"), bestSimilarity: bestSim, position: position)
        }
        let needSim = settings.minSimilarity + (inOrnament ? settings.ornamentExtraSimilarity : 0)
        guard let b = best, b.sim >= needSim, b.score >= settings.acceptScore else {
            return MatchResult(outcome: .ignored(reason: inOrnament ? "ornament" : "no match"),
                               bestSimilarity: bestSim, position: position)
        }

        // Tempo update from the matched inter-onset interval (smoothed, clamped to ×/÷ 2).
        if let t0 = lastMatchTime, position.eventIndex >= 0 {
            let beats = events[b.index].absoluteBeat - events[position.eventIndex].absoluteBeat
            if beats > 0.2 {
                let observed = (obs.time - t0) / beats
                let clamped = min(max(observed, secondsPerBeat / 2), secondsPerBeat * 2)
                secondsPerBeat = 0.75 * secondsPerBeat + 0.25 * clamped
            }
        }
        let skipped = b.index - range.lowerBound
        lastMatchTime = obs.time
        let e = events[b.index]
        position = FollowerPosition(eventIndex: b.index, occurrence: e.occurrence, measureIndex: e.measureIndex,
                                    confidence: b.sim, tempoQPM: 60 / secondsPerBeat)
        return MatchResult(outcome: .advanced(skipped: skipped), bestSimilarity: bestSim, position: position)
    }
}
