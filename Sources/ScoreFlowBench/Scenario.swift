import Foundation
import ScoreFlow

/// Acoustic conditions for the benchmark. Levels are relative to the music's RMS.
enum Scenario: String, CaseIterable {
    case clean
    case pink20dB          // broadband room noise 20 dB below the music
    case pink10dB          // ... 10 dB below (a noisy room)
    case humRumble         // 60 Hz mains hum + harmonics + 25 Hz HVAC rumble, 6 dB below the music
    case clicks            // page rustles / bench knocks, 1 per second, loud
    case roomNoise         // all of the above at moderate levels
    case pink0dB           // stress test: noise as loud as the music
    case humLoud           // stress test: hum + rumble 6 dB LOUDER than the music

    func apply(_ audio: [Float]) -> [Float] {
        let n = audio.count
        let r = NoiseMaker.rms(audio)
        switch self {
        case .clean: return audio
        case .pink20dB: return NoiseMaker.mix(audio, NoiseMaker.pink(count: n, rms: r * 0.1))
        case .pink10dB: return NoiseMaker.mix(audio, NoiseMaker.pink(count: n, rms: r * 0.316))
        case .humRumble: return NoiseMaker.mix(audio, NoiseMaker.humAndRumble(count: n, rms: r * 0.5))
        case .clicks: return NoiseMaker.mix(audio, NoiseMaker.clicks(count: n, perSecond: 1, peak: r * 6))
        case .roomNoise:
            var x = NoiseMaker.mix(audio, NoiseMaker.pink(count: n, rms: r * 0.1))
            x = NoiseMaker.mix(x, NoiseMaker.humAndRumble(count: n, rms: r * 0.3))
            return NoiseMaker.mix(x, NoiseMaker.clicks(count: n, perSecond: 0.5, peak: r * 4))
        case .pink0dB: return NoiseMaker.mix(audio, NoiseMaker.pink(count: n, rms: r))
        case .humLoud: return NoiseMaker.mix(audio, NoiseMaker.humAndRumble(count: n, rms: r * 2))
        }
    }

    var label: String {
        switch self {
        case .clean: return "Clean"
        case .pink20dB: return "Pink noise, SNR 20 dB"
        case .pink10dB: return "Pink noise, SNR 10 dB"
        case .humRumble: return "60 Hz hum + 25 Hz rumble, SNR 6 dB"
        case .clicks: return "Mechanical clicks (1/s)"
        case .roomNoise: return "Combined room noise"
        case .pink0dB: return "Stress: pink noise, SNR 0 dB"
        case .humLoud: return "Stress: hum + rumble, SNR −6 dB"
        }
    }
}
