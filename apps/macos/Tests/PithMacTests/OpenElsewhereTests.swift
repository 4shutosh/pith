import PithCore
import PithMacCore
import XCTest

@MainActor
final class OpenElsewhereTests: XCTestCase {
    private func makeController() throws -> (OutlinerController, pageId: String, blockId: String) {
        let controller = try OutlinerController(graph: try PithGraph.openInMemory())
        controller.debounceNanoseconds = 60_000_000_000
        controller.openPageByTitle("Alpha")
        controller.ensureFirstBlockAndFocus()
        let blockId = try XCTUnwrap(controller.focusedBlockId)
        controller.updateDraft(blockId: blockId, text: "First", isComposing: false, caret: 5)
        controller.flushDraft()
        let pageId = try XCTUnwrap(controller.selectedPageId)
        controller.showAllPages()
        return (controller, pageId, blockId)
    }

    func testAnInterceptedOpenLeavesTheViewWhereItWas() throws {
        let (controller, pageId, blockId) = try makeController()
        var seen: [OpenRequest] = []
        controller.openInterceptor = { seen.append($0); return true }

        controller.selectPage(pageId)
        controller.openBlock(id: blockId)
        controller.zoomFromBullet(blockId)
        controller.openJournal(date: "2026-01-02")

        XCTAssertEqual(seen, [.page(pageId), .block(blockId), .zoom(blockId), .journal("2026-01-02")])
        XCTAssertEqual(controller.listScreen, .allPages)
        XCTAssertNil(controller.zoomedBlockId)
        XCTAssertNil(controller.focusedBlockId)
    }

    func testAnInterceptedOpenByTitleKeepsTheCaretAndCreatesNothingHere() throws {
        let (controller, pageId, blockId) = try makeController()
        controller.selectPage(pageId)
        controller.focusBlock(blockId)
        var seen: [OpenRequest] = []
        controller.openInterceptor = { seen.append($0); return true }

        controller.openPageByTitle("Gamma")

        XCTAssertEqual(seen, [.pageTitled("Gamma")])
        XCTAssertEqual(controller.focusedBlockId, blockId)
        XCTAssertEqual(controller.pageTitle, "Alpha")
    }

    func testADeclinedInterceptOpensInPlace() throws {
        let (controller, pageId, blockId) = try makeController()
        controller.openInterceptor = { _ in false }

        controller.selectPage(pageId)
        XCTAssertNil(controller.listScreen)
        XCTAssertEqual(controller.pageTitle, "Alpha")

        controller.zoomFromBullet(blockId)
        XCTAssertEqual(controller.zoomedBlockId, blockId)
    }
}
