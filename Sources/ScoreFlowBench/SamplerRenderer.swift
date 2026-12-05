import Foundation
import AVFoundation
import ScoreFlow

/// Renders a performance with a *sampled* piano: macOS ships a General MIDI sound bank
/// (gs_instruments.dls) whose program 0 is an acoustic grand. Much closer to a real piano than
/// the additive `PianoSynth` (real attack noise, real partial structure, real decay), and the
/// timing ground truth is still exact because we schedule the notes ourselves.
enum SamplerRenderer {
    static let soundBank = URL(fileURLWithPath: "/System/Library/Components/CoreAudio.component/Contents/Resources/gs_instruments.dls")

    static func render(_ plan: PerformancePlan, sampleRate: Double = 44_100) throws -> [Float] {
        let engine = AVAudioEngine()
        let sampler = AVAudioUnitSampler()
        engine.attach(sampler)
        let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1)!
        engine.connect(sampler, to: engine.mainMixerNode, format: format)
        let block: AVAudioFrameCount = 64        // note timing quantised to 64 samples (1.5 ms)
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: block)
        try sampler.loadSoundBankInstrument(at: soundBank, program: 0,
                                            bankMSB: UInt8(kAUSampler_DefaultMelodicBankMSB),
                                            bankLSB: UInt8(kAUSampler_DefaultBankLSB))
        try engine.start()

        struct Cmd { var sample: Int; var on: Bool; var midi: UInt8; var vel: UInt8 }
        var cmds: [Cmd] = []
        for n in plan.notes {
            let s = Int(n.start * sampleRate)
            cmds.append(Cmd(sample: s, on: true, midi: UInt8(n.midi), vel: UInt8(max(1, min(127, Int(n.velocity * 110))))))
            cmds.append(Cmd(sample: s + Int(n.duration * sampleRate), on: false, midi: UInt8(n.midi), vel: 0))
        }
        // Note-offs before note-ons at the same sample (repeated notes).
        cmds.sort { $0.sample != $1.sample ? $0.sample < $1.sample : (!$0.on && $1.on) }

        let total = Int(plan.duration * sampleRate)
        var out = [Float](); out.reserveCapacity(total)
        let buffer = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: block)!
        var ci = 0
        var pos = 0
        while pos < total {
            while ci < cmds.count && cmds[ci].sample < pos + Int(block) {
                let c = cmds[ci]
                if c.on { sampler.startNote(c.midi, withVelocity: c.vel, onChannel: 0) }
                else { sampler.stopNote(c.midi, onChannel: 0) }
                ci += 1
            }
            let status = try engine.renderOffline(block, to: buffer)
            guard status == .success else { break }
            let ch = buffer.floatChannelData![0]
            out.append(contentsOf: UnsafeBufferPointer(start: ch, count: Int(buffer.frameLength)))
            pos += Int(block)
        }
        engine.stop()
        return out
    }

    /// The truth for a sampler render is the block-quantised start time (notes start at the
    /// beginning of the 64-sample block in which they were scheduled).
    static func quantisedEventTimes(_ plan: PerformancePlan, sampleRate: Double = 44_100) -> PerformancePlan {
        var p = plan
        p.eventTimes = plan.eventTimes.map { (($0 * sampleRate) / 64).rounded(.down) * 64 / sampleRate }
        return p
    }
}

enum WAV {
    /// 16-bit PCM mono WAV.
    static func write(_ samples: [Float], sampleRate: Int = 44_100, to url: URL) throws {
        var d = Data()
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        let peak = max(1e-6, samples.map(abs).max() ?? 1)
        let gain = min(1, 0.9 / peak)
        d.append(contentsOf: Array("RIFF".utf8)); u32(UInt32(36 + samples.count * 2))
        d.append(contentsOf: Array("WAVEfmt ".utf8)); u32(16); u16(1); u16(1)
        u32(UInt32(sampleRate)); u32(UInt32(sampleRate * 2)); u16(2); u16(16)
        d.append(contentsOf: Array("data".utf8)); u32(UInt32(samples.count * 2))
        for s in samples { u16(UInt16(bitPattern: Int16(max(-1, min(1, s * gain)) * 32767))) }
        try d.write(to: url)
    }
}
