import SwiftUI

public struct SimulatorControllerView: View {
    @ObservedObject var audioManager: AudioKitManager
    let score: [Measure]
    
    @State private var currentNoteIndex = 0
    @State private var currentMeasureIndex = 0
    @State private var isTrillActive = false
    @State private var trillTimer: Timer?
    
    init(audioManager: AudioKitManager, score: [Measure]) {
        self.audioManager = audioManager
        self.score = score
    }
    
    public var body: some View {
        VStack(spacing: 20) {
            Text("Simulator Controls")
                .font(.headline)
                .foregroundColor(.secondary)
            
            HStack(spacing: 20) {
                Button(action: simulateNextNote) {
                    VStack {
                        Image(systemName: "music.note")
                            .font(.system(size: 24))
                        Text("Simulate Note")
                            .font(.system(size: 14, weight: .bold))
                    }
                    .frame(maxWidth: .infinity)
                    .padding()
                    .background(Color.blue)
                    .foregroundColor(.white)
                    .cornerRadius(12)
                }
                
                Button(action: toggleTrill) {
                    VStack {
                        Image(systemName: "waveform.path.ecg")
                            .font(.system(size: 24))
                        Text(isTrillActive ? "Stop Trill" : "Simulate Trill")
                            .font(.system(size: 14, weight: .bold))
                    }
                    .frame(maxWidth: .infinity)
                    .padding()
                    .background(isTrillActive ? Color.red : Color.purple)
                    .foregroundColor(.white)
                    .cornerRadius(12)
                }
            }
            .padding(.horizontal)
            
            if currentMeasureIndex < score.count {
                let note = score[currentMeasureIndex].notes[currentNoteIndex]
                Text("Next Target: \(note.midiNoteNumber) (Is Ornament: \(note.isOrnament ? "Yes" : "No"))")
                    .font(.footnote)
                    .foregroundColor(.gray)
            } else {
                Text("End of Score Reached")
                    .font(.footnote)
                    .foregroundColor(.gray)
            }
        }
        .padding()
        .background(Color.white)
        .cornerRadius(16)
        .shadow(color: Color.black.opacity(0.1), radius: 10, y: 5)
    }
    
    private func simulateNextNote() {
        guard currentMeasureIndex < score.count else { return }
        let currentMeasure = score[currentMeasureIndex]
        let note = currentMeasure.notes[currentNoteIndex]
        
        let freq = midiToFrequency(note.midiNoteNumber)
        audioManager.injectMockEvent(pitch: freq, amplitude: 0.8)
        
        // Advance pointer
        currentNoteIndex += 1
        if currentNoteIndex >= currentMeasure.notes.count {
            currentNoteIndex = 0
            currentMeasureIndex += 1
        }
    }
    
    private func toggleTrill() {
        if isTrillActive {
            isTrillActive = false
            trillTimer?.invalidate()
            trillTimer = nil
            // Send silence
            audioManager.injectMockEvent(pitch: 0, amplitude: 0.0)
        } else {
            isTrillActive = true
            var toggle = false
            let baseFreq = midiToFrequency(60) // C4
            let upperFreq = midiToFrequency(62) // D4
            
            trillTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { _ in
                let freq = toggle ? upperFreq : baseFreq
                audioManager.injectMockEvent(pitch: freq, amplitude: 0.7)
                toggle.toggle()
            }
        }
    }
    
    private func midiToFrequency(_ midi: Int) -> Double {
        return 440.0 * pow(2.0, (Double(midi) - 69.0) / 12.0)
    }
}
