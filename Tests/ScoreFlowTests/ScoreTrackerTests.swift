import XCTest
@testable import ScoreFlow

final class ScoreTrackerTests: XCTestCase {
    
    @MainActor
    func testStandardMonophonicTracking() async {
        let tracker = ScoreTracker(measures: mockMonophonicMelody)
        let (stream, continuation) = AsyncStream<AudioEvent>.makeStream()
        
        tracker.startTracking(eventStream: stream)
        
        // C4 = ~261.63 Hz, D4 = ~293.66 Hz, E4 = ~329.63 Hz, F4 = ~349.23 Hz
        // G4 = ~392.00 Hz, A4 = ~440.00 Hz, B4 = ~493.88 Hz, C5 = ~523.25 Hz
        let inputs = [
            AudioEvent(pitch: 261.63, amplitude: 0.8, timestamp: 0.0), // C4 (Measure 1)
            AudioEvent(pitch: 293.66, amplitude: 0.8, timestamp: 1.0), // D4
            AudioEvent(pitch: 329.63, amplitude: 0.8, timestamp: 2.0), // E4
            AudioEvent(pitch: 349.23, amplitude: 0.8, timestamp: 3.0), // F4
            AudioEvent(pitch: 392.00, amplitude: 0.8, timestamp: 4.0), // G4 (Measure 2)
            AudioEvent(pitch: 440.00, amplitude: 0.8, timestamp: 5.0), // A4
            AudioEvent(pitch: 493.88, amplitude: 0.8, timestamp: 6.0), // B4
            AudioEvent(pitch: 523.25, amplitude: 0.8, timestamp: 7.0)  // C5
        ]
        
        var pageTurnCount = 0
        tracker.onPageTurnTriggered = {
            pageTurnCount += 1
        }
        
        for event in inputs {
            continuation.yield(event)
            // Yield control briefly to let MainActor parse the streamed event
            await Task.yield()
        }
        continuation.finish()
        
        // Assertions
        XCTAssertEqual(tracker.currentMeasureIndex, 1) // 0-indexed: 1 means measure 2
        XCTAssertEqual(tracker.confidence, .high)
        XCTAssertEqual(pageTurnCount, 1) // Should trigger page turn when crossing from measure 1 to 2
        
        tracker.stopTracking()
    }

    @MainActor
    func testOrnamentationHandling() async {
        // Retrieve the melody containing the trill on F4
        let tracker = ScoreTracker(measures: mockMonophonicMelodyWithTrill)
        let (stream, continuation) = AsyncStream<AudioEvent>.makeStream()
        
        tracker.startTracking(eventStream: stream)
        
        // Play first 3 notes normally
        continuation.yield(AudioEvent(pitch: 261.63, amplitude: 0.8, timestamp: 0.0)) // C4
        continuation.yield(AudioEvent(pitch: 293.66, amplitude: 0.8, timestamp: 1.0)) // D4
        continuation.yield(AudioEvent(pitch: 329.63, amplitude: 0.8, timestamp: 2.0)) // E4
        await Task.yield()
        
        // At timestamp 3.0s, the performer plays a rapid trill fluctuating between F4 (349.23 Hz) and G4 (392.00 Hz)
        let trillEvents = [
            AudioEvent(pitch: 349.23, amplitude: 0.85, timestamp: 3.0),
            AudioEvent(pitch: 392.00, amplitude: 0.90, timestamp: 3.1),
            AudioEvent(pitch: 349.23, amplitude: 0.88, timestamp: 3.2),
            AudioEvent(pitch: 392.00, amplitude: 0.92, timestamp: 3.3)
        ]
        
        for event in trillEvents {
            continuation.yield(event)
            await Task.yield()
        }
        continuation.finish()
        
        // Assertions:
        // Even with pitch deviations up to 2 semitones, the tracker should maintain high/medium confidence
        // instead of dropping to low because of Harmonic Energy Envelope Mode.
        XCTAssertTrue(tracker.confidence == .high || tracker.confidence == .medium)
        XCTAssertEqual(tracker.currentMeasureIndex, 0) // Should stay in Measure 1 (index 0)
        
        tracker.stopTracking()
    }
}
