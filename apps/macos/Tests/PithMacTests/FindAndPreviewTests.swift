import AppKit
import PithCore
import PithMacCore
import XCTest

@MainActor
final class FindAndPreviewTests: XCTestCase {
    private func background(_ text: NSAttributedString, _ index: Int) -> NSColor? {
        text.attribute(.backgroundColor, at: index, effectiveRange: nil) as? NSColor
    }

    func testTheViewHighlightsExactlyTheRangesTheCoreFound() throws {
        var fixture = try RowFixture()
        let id = try fixture.add("**Bold** word pith")
        let matches = try fixture.graph.findInPage(pageId: fixture.pageId, rootBlockId: nil, query: "pith")
        XCTAssertEqual(matches, [FfiPageMatch(blockId: id, start: 10, len: 4)])

        let runs = BlockPresentation.runs(try fixture.row(id).display).runs
        let shown = BlockStyle.display(runs, closed: false, findMatches: matches, activeFindOrdinal: 0)
        XCTAssertEqual(shown.string, "Bold word pith")
        XCTAssertNil(background(shown, 9))
        XCTAssertNotNil(background(shown, 10))
        XCTAssertNotNil(background(shown, 13))
        XCTAssertEqual(shown.attribute(.foregroundColor, at: 10, effectiveRange: nil) as? NSColor, Theme.nsTextStrong)
    }

    func testFindReachesAMatchInsideACollapsedBlockAndRevealsIt() throws {
        let graph = try PithGraph.openInMemory()
        let controller = try OutlinerController(graph: graph)
        controller.openPageByTitle("Notes")
        let pageId = try XCTUnwrap(controller.selectedPageId)
        let parent = newId()
        let child = newId()
        let first = try orderKeyBetween(lower: nil, upper: nil)
        _ = try graph.applyOps(
            ops: [
                .insertBlock(id: parent, pageId: pageId, parentId: nil, orderKey: first, content: "parent"),
                .insertBlock(id: child, pageId: pageId, parentId: parent, orderKey: first, content: "hidden needle"),
                .setCollapsed(id: parent, collapsed: true),
            ],
            meta: RowFixture.meta
        )
        controller.applyChanges()
        XCTAssertEqual(controller.rows.map(\.renderedContent), ["parent"])

        controller.perform(.findInPage)
        controller.updateFindQuery("needle")
        XCTAssertEqual(controller.find.matches.map(\.blockId), [child])
        XCTAssertEqual(controller.rows.map(\.renderedContent), ["parent", "hidden needle"])
    }
}
