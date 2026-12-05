import Foundation
import AVFoundation

public enum AudioFileLoader {
    /// Decode any audio file AVFoundation can read into mono Float samples.
    public static func loadMono(url: URL) throws -> (samples: [Float], sampleRate: Double) {
        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat
        let frames = AVAudioFrameCount(file.length)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        try file.read(into: buffer)
        let n = Int(buffer.frameLength)
        let channels = Int(format.channelCount)
        var mono = [Float](repeating: 0, count: n)
        if let data = buffer.floatChannelData {
            for c in 0..<channels {
                let p = data[c]
                for i in 0..<n { mono[i] += p[i] / Float(channels) }
            }
        }
        return (mono, format.sampleRate)
    }
}

extension BundledScores {
    /// A 60 s recording of the Ode to Joy demo score: sampled grand piano (rendered by
    /// `scoreflow-bench` from a humanised performance with rubato) plus light room noise.
    public static var demoRecordingURL: URL? {
        Bundle.module.url(forResource: "ode_to_joy_demo", withExtension: "m4a", subdirectory: "Resources")
            ?? Bundle.module.url(forResource: "ode_to_joy_demo", withExtension: "m4a")
    }
}
