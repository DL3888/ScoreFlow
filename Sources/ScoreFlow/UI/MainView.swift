import SwiftUI

public struct MainView: View {
    @StateObject private var audioManager = AudioKitManager()
    @StateObject private var tracker: ScoreTracker
    
    @State private var showPageTurnFlash = false
    
    let mockScore = mockMonophonicMelodyWithTrill
    
    public init() {
        let measures = mockMonophonicMelodyWithTrill
        _tracker = StateObject(wrappedValue: ScoreTracker(measures: measures))
    }
    
    public var body: some View {
        ZStack {
            // Background
            Color.gray.opacity(0.05)
                .edgesIgnoringSafeArea(.all)
            
            // Page turn visual flash
            if showPageTurnFlash {
                Color.white
                    .edgesIgnoringSafeArea(.all)
                    .zIndex(1)
                    .transition(.opacity)
            }
            
            VStack(spacing: 40) {
                // Header
                VStack(spacing: 8) {
                    Text("ScoreFlow")
                        .font(.system(size: 32, weight: .black, design: .rounded))
                        .foregroundStyle(
                            LinearGradient(
                                colors: [.blue, .purple],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    Text("Auto Page Turning MVP")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                }
                .padding(.top, 20)
                
                // Tracker Status Ring
                TrackerStatusView(tracker: tracker)
                
                Spacer()
                
                // Debug Information
                VStack(spacing: 12) {
                    HStack {
                        Label(
                            audioManager.isAudioEngineRunning ? "Microphone Active" : "Microphone Stopped",
                            systemImage: audioManager.isAudioEngineRunning ? "mic.fill" : "mic.slash.fill"
                        )
                        .foregroundColor(audioManager.isAudioEngineRunning ? .green : .red)
                        .font(.caption.bold())
                    }
                    
                    HStack(spacing: 20) {
                        VStack {
                            Text("PITCH")
                                .font(.caption2)
                                .foregroundColor(.gray)
                            Text(String(format: "%.1f Hz", audioManager.detectedPitch))
                                .font(.system(.body, design: .monospaced))
                        }
                        VStack {
                            Text("AMP")
                                .font(.caption2)
                                .foregroundColor(.gray)
                            Text(String(format: "%.2f", audioManager.detectedAmplitude))
                                .font(.system(.body, design: .monospaced))
                        }
                    }
                }
                .padding()
                .background(Color.white)
                .cornerRadius(12)
                
                // Simulator panel for testing
                SimulatorControllerView(audioManager: audioManager, score: mockScore)
                    .padding(.horizontal)
                    .padding(.bottom, 20)
            }
        }
        .onAppear {
            setupEngine()
        }
        .onDisappear {
            tracker.stopTracking()
            audioManager.stop()
        }
    }
    
    private func setupEngine() {
        // Setup page turn callback
        tracker.onPageTurnTriggered = {
            triggerPageTurnVisual()
        }
        
        // Start audio processing
        audioManager.start()
        
        // Connect the stream to the tracker
        tracker.startTracking(eventStream: audioManager.makeEventStream())
    }
    
    private func triggerPageTurnVisual() {
        withAnimation(.easeIn(duration: 0.1)) {
            showPageTurnFlash = true
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            withAnimation(.easeOut(duration: 0.3)) {
                showPageTurnFlash = false
            }
        }
    }
}
