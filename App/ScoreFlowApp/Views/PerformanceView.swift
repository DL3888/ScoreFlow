import SwiftUI
import SwiftData
import ScoreFlow

/// The performance screen: the current page, the controls, and a status strip.
struct PerformanceView: View {
    @Bindable var item: ScoreItem
    @State private var controller: PerformanceController?
    @State private var loadError: String?
    @State private var showSettings = false
    @AppStorage("showTrackingCursor") private var showCursor = true

    var body: some View {
        Group {
            if let c = controller {
                content(c)
            } else if let loadError {
                ContentUnavailableView("Cannot open score", systemImage: "exclamationmark.triangle", description: Text(loadError))
            } else {
                ProgressView()
            }
        }
        .navigationTitle(item.title)
        .task(id: item.persistentModelID) { load() }
        .onDisappear {
            controller?.stop()
            if let c = controller { item.lastPage = c.currentPage }
        }
    }

    private func load() {
        do {
            let score = try ScoreStore.score(for: item)
            controller = PerformanceController(score: score, takeRepeats: item.takeRepeats,
                                               earlyRollMeasures: item.earlyRollMeasures,
                                               measuresPerPage: item.measuresPerPage, startPage: 0)
            item.lastOpened = .now
            #if DEBUG
            if DebugHarness.autoplayDemo, let c = controller {
                c.muted = DebugHarness.muteDemo
                c.playDemoRecording()
            }
            #endif
        } catch {
            loadError = error.localizedDescription
        }
    }

    @ViewBuilder
    private func content(_ c: PerformanceController) -> some View {
        VStack(spacing: 0) {
            controls(c)
            Divider()
            pages(c)
            Divider()
            status(c)
        }
        .alert("ScoreFlow", isPresented: Binding(get: { c.errorMessage != nil }, set: { if !$0 { c.errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(c.errorMessage ?? "") }
        .sheet(isPresented: $showSettings) { settings(c) }
    }

    // MARK: Pages with a horizontal slide, like a manual page swipe.

    private func pages(_ c: PerformanceController) -> some View {
        let measures = c.layout.measures(onPage: c.currentPage)
        let edge: Edge = c.turnDirection == .forward ? .trailing : .leading
        return ZStack {
            Color.gray.opacity(0.15)
            ScorePageView(score: c.score, measures: measures, pageNumber: c.currentPage, pageCount: c.pageCount,
                          highlightedMeasure: showCursor ? c.currentMeasure : nil)
                .aspectRatio(0.74, contentMode: .fit)
                .shadow(radius: 3)
                .padding(12)
                .id(c.currentPage)
                .transition(.asymmetric(insertion: .move(edge: edge), removal: .move(edge: edge == .trailing ? .leading : .trailing)))
        }
        .clipped()
        .animation(.easeInOut(duration: 0.35), value: c.currentPage)
        .gesture(DragGesture(minimumDistance: 30).onEnded { v in
            if v.translation.width < -40 { c.turnPage(by: 1) } else if v.translation.width > 40 { c.turnPage(by: -1) }
        })
    }

    private func controls(_ c: PerformanceController) -> some View {
        HStack(spacing: 12) {
            switch c.mode {
            case .idle:
                Button { Task { await c.startListening() } } label: { Label("Listen", systemImage: "mic.fill") }
                    .buttonStyle(.borderedProminent)
                if item.isDemo && item.title.hasPrefix("Ode to Joy") {
                    Button { c.playDemoRecording() } label: { Label("Play demo recording", systemImage: "play.fill") }
                        .buttonStyle(.bordered)
                        .help("Plays a recorded performance and tracks it live: works without a microphone (e.g. in the Simulator).")
                }
            case .listening, .playingDemo:
                Button(role: .destructive) { c.stop() } label: { Label("Stop", systemImage: "stop.fill") }
                    .buttonStyle(.borderedProminent).tint(.red)
                Label(c.mode == .listening ? "Listening…" : "Following the recording…", systemImage: "waveform")
                    .foregroundStyle(.secondary)
                    .symbolEffect(.variableColor.iterative, isActive: true)
            }
            Spacer()
            Button { c.turnPage(by: -1) } label: { Image(systemName: "chevron.left") }
                .keyboardShortcut(.leftArrow, modifiers: [])
            Button { c.turnPage(by: 1) } label: { Image(systemName: "chevron.right") }
                .keyboardShortcut(.rightArrow, modifiers: [])
            Button { c.resetTracking() } label: { Image(systemName: "backward.end.fill") }
                .help("Back to the beginning")
                .disabled(c.mode != .idle)
            Button { showSettings = true } label: { Image(systemName: "slider.horizontal.3") }
                .disabled(c.mode != .idle)
        }
        .padding(.horizontal).padding(.vertical, 8)
    }

    private func status(_ c: PerformanceController) -> some View {
        HStack(spacing: 18) {
            stat("Bar", c.currentMeasure.map { c.score.measures[$0].number } ?? "–")
            stat("Tempo", c.tempo.map { "♩ = \(Int($0.rounded()))" } ?? "–")
            stat("Match", c.currentMeasure == nil ? "–" : "\(Int((c.confidence * 100).rounded())) %")
            stat("Heard", c.heardNotes.isEmpty ? "–" : c.heardNotes.joined(separator: " "))
            stat("Turn latency", c.lastTurnLatencyMs.map { String(format: "%.0f ms", $0) } ?? "–")
            Spacer()
            ProgressView(value: Double(min(1, c.inputLevel * 4))).frame(width: 70)
                .help("Input level")
        }
        .font(.callout.monospacedDigit())
        .padding(.horizontal).padding(.vertical, 6)
        .background(.bar)
    }

    private func stat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(label).font(.caption2).foregroundStyle(.secondary)
            Text(value).lineLimit(1)
        }
    }

    private func settings(_ c: PerformanceController) -> some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("Play repeats", isOn: Binding(get: { c.takeRepeats }, set: { c.takeRepeats = $0; item.takeRepeats = $0 }))
                    Stepper("Turn \(c.earlyRollMeasures) bar\(c.earlyRollMeasures == 1 ? "" : "s") before the page ends",
                            value: Binding(get: { c.earlyRollMeasures }, set: { c.earlyRollMeasures = $0; item.earlyRollMeasures = $0 }), in: 0...3)
                    if !c.score.hasEngravedPageBreaks {
                        Stepper("\(c.measuresPerPage) bars per page",
                                value: Binding(get: { c.measuresPerPage }, set: { c.measuresPerPage = $0; item.measuresPerPage = $0 }), in: 2...32)
                    }
                    Toggle("Highlight the bar being played", isOn: $showCursor)
                } header: { Text("Before you play") } footer: {
                    Text("Structure is fixed before the performance: ScoreFlow unrolls repeats and D.C./D.S. jumps into one straight path and only listens for the current bar and the next two.")
                }
                Section("This score") {
                    LabeledContent("Bars written / played", value: "\(c.score.measures.count) / \(c.timeline.playOrder.count)")
                    LabeledContent("Pages", value: "\(c.pageCount)" + (c.score.hasEngravedPageBreaks ? " (engraved breaks)" : ""))
                    LabeledContent("Attack events", value: "\(c.timeline.events.count)")
                }
            }
            .navigationTitle("Performance settings")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showSettings = false } } }
        }
        .frame(minWidth: 420, minHeight: 380)
    }
}
