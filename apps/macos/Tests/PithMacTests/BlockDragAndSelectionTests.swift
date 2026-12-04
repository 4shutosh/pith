import Combine
import CoreGraphics
import PithCore
import PithMacCore
import XCTest

final class BlockDragAndSelectionTests: XCTestCase {
    private func sampleRows() -> [DropRowGeometry] {
        [
            DropRowGeometry(id: "a", pageId: "p", parentId: nil, depth: 0, hasChildren: true, collapsed: false, minY: 0, maxY: 28),
            DropRowGeometry(id: "a1", pageId: "p", parentId: "a", depth: 1, hasChildren: false, collapsed: false, minY: 28, maxY: 56),
            DropRowGeometry(id: "a2", pageId: "p", parentId: "a", depth: 1, hasChildren: false, collapsed: false, minY: 56, maxY: 84),
            DropRowGeometry(id: "b", pageId: "p", parentId: nil, depth: 0, hasChildren: false, collapsed: false, minY: 84, maxY: 112),
        ]
    }

    func testDropResolverPlacesBeforeOnTopHalf() {
        let rows = sampleRows()
        let target = BlockDropResolver.resolve(
            pointerY: 6,
            pointerX: 64,
            rows: rows,
            draggedIds: ["b"],
            contentLeadingX: 64,
            indentStep: 24,
            compactIndent: false
        )
        XCTAssertEqual(target, DropTarget(
            targetId: "a",
            placement: .before,
            indicatorRowId: "a",
            indicatorEdge: .top,
            indicatorDepth: 0,
            indicatorY: 0
        ))
    }

    func testDropResolverPlacesInsideBelowExpandedParent() {
        let rows = sampleRows()
        let target = BlockDropResolver.resolve(
            pointerY: 22,
            pointerX: 64,
            rows: rows,
            draggedIds: ["b"],
            contentLeadingX: 64,
            indentStep: 24,
            compactIndent: false
        )
        XCTAssertEqual(target, DropTarget(
            targetId: "a",
            placement: .inside,
            indicatorRowId: "a",
            indicatorEdge: .bottom,
            indicatorDepth: 1,
            indicatorY: 28
        ))
    }

    func testDropResolverIndentsWhenDraggedRightOnLeafBottomHalf() {
        let rows = sampleRows()
        let target = BlockDropResolver.resolve(
            pointerY: 104,
            pointerX: 92,
            rows: rows,
            draggedIds: ["a1"],
            contentLeadingX: 64,
            indentStep: 24,
            compactIndent: false
        )
        XCTAssertEqual(target, DropTarget(
            targetId: "b",
            placement: .inside,
            indicatorRowId: "b",
            indicatorEdge: .bottom,
            indicatorDepth: 1,
            indicatorY: 112
        ))
    }

    func testDropResolverOutdentsWhenDraggedLeftBelowLastChild() {
        let rows = sampleRows()
        let target = BlockDropResolver.resolve(
            pointerY: 78,
            pointerX: 64,
            rows: rows,
            draggedIds: ["a1"],
            contentLeadingX: 64,
            indentStep: 24,
            compactIndent: false
        )
        XCTAssertEqual(target, DropTarget(
            targetId: "a",
            placement: .after,
            indicatorRowId: "a2",
            indicatorEdge: .bottom,
            indicatorDepth: 0,
            indicatorY: 84
        ))
    }

    func testDropResolverRejectsSelfDescendantAndNoOpSlots() {
        let rows = sampleRows()
        XCTAssertNil(BlockDropResolver.resolve(
            pointerY: 40,
            pointerX: 88,
            rows: rows,
            draggedIds: ["a"],
            contentLeadingX: 64,
            indentStep: 24,
            compactIndent: false
        ))
        XCTAssertNil(BlockDropResolver.resolve(
            pointerY: 60,
            pointerX: 88,
            rows: rows,
            draggedIds: ["a1"],
            contentLeadingX: 64,
            indentStep: 24,
            compactIndent: false
        ))
        XCTAssertNil(BlockDropResolver.resolve(
            pointerY: 50,
            pointerX: 88,
            rows: rows,
            draggedIds: ["a2"],
            contentLeadingX: 64,
            indentStep: 24,
            compactIndent: false
        ))
    }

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

        var controllerChanged = 0
        let cancellable = controller.objectWillChange.sink { _ in controllerChanged += 1 }
        controller.blockDrag.begin(ids: [c], previewTitle: "Third line", at: CGPoint(x: 10, y: 20))
        controller.blockDrag.update(target: nil, at: CGPoint(x: 10, y: 40))
        controller.blockDrag.reset()
        XCTAssertEqual(controllerChanged, 0)
        cancellable.cancel()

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

    func testDropResolverKeepsDropsInsideZoomedRoot() {
        let rows = [
            DropRowGeometry(id: "z", pageId: "p", parentId: nil, depth: 0, hasChildren: true, collapsed: false, minY: 0, maxY: 28),
            DropRowGeometry(id: "a", pageId: "p", parentId: "z", depth: 1, hasChildren: true, collapsed: false, minY: 28, maxY: 56),
            DropRowGeometry(id: "a1", pageId: "p", parentId: "a", depth: 2, hasChildren: false, collapsed: false, minY: 56, maxY: 84),
        ]
        XCTAssertNil(BlockDropResolver.resolve(
            pointerY: 6,
            pointerX: 64,
            rows: rows,
            draggedIds: ["a1"],
            contentLeadingX: 64,
            indentStep: 24,
            compactIndent: false,
            zoomedRootId: "z"
        ))
        let outdent = BlockDropResolver.resolve(
            pointerY: 78,
            pointerX: 40,
            rows: rows,
            draggedIds: ["a1"],
            contentLeadingX: 64,
            indentStep: 24,
            compactIndent: false,
            zoomedRootId: "z"
        )
        XCTAssertEqual(outdent, DropTarget(
            targetId: "a",
            placement: .after,
            indicatorRowId: "a1",
            indicatorEdge: .bottom,
            indicatorDepth: 1,
            indicatorY: 84
        ))
    }

    func testDropResolverUsesFullTreeWhenAncestorsAreScrolledOffScreen() {
        let fullTree = [
            DropTreeRow(id: "other", pageId: "p", parentId: nil, depth: 0, collapsed: false),
            DropTreeRow(id: "g", pageId: "p", parentId: nil, depth: 0, collapsed: false),
            DropTreeRow(id: "p1", pageId: "p", parentId: "g", depth: 1, collapsed: false),
            DropTreeRow(id: "c1", pageId: "p", parentId: "p1", depth: 2, collapsed: false),
        ]
        let visibleOnly = [
            DropRowGeometry(id: "c1", pageId: "p", parentId: "p1", depth: 2, hasChildren: false, collapsed: false, minY: 0, maxY: 28),
        ]
        XCTAssertNil(BlockDropResolver.resolve(
            pointerY: 20,
            pointerX: 112,
            rows: visibleOnly,
            draggedIds: ["g"],
            contentLeadingX: 64,
            indentStep: 24,
            compactIndent: false,
            allRows: fullTree
        ))
        let outdent = BlockDropResolver.resolve(
            pointerY: 22,
            pointerX: 64,
            rows: visibleOnly,
            draggedIds: ["other"],
            contentLeadingX: 64,
            indentStep: 24,
            compactIndent: false,
            allRows: fullTree
        )
        XCTAssertEqual(outdent?.targetId, "g")
        XCTAssertEqual(outdent?.placement, .after)
        XCTAssertEqual(outdent?.indicatorDepth, 0)
    }
}
