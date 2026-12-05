import Foundation
import AVFoundation

/// Real-time audio I/O around AVAudioEngine.
///
/// Two sources, same downstream path:
/// * **Microphone**: an `AVAudioSinkNode` on the input node. The sink is called on the real-time
///   audio thread with each hardware I/O buffer (256 frames when the session grants it).
///   We do *not* use `installTap`: Apple documents its buffer size as 100–400 ms, and we measured
///   4410-frame (100 ms) deliveries on macOS even when asking for 256, which alone would eat half
///   the 200 ms budget.
/// * **Recording** (demo / simulator without a microphone): an `AVAudioSourceNode` plays the file
///   through the speakers and hands the very same samples to the analyzer, buffer by buffer, as
///   the hardware consumes them. This reproduces live timing exactly.
///
/// The real-time callback only copies samples and dispatches them to a serial analysis queue,
/// stamped with the host time at which the buffer was captured/played.
public final class LiveAudioEngine {
    public enum Source {
        case microphone
        case recording(samples: [Float], sampleRate: Double)
    }

    /// One buffer of mono samples. `hostTimeOfLastSample` is when the newest sample was captured
    /// (microphone) or handed to the output (recording), in `DispatchTime` nanoseconds.
    public struct Chunk: Sendable {
        public var samples: [Float]
        public var firstSampleIndex: Int
        public var hostTimeOfLastSample: UInt64
    }

    public private(set) var sampleRate: Double = 44_100
    public private(set) var ioBufferFrames: Int = 0
    public private(set) var isRunning = false
    /// Input latency reported by the OS (seconds), for the UI / measurements.
    public private(set) var reportedInputLatency: Double = 0

    public let analysisQueue = DispatchQueue(label: "scoreflow.analysis", qos: .userInteractive)
    /// Called on `analysisQueue`.
    public var onChunk: ((Chunk) -> Void)?
    /// Called on `analysisQueue` when a recording has finished playing.
    public var onFinished: (() -> Void)?

    /// Playback volume for `.recording` (0 = analyse silently, used by the benchmark).
    public var outputVolume: Float = 1

    private var engine = AVAudioEngine()
    private var sampleCounter = 0

    public init() {}

    /// Ask for 44.1 kHz / 256-frame buffers (iOS). The OS may grant something close (e.g. 48 kHz).
    public static func configureSession(forMicrophone: Bool) throws {
        #if os(iOS)
        let s = AVAudioSession.sharedInstance()
        try s.setCategory(forMicrophone ? .playAndRecord : .playback, mode: .measurement,
                          options: forMicrophone ? [.defaultToSpeaker, .allowBluetoothA2DP] : [])
        try s.setPreferredSampleRate(44_100)
        try s.setPreferredIOBufferDuration(256.0 / 44_100.0)
        try s.setActive(true)
        #endif
    }

    /// Returns the sample rate the analyzer must be configured with.
    @discardableResult
    public func start(_ source: Source) throws -> Double {
        stop()
        engine = AVAudioEngine()
        sampleCounter = 0
        switch source {
        case .microphone:
            try LiveAudioEngine.configureSession(forMicrophone: true)
            let input = engine.inputNode
            let format = input.inputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0 else {
                throw NSError(domain: "ScoreFlow", code: 1, userInfo: [NSLocalizedDescriptionKey: "No microphone available."])
            }
            sampleRate = format.sampleRate
            let sink = AVAudioSinkNode { [weak self] _, frames, abl -> OSStatus in
                guard let self else { return noErr }
                let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: abl))
                guard let first = buffers.first, let data = first.mData else { return noErr }
                let n = Int(frames)
                let ptr = data.assumingMemoryBound(to: Float.self)
                // Interleaved multi-channel input: take channel 0.
                let stride = Int(first.mNumberChannels)
                var mono = [Float](repeating: 0, count: n)
                for i in 0..<n { mono[i] = ptr[i * max(1, stride)] }
                self.deliver(mono, hostTime: DispatchTime.now().uptimeNanoseconds)
                return noErr
            }
            engine.attach(sink)
            engine.connect(input, to: sink, format: format)
            #if os(iOS)
            reportedInputLatency = AVAudioSession.sharedInstance().inputLatency
            ioBufferFrames = Int((AVAudioSession.sharedInstance().ioBufferDuration * sampleRate).rounded())
            #endif

        case .recording(let samples, let sr):
            try LiveAudioEngine.configureSession(forMicrophone: false)
            sampleRate = sr
            let format = AVAudioFormat(standardFormatWithSampleRate: sr, channels: 1)!
            var position = 0
            var finished = false
            let node = AVAudioSourceNode(format: format) { [weak self] _, _, frameCount, abl -> OSStatus in
                let buffers = UnsafeMutableAudioBufferListPointer(abl)
                let n = Int(frameCount)
                var chunk = [Float](repeating: 0, count: n)
                for i in 0..<n where position + i < samples.count { chunk[i] = samples[position + i] }
                for b in buffers {
                    let p = b.mData!.assumingMemoryBound(to: Float.self)
                    chunk.withUnsafeBufferPointer { p.update(from: $0.baseAddress!, count: n) }
                }
                position += n
                guard let self else { return noErr }
                if position - n < samples.count {
                    self.deliver(chunk, hostTime: DispatchTime.now().uptimeNanoseconds)
                } else if !finished {
                    finished = true
                    self.analysisQueue.async { self.onFinished?() }
                }
                return noErr
            }
            engine.attach(node)
            engine.connect(node, to: engine.mainMixerNode, format: format)
        }
        engine.mainMixerNode.outputVolume = outputVolume
        engine.prepare()
        try engine.start()
        isRunning = true
        #if os(macOS)
        ioBufferFrames = Int(engine.outputNode.auAudioUnit.maximumFramesToRender)
        #endif
        return sampleRate
    }

    public func stop() {
        guard isRunning else { return }
        engine.stop()
        isRunning = false
    }

    private func deliver(_ samples: [Float], hostTime: UInt64) {
        let chunk = Chunk(samples: samples, firstSampleIndex: sampleCounter, hostTimeOfLastSample: hostTime)
        sampleCounter += samples.count
        analysisQueue.async { [weak self] in self?.onChunk?(chunk) }
    }
}
