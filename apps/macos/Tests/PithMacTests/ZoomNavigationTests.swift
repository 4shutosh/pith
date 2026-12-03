import AppKit
import PithCore
import PithMacCore
import XCTest

@MainActor
final class ZoomNavigationTests: XCTestCase {
    private struct Tree {
        let controller: OutlinerController
        let parent: String
        let child: String
        let sibling: String
    }

    private func makeTree(parentText: String = "Parent", collapsed: Bool = false) throws -> Tree {
        let graph = try PithGraph.openInMemory()
        let controller = try OutlinerController(graph: graph)
        controller.debounceNanoseconds = 60_000_000_000
        controller.ensureFirstBlockAndFocus()
        try type(controller, parentText)
        controller.handleReturn(at: TextOffsets.length(parentText))
        try type(controller, "Child")
        controller.indentFocusedBlock()
        controller.handleReturn(at: 5)
        controller.outdentFocusedBlock()
        try type(controller, "Sibling")
        let ids = controller.rows.map(\.id)
        if collapsed {
            controller.toggleCollapse(ids[0])
        }
        controller.blurFocus()
        return Tree(controller: controller, parent: ids[0], child: ids[1], sibling: ids[2])
    }

    private func type(_ controller: OutlinerController, _ text: String) throws {
        let id = try XCTUnwrap(controller.focusedBlockId)
        controller.updateDraft(blockId: id, text: text, isComposing: false, caret: TextOffsets.length(text))
        controller.flushDraft()
    }

    private func outline(_ controller: OutlinerController) -> [String] {
        controller.rows.map { String(repeating: "  ", count: Int($0.depth)) + $0.renderedContent }
    }

    func testZoomInWhileEditingKeepsTheCaretInTheSameBlock() throws {
        let tree = try makeTree()
        let controller = tree.controller
        controller.focusBlock(tree.parent, cursorOffset: 6)
        controller.updateCaret(blockId: tree.parent, caret: 3)

        controller.perform(.zoomIn)

        XCTAssertEqual(controller.zoomedBlockId, tree.parent)
        XCTAssertEqual(outline(controller), ["Parent", "  Child"])
        XCTAssertEqual(controller.focusedBlockId, tree.parent)
        XCTAssertEqual(controller.requestedCursorOffset, 3)
    }

    func testZoomOutWhileEditingKeepsEditingTheSameBlock() throws {
        let tree = try makeTree()
        let controller = tree.controller
        controller.zoom(into: tree.parent)
        controller.focusBlock(tree.child, cursorOffset: 5)
        controller.updateCaret(blockId: tree.child, caret: 2)

        controller.perform(.zoomOut)

        XCTAssertNil(controller.zoomedBlockId)
        XCTAssertEqual(outline(controller), ["Parent", "  Child", "Sibling"])
        XCTAssertEqual(controller.focusedBlockId, tree.child)
        XCTAssertEqual(controller.requestedCursorOffset, 2)
    }

    func testZoomOutFallsBackToTheZoomedBlockWhenTheEditedBlockIsHidden() throws {
        let tree = try makeTree(collapsed: true)
        let controller = tree.controller
        controller.zoom(into: tree.parent)
        XCTAssertEqual(outline(controller), ["Parent", "  Child"])
        controller.focusBlock(tree.child, cursorOffset: 5)

        controller.perform(.zoomOut)

        XCTAssertEqual(outline(controller), ["Parent", "Sibling"])
        XCTAssertEqual(controller.focusedBlockId, tree.parent)
        XCTAssertEqual(controller.requestedCursorOffset, 6)
    }

    func testZoomInAndOutFromASelectionKeepsTheBlockSelected() throws {
        let tree = try makeTree()
        let controller = tree.controller
        controller.selectBlock(tree.parent)

        controller.perform(.zoomIn)
        XCTAssertEqual(controller.zoomedBlockId, tree.parent)
        XCTAssertEqual(controller.selectedBlockIds, [tree.parent])
        XCTAssertNil(controller.focusedBlockId)

        controller.selectBlock(tree.child)
        controller.perform(.zoomOut)
        XCTAssertNil(controller.zoomedBlockId)
        XCTAssertEqual(controller.selectedBlockIds, [tree.child])
    }

    func testZoomOutWithNothingFocusedSelectsTheBlockYouCameFrom() throws {
        let tree = try makeTree()
        let controller = tree.controller
        controller.zoom(into: tree.parent)
        controller.zoom(into: tree.child)

        controller.perform(.zoomOut)
        XCTAssertEqual(controller.zoomedBlockId, tree.parent)
        XCTAssertEqual(controller.selectedBlockIds, [tree.child])

        controller.perform(.zoomOut)
        XCTAssertNil(controller.zoomedBlockId)
        XCTAssertEqual(controller.selectedBlockIds, [tree.child])

        controller.clearSelection()
        controller.zoom(into: tree.parent)
        controller.perform(.zoomOut)
        XCTAssertEqual(controller.selectedBlockIds, [tree.parent])
    }

    func testZoomInWorksTheSameOnATask() throws {
        let tree = try makeTree(parentText: "TODO Ship it")
        let controller = tree.controller
        XCTAssertEqual(BlockPresentation.runs(controller.rows[0].display).status, .todo)
        controller.selectBlock(tree.parent)

        controller.perform(.zoomIn)

        XCTAssertEqual(controller.zoomedBlockId, tree.parent)
        XCTAssertEqual(controller.rows.map(\.id), [tree.parent, tree.child])
    }

    func testTheZoomedBlockCannotBeCollapsedFromInsideTheZoom() throws {
        let tree = try makeTree()
        let controller = tree.controller
        XCTAssertTrue(controller.canToggleCollapse(controller.rows[0]))

        controller.zoom(into: tree.parent)
        XCTAssertFalse(controller.canToggleCollapse(controller.rows[0]))
        controller.toggleCollapse(tree.parent)
        controller.focusBlock(tree.parent, cursorOffset: 6)
        controller.toggleFocusedCollapse(caret: 6)
        XCTAssertEqual(outline(controller), ["Parent", "  Child"])

        controller.perform(.zoomOut)
        XCTAssertEqual(outline(controller), ["Parent", "  Child", "Sibling"])
    }

    func testZoomActionsAreOnlyAvailableWhereTheyDoSomething() throws {
        let tree = try makeTree()
        let controller = tree.controller
        XCTAssertFalse(controller.isAvailable(.zoomIn))
        XCTAssertFalse(controller.isAvailable(.zoomOut))

        controller.selectBlock(tree.sibling)
        XCTAssertTrue(controller.isAvailable(.zoomIn))
        XCTAssertFalse(controller.isAvailable(.zoomOut))

        controller.perform(.zoomIn)
        XCTAssertTrue(controller.isAvailable(.zoomOut))
    }

    func testZoomShortcutsDefaultToOptionCommandArrowsWithoutConflicts() {
        let store = ShortcutStore(defaults: UserDefaults(suiteName: "zoom-shortcuts-\(UUID())")!)
        XCTAssertEqual(AppAction.zoomIn.defaultCombo, KeyCombo(.right, [.command, .option]))
        XCTAssertEqual(AppAction.zoomOut.defaultCombo, KeyCombo(.left, [.command, .option]))
        XCTAssertEqual(store.conflicts(for: KeyCombo(.right, [.command, .option]), assigning: .zoomIn), [])
        XCTAssertEqual(store.conflicts(for: KeyCombo(.left, [.command, .option]), assigning: .zoomOut), [])
        XCTAssertNil(store.problem(with: KeyCombo(.right, [.command, .option]), for: .zoomIn))
    }

    func testTaskMarkClickChoosesMenuDoneOrZoomByModifier() {
        XCTAssertEqual(TaskMarkClick.resolve([], canZoom: true), .openMenu)
        XCTAssertEqual(TaskMarkClick.resolve(.option, canZoom: true), .toggleDone)
        XCTAssertEqual(TaskMarkClick.resolve(.command, canZoom: true), .zoomIn)
        XCTAssertEqual(TaskMarkClick.resolve([.command, .option], canZoom: true), .toggleDone)
        XCTAssertEqual(TaskMarkClick.resolve(.command, canZoom: false), .openMenu)
    }
}
