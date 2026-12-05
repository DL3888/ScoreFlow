# ScoreFlow

Hands-free page turning for pianists. ScoreFlow listens to you play through the microphone,
follows your position in a MusicXML score in real time, and turns the page one bar before you
reach the end of it, including the backward turn when a repeat sends you to an earlier page.

* **Engine** (`Sources/ScoreFlow`): a Swift package (Foundation, Accelerate, AVFoundation; no third-party
  dependencies). 45 unit and end-to-end tests run with `swift test` on a Mac.
* **App** (`App/ScoreFlowApp.xcodeproj`): SwiftUI for iOS 17+ / iPadOS and macOS 14+, with a
  SwiftData library.
* **Benchmark** (`Sources/ScoreFlowBench`): renders piano performances, adds room noise, and
  measures accuracy and latency. Results are in [docs/BENCHMARK.md](docs/BENCHMARK.md).

![App following the demo recording](docs/screenshots/app_following_bar1.png)

## Architecture

```
MusicXML ─▶ MusicXMLParser ─▶ Score ─▶ Timeline (repeats/D.C./D.S. unrolled) ─▶ ScoreEvents
                                              │                                     │ harmonic templates
                                              └──▶ PageLayout ─▶ PageTurner ◀──┐    ▼
Mic ─▶ AVAudioSinkNode ─▶ analysis queue ─▶ AudioAnalyzer ─▶ OnsetObservation ─▶ ScoreFollower
        (real-time thread, copy only)      (filter, STFT, onsets)                (local window)
```

| Stage | File | What it does, and why |
|---|---|---|
| Import | `Score/MusicXMLParser.swift` | Streaming XML parser. It handles chords, multiple voices (`<backup>`/`<forward>`), ties, grace notes, ornaments, tempo, repeats, volta endings, segno/coda/fine/D.C./D.S., and the engraver's page breaks. Pitch spelling (F♯ vs G♭) is kept for display; matching uses MIDI numbers. |
| Structure | `Score/Timeline.swift` | Unrolls the written score into one straight play order **before** the performance (the "preset contract"). The performer chooses whether repeats are taken. Each moment where notes are struck becomes a `ScoreEvent` (melody note + left-hand chord = one event). Tied continuations produce no event, because a microphone hears no new attack. |
| Filter | `DSP/Biquad.swift` | `PianoBandFilter` built from biquads (RBJ cookbook formulas): a 4th-order Butterworth high-pass at 45 Hz (rumble, footsteps), a low-pass at 5 kHz (hiss, key clicks), and notches at 60/120 Hz (mains hum). |
| Spectrum | `DSP/SemitoneSpectrum.swift` | vDSP FFT folded into **one bin per piano key** (A0–C8, plus overtones up to 8.4 kHz). |
| Onsets ("when") | `DSP/AudioAnalyzer.swift` | 2048-point STFT, hop 256 (= one 5.8 ms buffer). Adaptive noise-floor subtraction learns steady noise. Onsets come from "SuperFlux" spectral flux (Böck & Widmer 2013) with adaptive peak picking, computed from C4 upward (see design note 2). |
| Pitch ("what") | `DSP/AudioAnalyzer.swift` | At each onset, a 4096-point spectrum taken 35 ms later, minus the spectrum from just before the attack. The result is the energy that is **new**, so notes still ringing under the pedal are mostly removed. |
| Matching | `Tracking/ScoreFollower.swift` | Compares that "new energy" with a harmonic template of every candidate event using Pearson correlation. Candidates are limited to the **current bar + the next two**. A timing prior uses a running tempo estimate, so rubato within about ±50% costs little. Skipped events are allowed but penalised. Trills are absorbed while the ornamented note lasts. |
| Turning | `Tracking/PageTurner.swift` | **Early roll**: when the performer starts the last bar before a page change in the *play order*, show that page. Because it uses the play order, a repeat turns the page *back*. |
| Real-time I/O | `Audio/LiveAudioEngine.swift` | Microphone input through `AVAudioSinkNode`, which receives each hardware buffer, about 256 frames on iOS. The demo recording plays through `AVAudioSourceNode`, which feeds the analyzer buffer by buffer as the speakers play it, so the demo has live timing and needs no microphone (useful in the Simulator). |
| Glue | `Tracking/PerformanceSession.swift` | audio → analyzer → follower → page turner, run on one serial queue. |
| App | `App/ScoreFlowApp/…` | SwiftData `ScoreItem` (title, composer, tags, per-score settings), library with search and tag filters, MusicXML import, a Canvas engraver that draws the pages, and a horizontal-slide page turn. |

### Design decisions you should be able to defend

1. **Own DSP instead of AudioKit.** The first prototype used AudioKit's `PitchTap`, which is a
   *monophonic* pitch tracker (one frequency per buffer) and a black box. That is the wrong tool
   for chords, and it cannot be tested offline. Writing the pipeline with Accelerate means every
   stage runs on recorded or synthetic audio in unit tests, and the benchmark can switch stages
   on and off.
2. **Two window sizes.** A 2048-point FFT has 21.5 Hz bins, wider than a semitone below about
   C5. The notes of a bass chord then share bins and *beat* against each other, which looked like
   a stream of fake attacks. Fix: detect onsets from C4 upward only (bass notes are still caught
   through their overtones), and identify pitches with a 4096-point window (10.8 Hz bins).
3. **Templates are the analyzer's own response.** Each harmonic in a chord template is a sine
   run through the same `SemitoneSpectrum`, so spectral leakage is part of the expected pattern.
   A plain one-bin "spike" template could not match low chords.
4. **Correlation, not cosine.** Every spectrum value is positive, so a flat noise burst gets a
   high *cosine* score against any chord. Mean-centred (Pearson) correlation gives it about 0.
5. **Never use `installTap` for low latency.** Apple documents its buffer as 100–400 ms. We
   measured 4410-frame (100 ms) deliveries on macOS even when asking for 256. The sink and
   source nodes deliver each I/O buffer instead.
6. **Local window plus pre-flattened structure** (from `CLAUDE.md`): each onset is compared with
   about 15 candidates, so the follower cannot jump to a look-alike passage elsewhere in the
   piece. In the Ode to Joy demo, bars 1, 5 and 13 are identical, and a test checks they are
   never confused.

## Measured results (details: [docs/BENCHMARK.md](docs/BENCHMARK.md))

Test material: performances rendered with the macOS **sampled grand piano** (General MIDI
sound bank) and with an additive synthesizer, at 3 tempos (×0.75, ×1, ×1.3) with rubato. Room noise
was added. The exact onset of every note is known, so accuracy and latency can be measured precisely.

| | Result |
|---|---|
| Melody + left-hand triads (Ode to Joy) and a monophonic scale, sampled piano, clean or typical room noise | **99.7–100 %** of note events matched, **15/15 page turns** correct, **0 false turns** |
| Dense 4–5-note chords with sustain pedal (chorale), sampled piano | **96.5–98.6 %** of chord events matched, all turns correct, 0 false turns |
| Stress test: pink noise as loud as the music (0 dB SNR) | 88.9 % of events matched, all turns still correct. **Without the band-pass filter: 49.6 %, 4 false turns** |
| Onset → page-turn decision, offline (algorithmic) | mean **63 ms**, max **77 ms** |
| Onset → page-turn decision, real-time AVAudioEngine loop (wall clock) | mean **69 ms**, max **76 ms** (4/4 turns) |
| CPU | ~11 µs per 5.8 ms buffer on an Apple-silicon Mac (0.2 % of real time) |

**What these numbers do *not* cover yet:** no recording of a *real acoustic piano* through a real
microphone has been tested (only sampled and synthesized piano). Microphone hardware latency
(typically 5–10 ms) is not included. iOS has not been run on a device or in the Simulator
(see below). The 0 dB stress test shows the limit: below that, events start to be missed.

## Running it

```bash
# Engine tests (macOS):
swift test

# Benchmark (writes bench-output/results.md, ~1 min):
swift run -c release scoreflow-bench bench
swift run -c release scoreflow-bench realtime     # wall-clock run through AVAudioEngine (muted)
swift run -c release scoreflow-bench trace ode_to_joy 1 --sampler   # per-onset debug trace

# App on macOS:
open App/ScoreFlowApp.xcodeproj      # scheme ScoreFlowApp, destination "My Mac", Run
```

In the app, choose **Ode to Joy** and press **Play demo recording**. The app plays a 60 s recorded
performance and follows it live: watch the bar highlight and the four page turns (the third goes
*back* to page 2 for the repeat). **Listen** uses the microphone instead: play the piece on a piano
next to the Mac or iPad. Import your own scores as uncompressed MusicXML (MuseScore: *File ›
Export › MusicXML*, choose `.musicxml`).

**iOS:** the app sources type-check against the iOS 17 Simulator SDK, and the engine builds for
iOS. This Mac's Xcode does not have the iOS 26.5 platform installed (*Xcode › Settings ›
Components*, about 8 GB), so the iOS app has not been built or launched yet. After installing it,
run the same scheme on an iPad simulator or device.

Developer flags (Debug builds, macOS): `-selfTestDemo` (follows the demo in real time, muted,
prints each turn, exit code 0 = 4/4 turns), `-renderPages <dir>` (PNG of every page),
`-openDemo -autoplayDemo [-muted] -snapshotDir <dir>`.

## Limitations and next steps

* **PDF overlay / OMR is not implemented.** The app draws the score itself from MusicXML
  (a simple engraver: no beams, ties or slurs). Page breaks come from the MusicXML
  (`<print new-page>`), so a PDF exported from the same MuseScore file has the same pages:
  this is the natural first step toward the PDF-overlay design in `CLAUDE.md`. Converting a scanned
  PDF to MusicXML (OMR) is out of scope; use MuseScore/Audiveris offline.
* Compressed `.mxl` is not read yet (needs a small ZIP reader).
* Polyphony is handled by *matching chords against templates*, not by transcribing every note.
  This is enough to follow a score, but it cannot tell you which note you missed.
* The OMR confidence tiers from `CLAUDE.md` are not implemented, because there is no OMR stage.
* Tempo changes in the middle of a bar take effect at the next bar.

## Repository layout

```
Sources/ScoreFlow/        engine (Score/, DSP/, Tracking/, Audio/, Synthesis/, Resources/)
Sources/ScoreFlowBench/   benchmark CLI (sampled-piano renderer, noise scenarios, real-time run)
Tests/ScoreFlowTests/     parser, timeline, DSP, follower, page turner, end-to-end
App/                      Xcode project + SwiftUI app
tools/make_demo_scores.py generates the bundled MusicXML demo scores
docs/                     BENCHMARK.md, screenshots, history/ (original planning docs)
```
