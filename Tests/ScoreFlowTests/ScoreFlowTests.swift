import XCTest
@testable import ScoreFlow

final class ScoreFlowTests: XCTestCase {
    func testMockMelodyLoading() {
        XCTAssertEqual(mockMonophonicMelody.count, 2)
        XCTAssertEqual(mockMonophonicMelody[0].notes.count, 4)
        XCTAssertEqual(mockMonophonicMelody[1].notes.count, 4)
    }
}
