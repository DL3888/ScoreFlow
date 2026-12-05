import Foundation

/// Which written measures are on which page.
public struct PageLayout: Hashable, Sendable {
    /// Page index of each *written* measure.
    public let pageOfMeasure: [Int]
    public var pageCount: Int { (pageOfMeasure.max() ?? 0) + 1 }

    /// Use the engraver's page breaks (MusicXML `<print new-page="yes">`) when present, so the
    /// pages match the printed/PDF score; otherwise fall back to a fixed number of measures per page.
    public init(score: Score, measuresPerPage: Int = 8) {
        var pages: [Int] = []
        var page = 0
        if score.hasEngravedPageBreaks {
            for (i, m) in score.measures.enumerated() {
                if i > 0 && m.newPage { page += 1 }
                pages.append(page)
            }
        } else {
            let per = max(1, measuresPerPage)
            pages = score.measures.indices.map { $0 / per }
        }
        pageOfMeasure = pages
    }

    public init(pageOfMeasure: [Int]) { self.pageOfMeasure = pageOfMeasure }

    public func measures(onPage p: Int) -> [Int] { pageOfMeasure.indices.filter { pageOfMeasure[$0] == p } }
}

/// Decides when to turn and to which page.
///
/// "Early roll": the page is turned when the performer *starts* the last `earlyRollMeasures`
/// measure(s) before a page change in the play order. A human page-turner does the same: you
/// never want the turn to arrive late, and pianists glance ahead, not at the bar they are playing.
/// Because this works on the flattened play order, a repeat that goes back to an earlier page
/// produces a *backward* turn at the right time.
public struct PageTurner: Sendable {
    public let layout: PageLayout
    public let playOrder: [Int]
    public var earlyRollMeasures: Int
    public private(set) var currentPage: Int

    public init(layout: PageLayout, playOrder: [Int], earlyRollMeasures: Int = 1) {
        self.layout = layout
        self.playOrder = playOrder
        self.earlyRollMeasures = earlyRollMeasures
        currentPage = playOrder.first.map { layout.pageOfMeasure[$0] } ?? 0
    }

    /// The page that should be on screen while the performer is in occurrence `occ`.
    public func targetPage(forOccurrence occ: Int) -> Int {
        guard !playOrder.isEmpty else { return 0 }
        let here = layout.pageOfMeasure[playOrder[min(occ, playOrder.count - 1)]]
        // Look ahead: if any of the next `earlyRoll` measures is on another page, show that page.
        for k in 1...max(1, earlyRollMeasures) where earlyRollMeasures > 0 {
            let ahead = occ + k
            guard ahead < playOrder.count else { break }
            let p = layout.pageOfMeasure[playOrder[ahead]]
            if p != here { return p }
        }
        return here
    }

    /// Call whenever the follower moves. Returns the new page if a turn should happen now.
    public mutating func update(occurrence: Int) -> Int? {
        let target = targetPage(forOccurrence: occurrence)
        guard target != currentPage else { return nil }
        currentPage = target
        return target
    }

    public mutating func reset() { currentPage = playOrder.first.map { layout.pageOfMeasure[$0] } ?? 0 }

    /// All turns a perfect performance would produce: (occurrence that triggers it, new page).
    public func expectedTurns() -> [(occurrence: Int, page: Int)] {
        var copy = self
        copy.reset()
        var turns: [(Int, Int)] = []
        for occ in playOrder.indices {
            if let p = copy.update(occurrence: occ) { turns.append((occ, p)) }
        }
        return turns
    }
}
