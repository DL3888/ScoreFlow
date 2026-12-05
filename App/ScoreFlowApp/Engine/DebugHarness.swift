#if DEBUG
import SwiftUI
import ScoreFlow

/// Developer-only entry points, triggered by launch arguments (used to check the app headlessly):
///   -renderPages <dir>   render every page of the demo score to PNG files
///   -selfTestDemo        follow the bundled recording in real time through PerformanceController
///                        (output muted), print each page turn, then quit.
@MainActor
enum DebugHarness {
    static func runIfRequested() -> Bool {
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "-renderPages"), i + 1 < args.count {
            renderPages(to: URL(fileURLWithPath: args[i + 1]))
            exit(0)
        }
        if let i = args.firstIndex(of: "-snapshotDir"), i + 1 < args.count {
            scheduleWindowSnapshots(to: URL(fileURLWithPath: args[i + 1]))
        }
        if args.contains("-selfTestDemo") {
            Task { await selfTestDemo() }
            return true
        }
        return false
    }

    static var openDemo: Bool { CommandLine.arguments.contains("-openDemo") }
    static var autoplayDemo: Bool { CommandLine.arguments.contains("-autoplayDemo") }
    static var muteDemo: Bool { CommandLine.arguments.contains("-muted") }

    /// Draw the app window into PNGs at a few moments of the demo (no screen-recording permission
    /// needed: the view hierarchy is asked to draw itself into a bitmap).
    static func scheduleWindowSnapshots(to dir: URL) {
        #if os(macOS)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for (k, t) in [2.5, 14.0, 38.5, 50.0].enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + t) {
                guard let view = NSApp.windows.first(where: { $0.isVisible })?.contentView else { return }
                guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
                view.cacheDisplay(in: view.bounds, to: rep)
                if let png = rep.representation(using: .png, properties: [:]) {
                    try? png.write(to: dir.appendingPathComponent("app_\(k + 1).png"))
                    print("snapshot \(k + 1) at \(t)s")
                }
                if k == 3 { exit(0) }
            }
        }
        #endif
    }

    static func renderPages(to dir: URL) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for name in BundledScores.all {
            guard let score = try? BundledScores.load(name) else { continue }
            let layout = PageLayout(score: score)
            for p in 0..<layout.pageCount {
                let view = ScorePageView(score: score, measures: layout.measures(onPage: p), pageNumber: p,
                                         pageCount: layout.pageCount, highlightedMeasure: p == 0 ? 1 : nil)
                    .frame(width: 820, height: 1100)
                let r = ImageRenderer(content: view)
                r.scale = 2
                #if os(macOS)
                if let img = r.nsImage, let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
                   let png = rep.representation(using: .png, properties: [:]) {
                    try? png.write(to: dir.appendingPathComponent("\(name)_page\(p + 1).png"))
                }
                #endif
            }
        }
        print("rendered pages to \(dir.path)")
    }

    static func selfTestDemo() async {
        guard let score = try? BundledScores.load(BundledScores.odeToJoy) else { exit(2) }
        let c = PerformanceController(score: score, takeRepeats: true, earlyRollMeasures: 1, measuresPerPage: 8)
        c.muted = true
        c.playDemoRecording()
        var lastPage = c.currentPage
        let start = Date()
        print("self-test: playing demo recording (muted) in real time…")
        while c.mode == .playingDemo && Date().timeIntervalSince(start) < 75 {
            try? await Task.sleep(for: .milliseconds(20))
            if c.currentPage != lastPage {
                lastPage = c.currentPage
                print(String(format: "  t=%5.1fs  bar %@ → page %d  (detection latency %.0f ms, tempo ♩=%.0f)",
                             Date().timeIntervalSince(start), c.currentMeasure.map { c.score.measures[$0].number } ?? "?",
                             c.currentPage + 1, c.lastTurnLatencyMs ?? -1, c.tempo ?? 0))
            }
        }
        print("self-test: \(c.turnLatenciesMs.count) turns, last bar \(c.currentMeasure.map { c.score.measures[$0].number } ?? "?"), error: \(c.errorMessage ?? "none")")
        exit(c.turnLatenciesMs.count == 4 ? 0 : 1)
    }
}
#endif
