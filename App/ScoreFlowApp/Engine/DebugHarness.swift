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
        if args.contains("-selfTestDemo") {
            Task { await selfTestDemo() }
            return true
        }
        return false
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
