import CoreGraphics
import PithCore
import PithMacCore
import XCTest

final class BlockDragAndSelectionTests: XCTestCase {
    @MainActor
    func testControllerDragDropSelectionAndKeyboardBoundaries() throws {
        let graph = try PithGraph.openInMemory()
        let controller = try OutlinerController(graph: graph)
        controller.openPageByTitle("Editor")
        controller.ensureFirstBlockAndFocus()
        let a = try XCTUnwrap(controller.focusedBlockId)
        controller.updateDraft(blockId: a, text: "First line", isComposing: false, caret: 10)
        controller.handleReturn(at: 10)
        let b = try XCTUnwrap(controller.focusedBlockId)
        controller.handleReturn(at: 0)
        let c = try XCTUnwrap(controller.focusedBlockId)
        controller.updateDraft(blockId: c, text: "Third line", isComposing: false, caret: 10)
        controller.flushDraft()

        controller.focusBlock(a, cursorOffset: 7)
        controller.moveFocusDown(column: 7)
        XCTAssertEqual(controller.focusedBlockId, b)
        XCTAssertEqual(controller.requestedCursorOffset, 0)
        controller.moveFocusDown(column: 0)
        XCTAssertEqual(controller.focusedBlockId, c)
        XCTAssertEqual(controller.requestedCursorOffset, 7)

        controller.moveFocusToPreviousEnd()
        XCTAssertEqual(controller.focusedBlockId, b)
        XCTAssertEqual(controller.requestedCursorOffset, 0)
        controller.moveFocusToNextStart()
        XCTAssertEqual(controller.focusedBlockId, c)
        XCTAssertEqual(controller.requestedCursorOffset, 0)

        controller.focusBlock(b, cursorOffset: 0, preserveSelection: true)
        XCTAssertEqual(controller.focusedBlockId, b)
        XCTAssertNil(controller.requestedCursorOffset)

        controller.selectBlockRange(from: a, to: b)
        XCTAssertNil(controller.focusedBlockId)
        XCTAssertEqual(controller.dragIds(startingAt: b), [a, b])
        XCTAssertEqual(controller.dragIds(startingAt: c), [c])

        controller.dropBlocks([c], targetId: a, placement: .before)
        XCTAssertEqual(controller.rows.map(\.id), [c, a, b])
        controller.undo()
        XCTAssertEqual(controller.rows.map(\.id), [a, b, c])

        controller.focusBlock(a, cursorOffset: 10)
        controller.handleDeleteForwardAtEnd()
        XCTAssertEqual(controller.rows.map(\.id), [a, c])
        controller.handleDeleteForwardAtEnd()
        XCTAssertEqual(controller.rows.map(\.id), [a])
        XCTAssertEqual(controller.draftText, "First lineThird line")
        XCTAssertEqual(controller.requestedCursorOffset, 10)

        controller.updateDraft(blockId: a, text: "First lineThird line!", isComposing: false, caret: 21)
        controller.handleDeleteForwardAtEnd()
        let savedRow = try XCTUnwrap(try graph.blockRow(blockId: a))
        XCTAssertEqual(savedRow.rawContent, "First lineThird line!")
    }
}
