# ScoreFlow

An iOS music sheet application with hands-free, automated page-turning via live audio analysis.

## Current Phase: Housekeeping & Discovery Complete

All architectural decisions and constraints have been documented in CLAUDE.md. The project is ready to proceed to:

### Phase 1: Tech Stack Evaluation & Audio Strategy

See `TECH_STACK_PROPOSAL.md` for the proposed technical foundation to validate our core audio alignment principles.

## Key Architectural Decisions

**Performance Tracking Rules:**
- Structural Navigation: Pre-selected paths, linearized timeline
- Section Skipping: Hyper-local window only (current + 2 measures)
- Conversion Errors: 3-tier confidence system with user choice
- Ornamentation: Advanced DSP with mode switching

**System Architecture & UX Rules:**
- Page Layout: Hybrid PDF-overlaid view for perfect fidelity
- Page Turning: Standard animation with explicit feedback
- File Management: Local-only library with SwiftData
- Interruption Handling: Performer-managed environment, no background state

## Next Steps
Upon approval, implementation will begin with a monophonic test case to validate the audio-to-score feedback loop before advancing to polyphonic piano support.