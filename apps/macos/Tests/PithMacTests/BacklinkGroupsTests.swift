import PithCore
import PithMacCore
import XCTest

final class BacklinkGroupsTests: XCTestCase {
    private func link(_ block: String, page: String, title: String) -> FfiBacklink {
        FfiBacklink(blockId: block, pageId: page, pageTitle: title, kind: "page", renderedContent: block, spans: [.text(text: block)])
    }

    func testReferencesGroupUnderTheirPageInFirstSeenOrder() {
        let groups = BacklinkGroups.group([
            link("a1", page: "p-a", title: "2026-11-26"),
            link("b1", page: "p-b", title: "Pith"),
            link("a2", page: "p-a", title: "2026-11-26"),
            link("c1", page: "p-c", title: "Roadmap"),
            link("b2", page: "p-b", title: "Pith"),
        ])
        XCTAssertEqual(groups.map(\.pageTitle), ["2026-11-26", "Pith", "Roadmap"])
        XCTAssertEqual(groups.map { $0.backlinks.map(\.blockId) }, [["a1", "a2"], ["b1", "b2"], ["c1"]])
    }

    func testNoReferencesMakeNoGroups() {
        XCTAssertEqual(BacklinkGroups.group([]), [])
    }

    @MainActor
    func testZoomingIntoABulletShowsOnlyBacklinksToThatBulletNotParentPage() throws {
        let graph = try PithGraph.openInMemory()
        let controller = try OutlinerController(graph: graph)
        let meta = FfiTxMeta(writer: .user, actor: "test", session: nil, summary: "seed", undoGroup: nil)

        controller.openPageByTitle("Parent")
        let parentId = try XCTUnwrap(controller.selectedPageId)
        controller.ensureFirstBlockAndFocus()
        let bulletId = try XCTUnwrap(controller.focusedBlockId)
        controller.updateDraft(blockId: bulletId, text: "Focused bullet", isComposing: false)
        controller.flushDraft()

        controller.openPageByTitle("Other")
        let otherId = try XCTUnwrap(controller.selectedPageId)
        _ = try graph.applyOps(
            ops: [.insertBlock(id: newId(), pageId: otherId, parentId: nil, orderKey: "a0", content: "Links to [[\(parentId)]]")],
            meta: meta
        )
        controller.selectPage(parentId)
        XCTAssertEqual(controller.backlinks.count, 1)
        XCTAssertEqual(controller.backlinks.first?.pageTitle, "Other")

        controller.zoom(into: bulletId)
        XCTAssertTrue(controller.backlinks.isEmpty)

        _ = try graph.applyOps(
            ops: [.insertBlock(id: newId(), pageId: otherId, parentId: nil, orderKey: "a1", content: "Refs ((\(bulletId)))")],
            meta: meta
        )
        controller.applyChanges()
        XCTAssertEqual(controller.backlinks.count, 1)
        XCTAssertEqual(controller.backlinks.first?.kind, "block")

        controller.zoomOutOneLevel()
        XCTAssertEqual(controller.backlinks.count, 1)
        XCTAssertEqual(controller.backlinks.first?.kind, "page")
    }

    @MainActor
    func testPressingReturnOnAZoomedLeafBulletCreatesAndFocusesAChild() throws {
        let graph = try PithGraph.openInMemory()
        let controller = try OutlinerController(graph: graph)

        controller.openPageByTitle("Notes")
        controller.ensureFirstBlockAndFocus()
        let bulletId = try XCTUnwrap(controller.focusedBlockId)
        controller.updateDraft(blockId: bulletId, text: "Focused leaf", isComposing: false)
        controller.flushDraft()

        controller.zoom(into: bulletId)
        XCTAssertEqual(controller.rows.map(\.id), [bulletId])

        controller.focusBlock(bulletId, cursorOffset: 12)
        controller.handleReturn(at: 12)

        XCTAssertEqual(controller.rows.count, 2)
        XCTAssertEqual(controller.rows[0].id, bulletId)
        XCTAssertEqual(controller.rows[1].parentId, bulletId)
        XCTAssertEqual(controller.rows[1].depth, 1)
        XCTAssertEqual(controller.focusedBlockId, controller.rows[1].id)
    }
}
