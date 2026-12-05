import Foundation
import ScoreFlow

let args = CommandLine.arguments.dropFirst()
let command = args.first ?? "bench"

func debugTrace(piece: String, tempoScale: Double, sampler: Bool = false, noisy: Bool = false) throws {
    let score = try BundledScores.load(piece)
    let t = Timeline(score: score)
    var style = PerformancePlan.Style()
    style.tempoScale = tempoScale
    var plan = PerformancePlan(timeline: t, style: style)
    var audio = PianoSynth.render(plan)
    if sampler {
        audio = try SamplerRenderer.render(plan)
        plan = SamplerRenderer.quantisedEventTimes(plan)
    }
    if noisy { audio = Scenario.roomNoise.apply(audio) }
    let session = PerformanceSession(timeline: t, layout: PageLayout(score: score))
    var k = 0
    while k < audio.count {
        for u in session.process(Array(audio[k..<min(k + 256, audio.count)])) {
            let truth = plan.eventTimes.enumerated().min { abs($0.element - u.observation.time) < abs($1.element - u.observation.time) }!
            let top = u.observation.newEnergy.enumerated().sorted { $0.element > $1.element }.prefix(4)
                .map { Pitch.nameForMIDI($0.offset + SemitoneSpectrum.lowestMIDI) }
            print(String(format: "t=%.3f truth#%d(%.3f %@) → %@ pos=%d sim=%.2f flat=%.2f heard=%@", u.observation.time, truth.offset, truth.element,
                         t.events[truth.offset].pitches.map { Pitch.nameForMIDI($0) }.joined(separator: " "),
                         "\(u.match.outcome)", u.position.eventIndex, u.match.bestSimilarity, PitchTemplates.flatness(u.observation.newEnergy), top.joined(separator: " ")))
        }
        k += 256
    }
}

func clickTrace() {
    let clicks = NoiseMaker.mix(NoiseMaker.clicks(count: 44_100 * 6, perSecond: 3, peak: 0.3),
                                NoiseMaker.pink(count: 44_100 * 6, rms: 0.01))
    let a = AudioAnalyzer()
    var k = 0
    while k < clicks.count {
        for o in a.process(Array(clicks[k..<min(k + 256, clicks.count)])) {
            print(String(format: "click t=%.3f flat=%.2f corrC4=%.2f", o.time, PitchTemplates.flatness(o.newEnergy),
                         PitchTemplates.correlation(o.newEnergy, PitchTemplates.template(for: [60]))))
        }
        k += 256
    }
}

struct Row {
    var label: String
    var events = 0, matched = 0, wrong = 0, expectedTurns = 0, correctTurns = 0, falseTurns = 0
    var turnLatencies: [Double] = []
    var matchLatencies: [Double] = []
    var bufferTimes: [Double] = []
    var runs = 0
    mutating func add(_ r: EvaluationResult) {
        events += r.events; matched += r.eventsMatchedCorrectly; wrong += r.wrongMatches
        expectedTurns += r.expectedTurns.count; correctTurns += r.turnsCorrect; falseTurns += r.falseTurns
        turnLatencies += r.actualTurns.map(\.latency); matchLatencies += r.matchLatencies
        bufferTimes += r.bufferTimes; runs += 1
    }
    var accuracy: String { String(format: "%.1f %%", 100 * Double(matched) / Double(max(1, events))) }
    func ms(_ x: Double) -> String { x.isNaN ? "–" : String(format: "%.0f", x * 1000) }
}

/// A 16-bar four-part chorale-style progression (both hands, 4–5 notes per chord, quarter and
/// half-note chords) in G major, page breaks every 8 bars. Built in code: it exists to stress
/// polyphonic matching, not to be pretty.
func choraleScore() -> Score {
    // (bass, tenor, alto, soprano) as MIDI; diatonic progression with sensible voice leading.
    let I = [43, 55, 59, 62], IV = [48, 55, 60, 64], V = [50, 54, 57, 62], vi = [40, 52, 59, 64]
    let ii = [45, 52, 57, 60], V7 = [50, 53 + 1, 60, 62], Iup = [43, 55, 62, 67], IV6 = [45, 57, 60, 64]
    let bars: [[([Int], Double)]] = [
        [(I, 1), (IV, 1), (V, 1), (I, 1)], [(vi, 2), (ii, 1), (V, 1)], [(I, 1), (IV6, 1), (V7, 2)], [(I, 4)],
        [(Iup, 1), (vi, 1), (IV, 1), (V, 1)], [(I, 1), (ii, 1), (V, 2)], [(vi, 1), (IV, 1), (ii, 1), (V7, 1)], [(I, 4)],
        [(IV, 2), (V, 2)], [(vi, 1), (I, 1), (IV, 1), (V, 1)], [(I, 1), (V, 1), (vi, 1), (IV6, 1)], [(ii, 2), (V7, 2)],
        [(Iup, 1), (IV, 1), (I, 1), (V, 1)], [(vi, 1), (ii, 1), (V7, 2)], [(I, 1), (IV, 1), (V7, 1), (V, 1)], [(I, 4)],
    ]
    let names = ["C", "C", "D", "D", "E", "F", "F", "G", "G", "A", "A", "B"]
    let alters = [0, 1, 0, 1, 0, 0, 1, 0, 1, 0, 1, 0]
    var measures: [Measure] = []
    for (i, bar) in bars.enumerated() {
        var m = Measure(index: i, number: "\(i + 1)", time: TimeSignature(4, 4), keyFifths: 1, tempoQPM: 76, lengthBeats: 4)
        m.newPage = i == 8
        var beat = 0.0
        for (chord, len) in bar {
            for (v, midi) in chord.enumerated() {
                let pitch = Pitch(step: names[midi % 12], alter: alters[midi % 12], octave: midi / 12 - 1)
                var n = ScoreNote(pitch: pitch, onsetBeats: beat, durationBeats: len, staff: v < 2 ? 2 : 1, voice: v + 1)
                n.type = len >= 4 ? "whole" : (len >= 2 ? "half" : "quarter")
                m.notes.append(n)
            }
            // Bass doubled at the octave below on long chords (5 notes).
            if len >= 2, let b = chord.first {
                let p = Pitch(step: names[(b - 12) % 12], alter: alters[(b - 12) % 12], octave: (b - 12) / 12 - 1)
                m.notes.append(ScoreNote(pitch: p, onsetBeats: beat, durationBeats: len, staff: 2, voice: 5))
            }
            beat += len
        }
        measures.append(m)
    }
    return Score(title: "Chorale study (synthetic)", composer: "ScoreFlow benchmark", measures: measures, staves: 2)
}

func choraleBench() throws -> String {
    let score = choraleScore()
    let t = Timeline(score: score)
    var md = "\n## Dense polyphony: 4-part chorale, both hands, sustain pedal (sampled piano)\n\n"
    md += "16 bars, \(t.events.count) chord events (4–5 simultaneous notes each, quarter to whole notes, G major, ♩=76), "
    md += "sustain pedal held through every bar so chords overlap, 3 interpretations as above, 1 page turn each.\n\n"
    md += "| Condition | Chord events matched | Wrong matches | Page turns correct | False turns | Turn latency max (ms) | Match latency p50 / p95 (ms) |\n|---|---|---|---|---|---|---|\n"
    var perfs: [(PerformancePlan, [Float])] = []
    for (tempo, rubato, seed) in [(1.0, 0.15, UInt64(1)), (0.75, 0.25, 2), (1.3, 0.10, 3)] {
        var st = PerformancePlan.Style()
        st.tempoScale = tempo; st.rubatoDepth = rubato; st.seed = seed; st.pedal = true
        let plan = PerformancePlan(timeline: t, style: st)
        perfs.append((SamplerRenderer.quantisedEventTimes(plan), try SamplerRenderer.render(plan)))
    }
    for sc in [Scenario.clean, .pink20dB, .roomNoise, .pink10dB] {
        var row = Row(label: sc.label)
        for (plan, audio) in perfs {
            row.add(Evaluator.run(timeline: t, layout: PageLayout(score: score), plan: plan, audio: sc.apply(audio)))
        }
        md += "| \(sc.label) | \(row.matched)/\(row.events) (\(row.accuracy)) | \(row.wrong) | \(row.correctTurns)/\(row.expectedTurns) | \(row.falseTurns) | "
        md += "\(row.ms(row.turnLatencies.max() ?? .nan)) | \(row.ms(Stats.percentile(row.matchLatencies, 50))) / \(row.ms(Stats.percentile(row.matchLatencies, 95))) |\n"
        print("[chorale] \(sc.rawValue): \(row.matched)/\(row.events) turns \(row.correctTurns)/\(row.expectedTurns) false \(row.falseTurns)")
    }
    return md
}

struct Performance {
    var piece: String
    var timeline: Timeline
    var layout: PageLayout
    var plan: PerformancePlan
    var audio: [Float]
    var name: String
}

func makePerformances(sampler: Bool) throws -> [Performance] {
    var out: [Performance] = []
    let styles: [(String, Double, Double, UInt64)] = [
        ("as written ±15% rubato", 1.0, 0.15, 1), ("slow (×0.75) ±25% rubato", 0.75, 0.25, 2), ("fast (×1.3) ±10% rubato", 1.3, 0.10, 3),
    ]
    for piece in BundledScores.all {
        let score = try BundledScores.load(piece)
        let t = Timeline(score: score)
        for (name, tempo, rubato, seed) in styles {
            var st = PerformancePlan.Style()
            st.tempoScale = tempo; st.rubatoDepth = rubato; st.seed = seed
            var plan = PerformancePlan(timeline: t, style: st)
            let audio: [Float]
            if sampler {
                audio = try SamplerRenderer.render(plan)
                plan = SamplerRenderer.quantisedEventTimes(plan)
            } else {
                audio = PianoSynth.render(plan)
            }
            out.append(Performance(piece: piece, timeline: t, layout: PageLayout(score: score), plan: plan, audio: audio, name: name))
        }
    }
    return out
}

func bench() throws {
    let outDir = URL(fileURLWithPath: "bench-output", isDirectory: true)
    try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
    var md = "# ScoreFlow benchmark results\n\n"
    md += "Generated by `swift run -c release scoreflow-bench bench` on \(ProcessInfo.processInfo.hostName.isEmpty ? "a Mac" : "this Mac") "
    md += "(\(ProcessInfo.processInfo.operatingSystemVersionString)), \(Date().formatted(date: .abbreviated, time: .omitted)).\n\n"

    for sampler in [true, false] {
        let perfs = try makePerformances(sampler: sampler)
        md += sampler ? "## Sampled piano (macOS General MIDI grand, gs_instruments.dls)\n\n" : "## Additive piano synthesizer (PianoSynth)\n\n"
        md += "\(perfs.count) performances: 2 pieces (Ode to Joy: melody + left-hand triads, 94 attack events, 24 bars with repeat, 3 pages / 4 turns; "
        md += "C-major scale: monophonic, 29 notes, 2 pages / 1 turn) × 3 interpretations (written tempo, ×0.75 and ×1.3, with rubato).\n\n"
        md += "| Condition | Events matched | Wrong matches | Page turns correct | False turns | Turn latency mean / p95 / max (ms) | Match latency p50 / p95 (ms) |\n"
        md += "|---|---|---|---|---|---|---|\n"
        var cpu: [Double] = []
        for sc in Scenario.allCases {
            var row = Row(label: sc.label)
            for p in perfs {
                let r = Evaluator.run(timeline: p.timeline, layout: p.layout, plan: p.plan, audio: sc.apply(p.audio))
                row.add(r)
                cpu += r.bufferTimes
            }
            md += "| \(row.label) | \(row.matched)/\(row.events) (\(row.accuracy)) | \(row.wrong) | \(row.correctTurns)/\(row.expectedTurns) | \(row.falseTurns) | "
            md += "\(row.ms(Stats.mean(row.turnLatencies))) / \(row.ms(Stats.percentile(row.turnLatencies, 95))) / \(row.ms(row.turnLatencies.max() ?? .nan)) | "
            md += "\(row.ms(Stats.percentile(row.matchLatencies, 50))) / \(row.ms(Stats.percentile(row.matchLatencies, 95))) |\n"
            print("[\(sampler ? "sampler" : "synth")] \(sc.rawValue): \(row.matched)/\(row.events) turns \(row.correctTurns)/\(row.expectedTurns) false \(row.falseTurns)")
        }
        md += "\n"

        // Ablation: what does each part of the DSP front-end buy, in difficult conditions?
        md += "### Ablation (\(sampler ? "sampled piano" : "synth")): front-end stages on/off\n\n"
        md += "| Front-end | Condition | Events matched | Wrong matches | Turns correct | False turns |\n|---|---|---|---|---|---|\n"
        let variants: [(String, Bool, Bool)] = [("Band-pass + notches + noise floor (default)", true, true),
                                                 ("No band-pass/notch filter", false, true),
                                                 ("No noise-floor subtraction", true, false),
                                                 ("Neither (raw STFT)", false, false)]
        for sc in [Scenario.pink10dB, .roomNoise, .pink0dB, .humLoud] {
            for (name, filt, nsub) in variants {
                var a = AudioAnalyzer.Settings()
                a.useBandFilter = filt; a.useNoiseSubtraction = nsub
                var row = Row(label: name)
                for p in perfs { row.add(Evaluator.run(timeline: p.timeline, layout: p.layout, plan: p.plan, audio: sc.apply(p.audio), analyzer: a)) }
                md += "| \(name) | \(sc.label) | \(row.matched)/\(row.events) (\(row.accuracy)) | \(row.wrong) | \(row.correctTurns)/\(row.expectedTurns) | \(row.falseTurns) |\n"
            }
        }
        // Latency/accuracy trade-off: how long to wait after an onset before taking the pitch snapshot.
        md += "\n### Pitch-snapshot delay sweep (\(sampler ? "sampled piano" : "synth"), combined room noise)\n\n"
        md += "| Delay after onset peak | Events matched | Wrong matches | Turns correct | Match latency p50 / p95 (ms) |\n|---|---|---|---|---|\n"
        for hops in [0, 2, 4, 6, 8, 12] {
            var a = AudioAnalyzer.Settings()
            a.featureDelayHops = hops
            var row = Row(label: "\(hops)")
            for p in perfs { row.add(Evaluator.run(timeline: p.timeline, layout: p.layout, plan: p.plan, audio: Scenario.roomNoise.apply(p.audio), analyzer: a)) }
            md += String(format: "| %d hops (%.0f ms)%@ | ", hops, Double(hops) * 256 / 44.1, hops == AudioAnalyzer.Settings().featureDelayHops ? " — default" : "")
            md += "\(row.matched)/\(row.events) (\(row.accuracy)) | \(row.wrong) | \(row.correctTurns)/\(row.expectedTurns) | \(row.ms(Stats.percentile(row.matchLatencies, 50))) / \(row.ms(Stats.percentile(row.matchLatencies, 95))) |\n"
        }
        md += "\n### CPU cost (\(sampler ? "sampled" : "synth") runs, this Mac, release build)\n\n"
        md += String(format: "Per 256-sample buffer (5.8 ms of audio): mean %.0f µs, p99 %.0f µs, max %.0f µs → %.1f %% of real time on average.\n\n",
                     Stats.mean(cpu) * 1e6, Stats.percentile(cpu, 99) * 1e6, (cpu.max() ?? 0) * 1e6, 100 * Stats.mean(cpu) / (256.0 / 44_100))

        if sampler, let ode = perfs.first(where: { $0.piece == BundledScores.odeToJoy }) {
            // Demo recording for the app: the first Ode to Joy interpretation with light room noise.
            let demo = Scenario.pink20dB.apply(ode.audio)
            try WAV.write(demo, to: outDir.appendingPathComponent("ode_to_joy_demo.wav"))
        }
    }
    md += try choraleBench()
    md += """

    ## Definitions

    * **Event**: one attack moment in the score (a melody note, or melody + left-hand chord struck together).
      *Matched* = the follower advanced to exactly that event within 100 ms of its true onset.
    * **Turn latency**: time from the true onset of the note that triggers a page turn to the moment
      the pipeline had processed enough audio to emit the turn. This is *algorithmic* latency (analysis
      windows + detection delay + processing). On a device add the audio input latency (one 256-sample
      I/O buffer = 5.8 ms plus the hardware/driver latency, typically a few ms more) and the UI
      animation start. Because of **early roll** the turn is triggered at the *start* of the last measure
      of the page, so the performer sees the next page a whole measure before needing it.
    * **Match latency**: same measurement for every correctly matched event.

    """
    try md.write(to: outDir.appendingPathComponent("results.md"), atomically: true, encoding: .utf8)
    print(md)
}

/// Wall-clock measurement through the real AVAudioEngine render loop (real time, not offline).
func realtime(muted: Bool) throws {
    let score = try BundledScores.load(BundledScores.odeToJoy)
    let t = Timeline(score: score)
    var plan = PerformancePlan(timeline: t)
    let audio = Scenario.pink20dB.apply(try SamplerRenderer.render(plan))
    plan = SamplerRenderer.quantisedEventTimes(plan)
    PitchTemplates.warmUp()
    let live = LiveAudioEngine()
    live.outputVolume = muted ? 0 : 1
    var session: PerformanceSession!
    var wallTurn: [Double] = [], wallMatch: [Double] = [], chunkSizes = Set<Int>(), procTimes: [Double] = []
    var turns = 0
    let done = DispatchSemaphore(value: 0)
    live.onChunk = { chunk in
        let sr = live.sampleRate
        let t0 = DispatchTime.now().uptimeNanoseconds
        let updates = session.process(chunk.samples)
        let now = DispatchTime.now().uptimeNanoseconds
        procTimes.append(Double(now - t0) / 1e9)
        chunkSizes.insert(chunk.samples.count)
        let lastIndex = chunk.firstSampleIndex + chunk.samples.count - 1
        for u in updates {
            guard case .advanced = u.match.outcome else { continue }
            let onsetSample = plan.eventTimes[u.position.eventIndex] * sr
            let captured = Double(chunk.hostTimeOfLastSample) / 1e9 - (Double(lastIndex) - onsetSample) / sr
            let lat = Double(now) / 1e9 - captured
            wallMatch.append(lat)
            if let p = u.turnToPage { wallTurn.append(lat); turns += 1; print(String(format: "turn → page %d, wall latency %.1f ms", p + 1, lat * 1000)) }
        }
    }
    live.onFinished = { done.signal() }
    let sr = try live.start(.recording(samples: audio, sampleRate: 44_100))
    session = PerformanceSession(timeline: t, layout: PageLayout(score: score), analyzerSettings: { var a = AudioAnalyzer.Settings(); a.sampleRate = sr; return a }())
    print("Playing \(String(format: "%.1f", Double(audio.count) / sr)) s in real time (I/O buffer \(live.ioBufferFrames) frames)…")
    done.wait()
    live.stop()
    Thread.sleep(forTimeInterval: 0.2)
    let report = String(format: """
    Real-time run (AVAudioEngine render loop, Ode to Joy, sampled piano + pink noise 20 dB):
      callback buffer sizes: %@
      turns: %d of 4 expected
      wall-clock onset→turn latency: mean %.1f ms, max %.1f ms
      wall-clock onset→match latency (all %d matched events): p50 %.1f ms, p95 %.1f ms, max %.1f ms
      analysis CPU per callback: mean %.0f µs, max %.0f µs
    """, chunkSizes.sorted().map(String.init).joined(separator: ","), turns,
        Stats.mean(wallTurn) * 1000, (wallTurn.max() ?? .nan) * 1000, wallMatch.count,
        Stats.percentile(wallMatch, 50) * 1000, Stats.percentile(wallMatch, 95) * 1000, (wallMatch.max() ?? .nan) * 1000,
        Stats.mean(procTimes) * 1e6, (procTimes.max() ?? 0) * 1e6)
    print(report)
    try FileManager.default.createDirectory(atPath: "bench-output", withIntermediateDirectories: true)
    try report.write(toFile: "bench-output/realtime.txt", atomically: true, encoding: .utf8)
}

switch command {
case "chorale":
    print(try choraleBench())
case "realtime":
    try realtime(muted: !args.contains("--audible"))
case "bench":
    try bench()
case "clicks":
    clickTrace()
case "trace":
    try debugTrace(piece: args.dropFirst().first ?? BundledScores.odeToJoy, tempoScale: Double(args.dropFirst(2).first ?? "1") ?? 1,
                   sampler: args.contains("--sampler"), noisy: args.contains("--noisy"))
default:
    print("usage: scoreflow-bench [bench|trace <piece> <tempoScale>]")
}
