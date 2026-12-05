# Phase 1: Tech Stack Evaluation & Audio Strategy Proposal

## Core Technical Strategy

Given our architectural constraints and performance requirements, we propose the following foundational tech stack:

### Audio Processing Layer
- **Primary Framework**: AudioKit v5.x (Swift Package Manager)
  - Rationale: Provides high-level nodes for audio input, pitch tracking, and onset detection while abstracting CoreAudio complexity
  - Key Components:
    - `AKMicrophone` for audio input
    - `AKPitchTracker` (using YIN or autocorrelation algorithm) for fundamental frequency detection
    - `AKAmplitudeTracker` for onset detection via energy threshold crossing
    - Custom processing node for onset/pitch event fusion

### Score Representation Layer
- **Format**: Pre-processed MusicXML (converted from PDF via offline OMR pipeline)
- **Parsing**: Swift/XMLParser or SWXMLKit for extracting:
  - Note sequences with onset times (quarter notes converted to seconds via tempo)
  - Measure boundaries and structural markers (repeats, codas handled via pre-performance configuration)
  - Confidence tiers per measure from OMR process

### Alignment Engine
- **Algorithm**: Constrained Dynamic Time Warping (DTW) with hyper-local window
  - Rationale: Matches our eliminated background search and preset structural paths
  - Implementation:
    - Reference template: Expected note sequence from MusicXML (current measure + next 2 measures)
    - Input sequence: Live audio-onset/pitch events from AudioKit
    - Distance metric: Combined pitch deviation + onset timing error
    - Constraint: Warping path limited to ±1 measure window to enforce hyper-local tracking
    - Output: Current position confidence and page-turn trigger when reaching measure boundary

### Foundational Test Structure (Monophonic First)
To validate our tracking principles before handling polyphonic piano:

1. **AudioKit Test Harness**
   - Simple AVAudioEngine/AudioKit setup capturing microphone input
   - Pitch tracker outputting MIDI note numbers and timestamps
   - Onset detector emitting note-start events

2. **MusicXML Score Simulator**
   - Hardcoded monophonic melody (e.g., C major scale) in MusicXML format
   - Parser extracting note onset times and pitches
   - Reference sequence generator for DTW

3. **Basic Alignment Validator**
   - DTW implementation comparing live pitch/onset events to reference
   - Visual debug output showing:
     - Detected note vs expected note
     - Alignment score/confidence
     - Position in score (measure/beat)
   - Page-turn simulation when reaching end of test phrase

4. **Latency Measurement**
   - Timestamp audio input onset
   - Timestamp alignment result
   - Target: <50ms processing latency to leave margin for UI rendering

## Risk Mitigation for Initial Phase
- **Monophonic Focus**: Validate core alignment with single-note input before polyphonic complexity
- **Offline Testing**: Use pre-recorded audio files aligned with known scores to benchmark accuracy
- **Configurable Windows**: Easily adjust hyper-local window size (measures) and DTW constraints
- **Fallback to AVAudioEngine**: If AudioKit proves problematic, direct AVAudioEngine implementation

This foundation establishes the audio-to-score feedback loop essential to our hands-free page-turner, allowing iterative enhancement toward polyphonic piano performance.