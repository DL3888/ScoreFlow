import Foundation
import AVFoundation
import Observation
import ScoreFlow

/// The bridge between the real-time engine (background queue) and SwiftUI (main thread).
///
/// Threading model:
///  audio thread  ──copy──▶  analysis queue (LiveAudioEngine.analysisQueue)
///                            PerformanceSession.process → analyzer → follower → page turner
///                ──Task { @MainActor }──▶  this object's published properties → SwiftUI
/// Only the main thread touches the properties below; only the analysis queue touches `session`.
@MainActor
@Observable
final class PerformanceController {
    enum Mode: Equatable { case idle, listening, playingDemo }
    enum TurnDirection { case forward, backward }

    let score: Score
    private(set) var timeline: Timeline
    private(set) var layout: PageLayout
    private(set) var turner: PageTurner

    private(set) var mode: Mode = .idle
    private(set) var currentPage = 0
    private(set) var turnDirection: TurnDirection = .forward
    private(set) var currentOccurrence: Int?
    private(set) var currentMeasure: Int?
    private(set) var tempo: Double?
    private(set) var confidence: Float = 0
    private(set) var heardNotes: [String] = []
    private(set) var inputLevel: Float = 0
    private(set) var lastTurnLatencyMs: Double?
    private(set) var turnLatenciesMs: [Double] = []
    private(set) var ioBufferFrames = 0
    private(set) var sampleRate: Double = 44_100
    var errorMessage: String?
    /// Silence the demo recording's playback (analysis still runs). Used by the self-test.
    var muted = false

    var takeRepeats: Bool { didSet { rebuild() } }
    var earlyRollMeasures: Int { didSet { rebuild() } }
    var measuresPerPage: Int { didSet { rebuild() } }

    @ObservationIgnored private let live = LiveAudioEngine()
    @ObservationIgnored nonisolated(unsafe) private var session: PerformanceSession?

    init(score: Score, takeRepeats: Bool, earlyRollMeasures: Int, measuresPerPage: Int, startPage: Int = 0) {
        self.score = score
        self.takeRepeats = takeRepeats
        self.earlyRollMeasures = earlyRollMeasures
        self.measuresPerPage = measuresPerPage
        let t = Timeline(score: score, options: PlaybackOptions(takeRepeats: takeRepeats))
        let l = PageLayout(score: score, measuresPerPage: measuresPerPage)
        timeline = t
        layout = l
        turner = PageTurner(layout: l, playOrder: t.playOrder, earlyRollMeasures: earlyRollMeasures)
        currentPage = min(max(0, startPage), l.pageCount - 1)
    }

    var pageCount: Int { layout.pageCount }

    private func rebuild() {
        stop()
        timeline = Timeline(score: score, options: PlaybackOptions(takeRepeats: takeRepeats))
        layout = PageLayout(score: score, measuresPerPage: measuresPerPage)
        turner = PageTurner(layout: layout, playOrder: timeline.playOrder, earlyRollMeasures: earlyRollMeasures)
        currentPage = min(currentPage, layout.pageCount - 1)
    }

    // MARK: - Start / stop

    func startListening() async {
        guard await Self.requestMicrophoneAccess() else {
            errorMessage = "Microphone access is off. Enable it in Settings › Privacy › Microphone to let ScoreFlow follow your playing."
            return
        }
        start(.microphone, mode: .listening)
    }

    func playDemoRecording() {
        guard let url = BundledScores.demoRecordingURL else { errorMessage = "Demo recording missing from the app bundle."; return }
        do {
            let (samples, sr) = try AudioFileLoader.loadMono(url: url)
            start(.recording(samples: samples, sampleRate: sr), mode: .playingDemo)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func start(_ source: LiveAudioEngine.Source, mode newMode: Mode) {
        stop()
        resetTracking()
        live.onChunk = nil
        live.outputVolume = muted ? 0 : 1
        do {
            let sr = try live.start(source)
            sampleRate = sr
            ioBufferFrames = live.ioBufferFrames
            var analyzer = AudioAnalyzer.Settings()
            analyzer.sampleRate = sr
            let s = PerformanceSession(timeline: timeline, layout: layout, analyzerSettings: analyzer,
                                       earlyRollMeasures: earlyRollMeasures)
            live.analysisQueue.sync { self.session = s }
            live.onChunk = { [weak self] chunk in self?.analyse(chunk) }
            live.onFinished = { [weak self] in Task { @MainActor in self?.stop() } }
            mode = newMode
        } catch {
            errorMessage = error.localizedDescription
            mode = .idle
        }
    }

    func stop() {
        live.stop()
        live.onChunk = nil
        mode = .idle
    }

    func resetTracking() {
        currentOccurrence = nil
        currentMeasure = nil
        tempo = nil
        confidence = 0
        heardNotes = []
        turnLatenciesMs = []
        lastTurnLatencyMs = nil
        turner.reset()
        turnDirection = .backward
        currentPage = turner.currentPage
    }

    // MARK: - Analysis queue

    /// Runs on the analysis queue.
    nonisolated private func analyse(_ chunk: LiveAudioEngine.Chunk) {
        guard let session else { return }
        let updates = session.process(chunk.samples)
        let level = session.analyzer.lastLevel
        guard !updates.isEmpty else {
            Task { @MainActor in self.inputLevel = level }
            return
        }
        Task { @MainActor in self.apply(updates, level: level) }
    }

    private func apply(_ updates: [PerformanceSession.Update], level: Float) {
        inputLevel = level
        for u in updates {
            let top = u.observation.newEnergy.enumerated().sorted { $0.element > $1.element }.prefix(3)
                .filter { $0.element > 0.5 }.map { Pitch.nameForMIDI($0.offset + SemitoneSpectrum.lowestMIDI) }
            heardNotes = top
            guard case .advanced = u.match.outcome else { continue }
            currentOccurrence = u.position.occurrence
            currentMeasure = u.position.measureIndex
            tempo = u.position.tempoQPM
            confidence = u.position.confidence
            if let p = u.turnToPage {
                let ms = (u.observation.decisionTime - u.observation.time) * 1000
                lastTurnLatencyMs = ms
                turnLatenciesMs.append(ms)
                turnDirection = p > currentPage ? .forward : .backward
                currentPage = p
            }
        }
    }

    // MARK: - Manual control

    func turnPage(by delta: Int) {
        let p = min(max(0, currentPage + delta), layout.pageCount - 1)
        guard p != currentPage else { return }
        turnDirection = delta > 0 ? .forward : .backward
        currentPage = p
    }

    // MARK: - Permissions

    static func requestMicrophoneAccess() async -> Bool {
        #if os(iOS)
        return await AVAudioApplication.requestRecordPermission()
        #else
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .audio)
        default: return false
        }
        #endif
    }
}
