import Foundation

/// Represents the confidence level of the active audio-to-score tracking alignment.
enum TrackingConfidence: String, Equatable {
    case high
    case medium
    case low
}

/// Aligns a stream of live audio events to a preloaded score in real time.
@MainActor
final class ScoreTracker: ObservableObject {
    // MARK: - Published Properties (for UI observation)
    @Published private(set) var currentMeasureIndex: Int = 0
    @Published private(set) var confidence: TrackingConfidence = .high
    @Published private(set) var isTracking = false
    @Published private(set) var progressInCurrentMeasure: Double = 0.0

    // MARK: - Callbacks
    var onPageTurnTriggered: (() -> Void)?

    // MARK: - Private Properties
    private let measures: [Measure]
    private var flattenedNotes: [(note: ScoreNote, expectedAbsoluteTimestamp: Double, measureIndex: Int)] = []
    private var trackingTask: Task<Void, Never>?
    
    // Dynamic offset matching to absorb tempo changes/rubato
    // offset = actual_playback_timestamp - expected_score_timestamp
    private var timeOffset: Double = 0.0

    // MARK: - Initialization
    init(measures: [Measure]) {
        self.measures = measures
        precomputeFlattenedTimeline()
    }

    // MARK: - Public Methods
    
    /// Starts tracking the performance, consuming the streamed audio events
    func startTracking(eventStream: AsyncStream<AudioEvent>) {
        isTracking = true
        timeOffset = 0.0
        currentMeasureIndex = 0
        confidence = .high
        
        trackingTask = Task { [weak self] in
            for await event in eventStream {
                guard !Task.isCancelled else { break }
                self?.processAudioEvent(event)
            }
        }
    }

    /// Stops tracking the performance
    func stopTracking() {
        isTracking = false
        trackingTask?.cancel()
        trackingTask = nil
    }

    // MARK: - Private Methods
    
    private func precomputeFlattenedTimeline() {
        var absoluteTime = 0.0
        for (measureIndex, measure) in measures.enumerated() {
            for note in measure.notes {
                let absoluteTimestamp = absoluteTime + note.timestampSeconds
                flattenedNotes.append((note, absoluteTimestamp, measureIndex))
            }
            absoluteTime += measure.durationSeconds
        }
    }

    private func processAudioEvent(_ event: AudioEvent) {
        guard isTracking else { return }
        
        // Constraint #2: Search window restricted to current measure + 2 subsequent measures
        let maxMeasureIndex = min(currentMeasureIndex + 2, measures.count - 1)
        
        let candidates = flattenedNotes.filter { 
            $0.measureIndex >= currentMeasureIndex && $0.measureIndex <= maxMeasureIndex 
        }
        
        guard !candidates.isEmpty else { return }
        
        var bestCandidate: (note: ScoreNote, expectedAbsoluteTimestamp: Double, measureIndex: Int)? = nil
        var minDistance = Double.infinity
        
        for candidate in candidates {
            // Apply the running time offset correction to project where the note should occur
            let targetAbsoluteTime = candidate.expectedAbsoluteTimestamp + timeOffset
            let dist: Double
            
            if candidate.note.isOrnament {
                // Constraint #4: Harmonic Energy Envelope Mode (ignore pitch tracking, look at envelope & timing)
                let amplitudeWeight = event.amplitude > 0.15 ? 0.0 : 1.0
                let timeDiff = abs(event.timestamp - targetAbsoluteTime)
                let timingWeight = min(1.0, timeDiff / candidate.note.durationSeconds)
                dist = (amplitudeWeight * 0.3) + (timingWeight * 0.7)
            } else {
                // Standard pitch-matching mode
                let pitchCost = calculatePitchCost(detected: event.pitch, expected: candidate.note.midiNoteNumber)
                let timeCost = min(1.0, abs(event.timestamp - targetAbsoluteTime) / 2.0) // 2.0s deviation is full error
                dist = (pitchCost * 0.6) + (timeCost * 0.4)
            }
            
            if dist < minDistance {
                minDistance = dist
                bestCandidate = candidate
            }
        }
        
        // Align to candidate if it matches below threshold cost
        if let best = bestCandidate, minDistance < 0.6 {
            // Recalculate dynamic time offset to adapt to local rubato/tempo scaling
            timeOffset = event.timestamp - best.expectedAbsoluteTimestamp
            
            let previousMeasureIndex = currentMeasureIndex
            currentMeasureIndex = best.measureIndex
            
            // Map confidence based on final alignment distance
            if minDistance < 0.25 {
                confidence = .high
            } else if minDistance < 0.45 {
                confidence = .medium
            } else {
                confidence = .low
            }
            
            // Trigger a page turn if the performer advances onto a new measure index
            if currentMeasureIndex > previousMeasureIndex {
                onPageTurnTriggered?()
            }
        }
    }

    private func frequencyToMIDI(_ frequency: Double) -> Double? {
        guard frequency > 16.35 else { return nil } // C0 threshold
        return 12.0 * log2(frequency / 440.0) + 69.0
    }

    private func calculatePitchCost(detected: Double, expected: Int) -> Double {
        guard let detectedMIDI = frequencyToMIDI(detected) else { return 1.0 }
        let diff = abs(detectedMIDI - Double(expected))
        return min(1.0, diff / 2.0) // Max cost at 2 semitones deviation
    }
}
