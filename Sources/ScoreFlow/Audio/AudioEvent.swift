import Foundation

/// Represents a detected audio event from the microphone stream.
struct AudioEvent {
    let pitch: Double      // Frequency in Hz (0.0 if pitch cannot be detected)
    let amplitude: Double  // Normalized volume envelope (0.0 to 1.0)
    let timestamp: Double  // Monotonic time offset since performance tracking started (seconds)
}
