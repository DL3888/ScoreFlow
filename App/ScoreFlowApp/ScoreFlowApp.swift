import SwiftUI
import SwiftData
import ScoreFlow

@main
struct ScoreFlowApp: App {
    init() {
        // Build the pitch-template cache now, not when the performer presses "Listen".
        DispatchQueue.global(qos: .utility).async { PitchTemplates.warmUp() }
        #if DEBUG
        _ = DebugHarness.runIfRequested()
        #endif
    }

    var body: some Scene {
        WindowGroup {
            LibraryView()
        }
        .modelContainer(for: ScoreItem.self)
        #if os(macOS)
        .defaultSize(width: 1100, height: 850)
        #endif
    }
}
