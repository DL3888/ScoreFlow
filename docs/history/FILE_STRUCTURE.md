# Phase 1: File Structure Outline

## Core Components (Sources/)
```
Sources/
├── Audio/
│   ├── AudioKitManager.swift          // Manages AVAudioEngine/AudioKit input stream
│   └── AudioProcessor.swift           // Pitch tracking & onset detection (placeholder)
├── Score/
│   ├── ScoreData.swift                // Mock monophonic melody data structure
│   ├── ScoreTracker.swift             // Hyper-local DTW alignment (to be implemented)
│   └── MusicXMLTypes.swift            // Lightweight structs for note/measures (shared)
├── UI/
│   └── MainView.swift                 // SwiftUI test view showing alignment state
└── Utilities/
    └── Constants.swift                // Shared configuration (sample rates, buffer sizes)
```

## Notes:
- Initial focus: AudioKitManager + ScoreData + basic UI for validation
- MusicXML parsing omitted for mock phase; using simplified in-memory note array
- Platform compatibility: All Swift code should compile for both iOS and macOS targets
- Testing: Will use macOS built-in microphone for initial validation