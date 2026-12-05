import Foundation

/// Runs a whole performance through the pipeline and scores it against ground truth.
/// Shared by the unit tests and the `scoreflow-bench` executable.
public struct EvaluationResult: Sendable {
    public var events: Int
    public var eventsMatchedCorrectly: Int
    public var wrongMatches: Int
    public var expectedTurns: [(occurrence: Int, page: Int)]
    public var actualTurns: [(page: Int, decisionTime: Double, latency: Double)]
    public var turnsCorrect: Int
    public var falseTurns: Int
    public var matchLatencies: [Double]          // decision time − true onset, every correct match
    public var bufferTimes: [Double]             // CPU seconds per 256-sample buffer
    public var finalEvent: Int

    public var accuracy: Double { events == 0 ? 0 : Double(eventsMatchedCorrectly) / Double(events) }
    public var allTurnsCorrect: Bool { turnsCorrect == expectedTurns.count && falseTurns == 0 }
}

public enum Evaluator {
    public static func run(timeline: Timeline, layout: PageLayout, plan: PerformancePlan, audio: [Float],
                           analyzer: AudioAnalyzer.Settings = .init(), follower: ScoreFollower.Settings = .init(),
                           earlyRoll: Int = 1, bufferSize: Int = 256) -> EvaluationResult {
        let session = PerformanceSession(timeline: timeline, layout: layout, analyzerSettings: analyzer,
                                         followerSettings: follower, earlyRollMeasures: earlyRoll)
        let expected = session.turner.expectedTurns()
        var matched = Set<Int>()
        var wrong = 0
        var turns: [(Int, Double, Double)] = []
        var latencies: [Double] = []
        var bufferTimes: [Double] = []
        bufferTimes.reserveCapacity(audio.count / bufferSize + 1)
        var turnLatencies: [Double] = []

        var k = 0
        while k < audio.count {
            let chunk = Array(audio[k..<min(k + bufferSize, audio.count)])
            let t0 = DispatchTime.now().uptimeNanoseconds
            let updates = session.process(chunk)
            bufferTimes.append(Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e9)
            for u in updates {
                guard case .advanced = u.match.outcome else { continue }
                let e = u.position.eventIndex
                // Ground truth: which score event was actually sounding-onset nearest to this onset?
                let truthTime = plan.eventTimes[e]
                if abs(u.observation.time - truthTime) < 0.1 {
                    matched.insert(e)
                    latencies.append(u.observation.decisionTime - truthTime)
                } else {
                    wrong += 1
                }
                if let p = u.turnToPage {
                    let lat = u.observation.decisionTime - truthTime
                    turns.append((p, u.observation.decisionTime, lat))
                    turnLatencies.append(lat)
                }
            }
            k += bufferSize
        }

        // A turn is correct if it goes to the expected page while the performer is in the
        // expected occurrence (≈ between that occurrence's first onset and the next occurrence).
        var correct = 0, falseTurns = 0
        var expIdx = 0
        for (page, time, _) in turns {
            if expIdx < expected.count, expected[expIdx].page == page {
                let occ = expected[expIdx].occurrence
                let occStart = timeline.firstEventOfOccurrence[occ].map { plan.eventTimes[$0] } ?? 0
                let nextOcc = occ + 1 < timeline.playOrder.count ? timeline.firstEventOfOccurrence[occ + 1].map { plan.eventTimes[$0] } : nil
                if time >= occStart - 0.05 && time <= (nextOcc ?? .infinity) + 0.2 { correct += 1 } else { falseTurns += 1 }
                expIdx += 1
            } else {
                falseTurns += 1
            }
        }
        return EvaluationResult(events: timeline.events.count, eventsMatchedCorrectly: matched.count, wrongMatches: wrong,
                                expectedTurns: expected, actualTurns: turns, turnsCorrect: correct, falseTurns: falseTurns,
                                matchLatencies: latencies, bufferTimes: bufferTimes,
                                finalEvent: session.follower.position.eventIndex)
    }
}

public enum Stats {
    public static func percentile(_ xs: [Double], _ p: Double) -> Double {
        guard !xs.isEmpty else { return .nan }
        let s = xs.sorted()
        let idx = min(s.count - 1, max(0, Int((p / 100 * Double(s.count - 1)).rounded())))
        return s[idx]
    }
    public static func mean(_ xs: [Double]) -> Double { xs.isEmpty ? .nan : xs.reduce(0, +) / Double(xs.count) }
}
