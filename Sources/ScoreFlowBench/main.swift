import Foundation
import ScoreFlow

let args = CommandLine.arguments.dropFirst()
let command = args.first ?? "bench"

func debugTrace(piece: String, tempoScale: Double) throws {
    let score = try BundledScores.load(piece)
    let t = Timeline(score: score)
    var style = PerformancePlan.Style()
    style.tempoScale = tempoScale
    let plan = PerformancePlan(timeline: t, style: style)
    let audio = PianoSynth.render(plan)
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

switch command {
case "clicks":
    clickTrace()
case "trace":
    try debugTrace(piece: args.dropFirst().first ?? BundledScores.odeToJoy, tempoScale: Double(args.dropFirst(2).first ?? "1") ?? 1)
default:
    print("usage: scoreflow-bench [bench|trace <piece> <tempoScale>]")
}
