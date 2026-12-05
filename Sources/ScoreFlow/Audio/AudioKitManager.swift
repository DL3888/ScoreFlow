import Foundation
import AudioKit
import SoundpipeAudioKit
import AVFoundation

/// Manages the audio input stream using AudioKit for pitch and onset detection.
final class AudioKitManager: ObservableObject {
    // MARK: - Published Properties (for UI updates)
    @Published var isAudioEngineRunning = false
    @Published var detectedPitch: Double = 0.0      // in Hz
    @Published var detectedAmplitude: Double = 0.0  // normalized amplitude
    @Published var onsetDetected: Bool = false      // flag for note onset

    // MARK: - Private Properties
    private let engine: AudioEngine
    private let silenceMixer: Mixer
    private var pitchTap: PitchTap?

    // Async Stream Continuation
    private var continuation: AsyncStream<AudioEvent>.Continuation?
    private var trackingStartTime: Double = 0.0

    // Thresholds for onset detection (to be tuned)
    private let onsetAmplitudeThreshold: Double = 0.1
    private var previousAmplitude: Double = 0.0

    // MARK: - Initialization
    init() {
        engine = AudioEngine()
        
        // AudioKit 5.x setup: Get the microphone input node safely
        guard let mic = engine.input else {
            fatalError("AudioEngine input node is not available (microphone error).")
        }
        
        // Create a Mixer with volume 0.0 to prevent acoustic loopback/feedback
        silenceMixer = Mixer(mic)
        silenceMixer.volume = 0.0
        
        // Connect mixer to engine's output to complete the graph
        engine.output = silenceMixer

        // Initialize PitchTap
        pitchTap = PitchTap(mic) { [weak self] frequencies, amplitudes in
            guard let self = self else { return }
            // PitchTap returns arrays corresponding to audio channels; assume mono/first channel
            guard let firstFrequency = frequencies.first, let firstAmplitude = amplitudes.first else { return }
            
            let elapsed = ProcessInfo.processInfo.systemUptime - self.trackingStartTime
            let event = AudioEvent(
                pitch: Double(firstFrequency),
                amplitude: Double(firstAmplitude),
                timestamp: elapsed
            )
            
            // Yield event to any active tracker stream
            self.continuation?.yield(event)
            
            DispatchQueue.main.async {
                self.detectedPitch = Double(firstFrequency)
                self.detectedAmplitude = Double(firstAmplitude)
                self.detectOnset()
            }
        }
    }

    // MARK: - Public Methods
    
    /// Create and configure the AsyncStream for tracking events
    func makeEventStream() -> AsyncStream<AudioEvent> {
        let (stream, continuation) = AsyncStream<AudioEvent>.makeStream()
        self.continuation = continuation
        return stream
    }

    /// Injects a mock event into the stream (useful for simulator testing without a microphone)
    func injectMockEvent(pitch: Double, amplitude: Double) {
        let elapsed = trackingStartTime == 0.0 ? 0.0 : (ProcessInfo.processInfo.systemUptime - trackingStartTime)
        let event = AudioEvent(pitch: pitch, amplitude: amplitude, timestamp: elapsed)
        continuation?.yield(event)
        
        DispatchQueue.main.async {
            self.detectedPitch = pitch
            self.detectedAmplitude = amplitude
            self.detectOnset()
        }
    }

    func start() {
        #if os(iOS)
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, options: [.defaultToSpeaker])
            try session.setActive(true)
        } catch {
            print("Failed to configure AVAudioSession: \(error)")
        }
        #endif

        do {
            trackingStartTime = ProcessInfo.processInfo.systemUptime
            try engine.start()
            pitchTap?.start()
            isAudioEngineRunning = true
        } catch {
            print("AudioKit engine failed to start: \(error)")
        }
    }

    func stop() {
        pitchTap?.stop()
        engine.stop()
        isAudioEngineRunning = false
        continuation?.finish()
        continuation = nil
    }

    // MARK: - Private Methods
    private func detectOnset() {
        // Simple onset detection: amplitude crosses threshold from below
        let currentlyAboveThreshold = detectedAmplitude > onsetAmplitudeThreshold
        let wasBelowThreshold = previousAmplitude <= onsetAmplitudeThreshold

        if currentlyAboveThreshold && wasBelowThreshold {
            onsetDetected = true
            // Reset flag after a short delay to avoid multiple triggers
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                self?.onsetDetected = false
            }
        }

        previousAmplitude = detectedAmplitude
    }
}