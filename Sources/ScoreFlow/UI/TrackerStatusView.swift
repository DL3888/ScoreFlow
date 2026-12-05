import SwiftUI

public struct TrackerStatusView: View {
    @ObservedObject var tracker: ScoreTracker
    
    init(tracker: ScoreTracker) {
        self.tracker = tracker
    }
    
    public var body: some View {
        VStack(spacing: 20) {
            // Main Status Indicator
            ZStack {
                Circle()
                    .fill(confidenceColor.opacity(0.15))
                    .frame(width: 160, height: 160)
                    .scaleEffect(tracker.isTracking ? 1.1 : 1.0)
                    .animation(tracker.isTracking ? .easeInOut(duration: 1.0).repeatForever(autoreverses: true) : .default, value: tracker.isTracking)
                
                Circle()
                    .strokeBorder(confidenceColor.opacity(0.5), lineWidth: 4)
                    .frame(width: 140, height: 140)
                
                VStack(spacing: 4) {
                    Text(tracker.isTracking ? "TRACKING" : "IDLE")
                        .font(.system(size: 14, weight: .bold, design: .rounded))
                        .foregroundColor(tracker.isTracking ? confidenceColor : .gray)
                    
                    Text("\(tracker.currentMeasureIndex)")
                        .font(.system(size: 48, weight: .heavy, design: .rounded))
                        .foregroundColor(.primary)
                        .contentTransition(.numericText())
                    
                    Text("MEASURE")
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .foregroundColor(.secondary)
                }
            }
            .padding(.bottom, 10)
            
            // Confidence Badge
            HStack {
                Circle()
                    .fill(confidenceColor)
                    .frame(width: 10, height: 10)
                
                Text("Confidence: \(tracker.confidence.rawValue.uppercased())")
                    .font(.system(size: 14, weight: .medium, design: .rounded))
                    .foregroundColor(.secondary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(Color.gray.opacity(0.1))
            .clipShape(Capsule())
            .animation(.easeInOut, value: tracker.confidence)
        }
    }
    
    private var confidenceColor: Color {
        guard tracker.isTracking else { return .gray }
        switch tracker.confidence {
        case .high:
            return .green
        case .medium:
            return .orange
        case .low:
            return .red
        }
    }
}
