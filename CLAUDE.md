# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project Overview
ScoreFlow is an iOS music sheet application with a differentiator: hands-free, automated page-turning via live audio analysis. The app listens to solo piano performance through the device microphone, tracks progress on a digital score (converted from PDF to MusicXML), and turns the page automatically when the performer reaches the end of the current sheet.

Key technical decisions:
- UI: SwiftUI for a modern, declarative interface.
- Audio Processing: custom Accelerate DSP on AVAudioEngine input (originally planned: AudioKit) for onset detection and polyphonic chord matching.
- Score Format: Preprocessed MusicXML (converted from user-imported PDFs via an offline preprocessing step) for semantic musical data needed for accurate audio alignment.
- Requirements: Extremely low latency (<200ms) for page turns with high tolerance for expressive playing (rubato, phrasing, tempo fluctuations).

## Implementation status (Dec 2026 rebuild) — read README.md first
- Implemented: engine Swift package (`Sources/ScoreFlow`), SwiftUI/SwiftData app (`App/`), benchmark CLI
  (`Sources/ScoreFlowBench`), 45 tests. Measured results in `docs/BENCHMARK.md`.
- AudioKit was DROPPED: its PitchTap is monophonic and untestable offline. The DSP is our own
  (Accelerate/vDSP) and audio I/O is AVAudioEngine (`AVAudioSinkNode` mic, `AVAudioSourceNode` demo playback).
  Never use `installTap` for the live path (100–400 ms buffers).
- Not implemented: PDF overlay, OMR and its confidence tiers, `.mxl` reading. The app renders MusicXML itself.

## Development Setup
- Xcode 26 / Swift 6 toolchain, Swift 5 language mode. No third-party dependencies.
- The command-line tools point at CommandLineTools on this Mac: prefix commands with
  `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`.

## Common Development Commands
- Engine tests: `swift test`
- Benchmark: `swift run -c release scoreflow-bench bench` (also `realtime`, `chorale`, `trace <piece> <tempo> [--sampler] [--noisy]`)
- App (macOS): `xcodebuild -project App/ScoreFlowApp.xcodeproj -scheme ScoreFlowApp -destination 'platform=macOS' build`
- Regenerate demo scores: `python3 tools/make_demo_scores.py`

## High-Level Architecture
The app is structured around the following core components (to be implemented):

1. **ScoreConverter**: Handles importing PDFs and converting them to MusicXML (using an external library or service, bundled for offline use).
2. **ScoreRenderer**: SwiftUI view that renders MusicXML into a readable sheet music format (possibly using a third-party MusicXML rendering library or custom CoreGraphics drawing).
3. **AudioProcessor**: AudioKit-based module that captures microphone input, performs polyphonic pitch tracking and onset detection, and outputs a stream of detected musical events (note onsets with pitch and timing).
4. **ScoreTracker**: Aligns the live audio event stream with the preloaded MusicXML score to determine the current position (measure, note) in real time, accounting for tempo variations and expressive playing.
5. **PageTurner**: Triggers a page turn in the UI when the ScoreTracker indicates the performer has reached the end of the current page.

Data flow:
PDF Import → ScoreConverter (to MusicXML) → ScoreRenderer (display) + ScoreTracker (alignment target)
Microphone Input → AudioProcessor (detect events) → ScoreTracker (align to score) → PageTurner (trigger turn)

## Error Handling and Edge Cases
- Structural repeats (Codas, D.S. al Fine): The ScoreTracker must understand jump symbols in the MusicXML to follow the correct performance sequence.
- Skipped sections: The tracker should employ a robust alignment algorithm (e.g., Dynamic Time Warping with constraints) to recover if the performer jumps ahead or skips.
- Conversion errors: If PDF-to-MusicXML conversion fails, the app should notify the user and allow manual correction or re-import.

## Performance Tracking Rules (Architectural Constraints)
1. Structural Navigation (Preset Contract): Eliminate dynamic dual-path lookahead. User selects structural paths (repeats, codas) pre-performance via configuration UI. Engine flattens MusicXML into single, predictable linear measure timeline, reducing structural matching CPU overhead to zero.
2. Section Skipping (Eliminated): No continuous background full-score alignment. Tracking search space restricted to hyper-local window: current measure + subsequent two measures only. Macro teleportation considered invalid performance state.
3. Conversion Error Handling (3-Tier Threshold with Choice): Upfront OMR pipeline assigns confidence tiers:
   - Tier 1 (Clean): Standard note-to-note matching.
   - Tier 2 (Messy Bars): Locally degraded tracking strictness; rely on macro tempo/volume envelope onset matching.
   - Tier 3 (Unreadable): Explicit user choice: switch to manual-tap mode or cancel session. No forced automated fallback.
4. Ornamentation & Transients (Advanced DSP): Implement high-pass/low-pass filtering to isolate piano fundamentals and reject mechanical transients. Use MusicXML structural flags to identify ornaments; dynamically transition tracker from note-onset pitch matching to macro harmonic energy envelope tracking mode for ornament duration.

## System Architecture & UX Rules
1. Page Layout & Rendering: Hybrid PDF-Overlaid View. UI renders user's original high-quality visual PDF on screen. Background MusicXML data acts as an invisible coordinate grid mapped directly on top of PDF pixels, guaranteeing perfect engraving fidelity. For iPhone, eventual horizontal measure-cropping view using these coordinates; iPad full-page rendering is priority.
2. Page-Turning UX: Standard page-curl or horizontal slide animation mimicking manual page swipe, providing clear visual feedback. "Early Roll" timing threshold (turning one measure before end of page) remains intact. No soft crossfades or dynamic visual indicators.
3. File Management: Clean local-only library view using SwiftData for metadata (Title, Composer, custom Tag collections). iCloud sync is future optimization; focus on instant local loading reliability.
4. Interruption Handling: Eliminate background state caching, active suspension overlays, and interruption prevention systems. Assume performer manages environment (Do Not Disturb / Airplane Mode). Audio session and UI state do not require dedicated defensive recovery logic for backgrounding events.

## Hardware & Environment Configuration
- Audio Sampling: 44.1kHz sample rate with 256-sample buffer size (~5.8ms hardware I/O latency)
- Deployment Targets: iOS 17.0+ and macOS 14.0+ (Sonoma) for modern Swift concurrency (async/await)
- Development: macOS desktop testing using built-in microphone for initial validation

## Notes for Future Development
- Begin with a monophonic melody test case to validate the audio alignment pipeline before tackling polyphonic piano.
- Use AVAudioEngine for audio input as a fallback or alternative to AudioKit if needed.
- Consider caching converted MusicXML to avoid reprocessing the same PDF on every launch.