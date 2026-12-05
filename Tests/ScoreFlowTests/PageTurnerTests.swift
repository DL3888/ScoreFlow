import XCTest
@testable import ScoreFlow

final class PageTurnerTests: XCTestCase {

    func testOdeToJoyPagesFollowEngravedBreaks() throws {
        let s = try BundledScores.load(BundledScores.odeToJoy)
        let layout = PageLayout(score: s)
        XCTAssertEqual(layout.pageCount, 3)
        XCTAssertEqual(layout.measures(onPage: 0), Array(0...5))
        XCTAssertEqual(layout.measures(onPage: 1), Array(6...11))
        XCTAssertEqual(layout.measures(onPage: 2), Array(12...15))
    }

    func testEarlyRollTurnsOneMeasureBeforeThePageEnds() throws {
        let s = try BundledScores.load(BundledScores.odeToJoy)
        let t = Timeline(score: s)
        let turner = PageTurner(layout: PageLayout(score: s), playOrder: t.playOrder, earlyRollMeasures: 1)
        let turns = turner.expectedTurns()
        // occurrence (0-based) → page:
        //   bar 6 → p2;  bar 12 → p3;  bar 16 (repeat goes back to bar 9) → p2 (backward);  bar 12 again → p3
        XCTAssertEqual(turns.map(\.occurrence), [5, 11, 15, 19])
        XCTAssertEqual(turns.map(\.page), [1, 2, 1, 2])
    }

    func testNoEarlyRollTurnsOnTheFirstMeasureOfTheNewPage() throws {
        let s = try BundledScores.load(BundledScores.odeToJoy)
        let t = Timeline(score: s)
        let turner = PageTurner(layout: PageLayout(score: s), playOrder: t.playOrder, earlyRollMeasures: 0)
        XCTAssertEqual(turner.expectedTurns().map(\.occurrence), [6, 12, 16, 20])
    }

    func testFallbackMeasuresPerPage() {
        let s = distinctScore(count: 10)
        let layout = PageLayout(score: s, measuresPerPage: 4)
        XCTAssertEqual(layout.pageOfMeasure, [0, 0, 0, 0, 1, 1, 1, 1, 2, 2])
    }

    func testTurnerIgnoresRepeatedUpdates() {
        var turner = PageTurner(layout: PageLayout(pageOfMeasure: [0, 0, 1, 1]), playOrder: [0, 1, 2, 3])
        XCTAssertNil(turner.update(occurrence: 0))
        XCTAssertEqual(turner.update(occurrence: 1), 1)
        XCTAssertNil(turner.update(occurrence: 1))
        XCTAssertNil(turner.update(occurrence: 2))
    }
}
