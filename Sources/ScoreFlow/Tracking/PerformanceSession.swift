import Foundation

/// Glue: audio in → analyzer → follower → page turner. One object per performance.
///
/// Thread-agnostic: call `process(_:)` from a single serial queue. Results are returned (and
/// reported through `onUpdate`) so the UI layer can hop to the main thread itself.
public final class PerformanceSession {
    public struct Update: Sendable {
        public var position: FollowerPosition
        public var turnToPage: Int?
        public var observation: OnsetObservation
        public var match: MatchResult
        /// Wall-clock time spent in `process` for the buffer that produced this update.
        public var processingSeconds: Double
    }

    public let timeline: Timeline
    public let analyzer: AudioAnalyzer
    public let follower: ScoreFollower
    public private(set) var turner: PageTurner
    public var onUpdate: ((Update) -> Void)?

    public init(timeline: Timeline, layout: PageLayout,
                analyzerSettings: AudioAnalyzer.Settings = .init(),
                followerSettings: ScoreFollower.Settings = .init(),
                earlyRollMeasures: Int = 1) {
        self.timeline = timeline
        analyzer = AudioAnalyzer(settings: analyzerSettings)
        var fs = followerSettings
        fs.sampleRate = analyzerSettings.sampleRate
        follower = ScoreFollower(timeline: timeline, settings: fs)
        turner = PageTurner(layout: layout, playOrder: timeline.playOrder, earlyRollMeasures: earlyRollMeasures)
    }

    @discardableResult
    public func process(_ samples: [Float]) -> [Update] {
        let start = DispatchTime.now().uptimeNanoseconds
        let observations = analyzer.process(samples)
        var updates: [Update] = []
        for obs in observations {
            let result = follower.process(obs)
            var turn: Int?
            if case .advanced = result.outcome { turn = turner.update(occurrence: result.position.occurrence) }
            updates.append(Update(position: result.position, turnToPage: turn, observation: obs, match: result,
                                  processingSeconds: 0))
        }
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e9
        for i in updates.indices {
            updates[i].processingSeconds = elapsed
            onUpdate?(updates[i])
        }
        return updates
    }

    /// Start over from the beginning (or from a chosen occurrence).
    public func restart(atOccurrence occ: Int = 0) {
        follower.jump(toOccurrence: occ)
        turner.reset()
        _ = turner.update(occurrence: occ)
    }
}
