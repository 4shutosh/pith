import Foundation
import PithMacCore
import XCTest

final class ParagraphMapTests: XCTestCase {
    private func slot(_ location: Int, _ length: Int, _ id: String, depth: UInt32 = 0) -> ParagraphSlot {
        ParagraphSlot(range: NSRange(location: location, length: length), depth: depth, blockId: id)
    }

    private var threeParagraphs: ParagraphMap {
        ParagraphMap(slots: [slot(0, 5, "a"), slot(7, 3, "b", depth: 1), slot(12, 4, "c")])
    }

    func testTypingInsideAParagraphGrowsItAndMovesTheRest() {
        var map = threeParagraphs
        map.shift(editing: NSRange(location: 8, length: 0), insertedLength: 2)
        XCTAssertEqual(map.slots, [slot(0, 5, "a"), slot(7, 5, "b", depth: 1), slot(14, 4, "c")])
    }

    func testTypingBetweenParagraphsOnlyMovesTheOnesAfter() {
        var map = threeParagraphs
        map.shift(editing: NSRange(location: 6, length: 0), insertedLength: 3)
        XCTAssertEqual(map.slots, [slot(0, 5, "a"), slot(10, 3, "b", depth: 1), slot(15, 4, "c")])
    }

    func testDeletingAcrossABoundaryMergesIntoTheFirstParagraph() {
        var map = threeParagraphs
        map.shift(editing: NSRange(location: 3, length: 6), insertedLength: 0)
        XCTAssertEqual(map.slots, [slot(0, 4, "a"), slot(6, 4, "c")])
    }

    func testLookupsByPositionBlockAndRange() {
        let map = threeParagraphs
        XCTAssertEqual(map.slot(containing: 5)?.blockId, "a")
        XCTAssertNil(map.slot(containing: 6))
        XCTAssertEqual(map.slot(containing: 7)?.blockId, "b")
        XCTAssertEqual(map.slot(for: "c")?.range, NSRange(location: 12, length: 4))
        XCTAssertTrue(map.isWithinOneParagraph(NSRange(location: 1, length: 4)))
        XCTAssertFalse(map.isWithinOneParagraph(NSRange(location: 4, length: 4)))
        XCTAssertFalse(map.isWithinOneParagraph(NSRange(location: 6, length: 0)))
    }

    func testOnlyAPlaceTouchingNoParagraphIsBetweenParagraphs() {
        let map = threeParagraphs
        XCTAssertTrue(map.isBetweenParagraphs(NSRange(location: 6, length: 0)))
        XCTAssertTrue(map.isBetweenParagraphs(NSRange(location: 11, length: 0)))
        XCTAssertFalse(map.isBetweenParagraphs(NSRange(location: 5, length: 0)))
        XCTAssertFalse(map.isBetweenParagraphs(NSRange(location: 7, length: 0)))
        XCTAssertFalse(map.isBetweenParagraphs(NSRange(location: 6, length: 2)))
        XCTAssertFalse(ParagraphMap().isBetweenParagraphs(NSRange(location: 0, length: 0)))
    }
}
