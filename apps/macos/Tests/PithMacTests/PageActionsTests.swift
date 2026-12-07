import Foundation
import PithCore
import PithMacCore
import XCTest

final class PageActionsTests: XCTestCase {
    private func newId() -> String {
        UUID().uuidString.lowercased()
    }

    @MainActor
    func testRegularPageMenuReflectsStateCountsAndPerPageReferenceToggles() async throws {
        let graph = try PithGraph.openInMemory()
        let controller = try OutlinerController(graph: graph)

        let meta = FfiTxMeta(writer: .user, actor: "test", session: nil, summary: "seed", undoGroup: nil)
        controller.openPageByTitle("Roadmap")
        let pageId = try XCTUnwrap(controller.selectedPageId)

        let otherId = newId()
        _ = try graph.applyOps(
            ops: [
                .createPage(id: otherId, title: "Notes", journalDay: nil, documentMode: false),
                .insertBlock(id: newId(), pageId: otherId, parentId: nil, orderKey: "a0", content: "See [[\(pageId)]]"),
                .insertBlock(id: newId(), pageId: otherId, parentId: nil, orderKey: "a1", content: "Plain Roadmap mention"),
            ],
            meta: meta
        )
        controller.applyChanges()
        await controller.refreshUnlinkedReferences().value

        XCTAssertTrue(controller.hasPageActions)

        let sections = PageActionMenuBuilder.sections(controller: controller)
        XCTAssertEqual(sections.count, 4)

        let items = sections.flatMap(\.items)
        XCTAssertEqual(
            items.map(\.action),
            [
                .toggleFavorite,
                .convertToDocument,
                .toggleTrackedTag,
                .toggleLinkedReferences,
                .toggleUnlinkedReferences,
                .collapseAll,
                .findInPage,
                .renamePage,
                .copyPageLink,
                .exportMarkdown,
                .deletePage,
            ]
        )
        XCTAssertTrue(items.allSatisfy(\.isEnabled))

        let linked = try XCTUnwrap(items.first { $0.action == .toggleLinkedReferences })
        XCTAssertTrue(linked.isChecked)
        XCTAssertEqual(linked.badgeCount, 1)
        XCTAssertTrue(linked.keepsMenuOpen)

        let unlinked = try XCTUnwrap(items.first { $0.action == .toggleUnlinkedReferences })
        XCTAssertTrue(unlinked.isChecked)
        XCTAssertEqual(unlinked.badgeCount, 1)
        XCTAssertTrue(unlinked.keepsMenuOpen)

        let deleteItem = try XCTUnwrap(items.first { $0.action == .deletePage })
        XCTAssertTrue(deleteItem.isDestructive)
        XCTAssertEqual(items.filter(\.isDestructive).map(\.action), [.deletePage])

        controller.perform(.toggleFavorite)
        controller.perform(.convertToDocument)
        controller.perform(.toggleTrackedTag)
        controller.perform(.toggleLinkedReferences)
        controller.perform(.toggleUnlinkedReferences)

        let updated = PageActionMenuBuilder.sections(controller: controller).flatMap(\.items)
        XCTAssertEqual(updated[0].title, "Remove from Favorites")
        XCTAssertEqual(updated[0].icon, .star(filled: true))
        XCTAssertEqual(updated[1].action, .convertToOutline)
        XCTAssertEqual(updated[1].title, "Convert to Outline")
        XCTAssertEqual(updated[2].title, "Untrack Tag")
        XCTAssertTrue(updated[2].isChecked)
        XCTAssertFalse(updated[3].isChecked)
        XCTAssertFalse(updated[4].isChecked)
        XCTAssertFalse(updated[5].isEnabled)
        XCTAssertEqual(controller.currentPage?.showLinkedRefs, false)
        XCTAssertEqual(controller.currentPage?.showUnlinkedRefs, false)

        controller.selectPage(otherId)
        let otherItems = PageActionMenuBuilder.sections(controller: controller).flatMap(\.items)
        XCTAssertTrue(otherItems[3].isChecked)
        XCTAssertTrue(otherItems[4].isChecked)
        XCTAssertEqual(controller.currentPage?.showLinkedRefs, true)
        XCTAssertEqual(controller.currentPage?.showUnlinkedRefs, true)
    }

    @MainActor
    func testJournalPageDisablesNonJournalActionsAndNavigationSkipsDisabledItems() throws {
        let graph = try PithGraph.openInMemory()
        let controller = try OutlinerController(graph: graph)

        let meta = FfiTxMeta(writer: .user, actor: "test", session: nil, summary: "seed", undoGroup: nil)
        let journalId = newId()
        _ = try graph.applyOps(
            ops: [
                .createPage(id: journalId, title: "2026-12-07", journalDay: 20261207, documentMode: false),
                .insertBlock(id: newId(), pageId: journalId, parentId: nil, orderKey: "a0", content: "Daily note"),
            ],
            meta: meta
        )
        controller.applyChanges()
        controller.selectPage(journalId)

        XCTAssertTrue(controller.hasPageActions)

        let sections = PageActionMenuBuilder.sections(controller: controller)
        let byAction = Dictionary(uniqueKeysWithValues: sections.flatMap(\.items).map { ($0.action, $0) })

        XCTAssertEqual(byAction[.toggleFavorite]?.isEnabled, true)
        XCTAssertEqual(byAction[.convertToDocument]?.isEnabled, false)
        XCTAssertEqual(byAction[.toggleTrackedTag]?.isEnabled, false)
        XCTAssertEqual(byAction[.toggleLinkedReferences]?.isEnabled, true)
        XCTAssertEqual(byAction[.toggleUnlinkedReferences]?.isEnabled, false)
        XCTAssertEqual(byAction[.renamePage]?.isEnabled, false)
        XCTAssertEqual(byAction[.copyPageLink]?.isEnabled, true)
        XCTAssertEqual(byAction[.deletePage]?.isEnabled, false)

        let first = PageActionMenuBuilder.nextHighlight(current: nil, delta: 1, sections: sections)
        XCTAssertEqual(first, .toggleFavorite)
        let second = PageActionMenuBuilder.nextHighlight(current: first, delta: 1, sections: sections)
        XCTAssertEqual(second, .toggleLinkedReferences)
        let wrappedBack = PageActionMenuBuilder.nextHighlight(current: first, delta: -1, sections: sections)
        XCTAssertEqual(wrappedBack, .exportMarkdown)
    }

    @MainActor
    func testNonPageScreensHidePageActions() throws {
        let graph = try PithGraph.openInMemory()
        let controller = try OutlinerController(graph: graph)

        controller.showAllPages()
        XCTAssertFalse(controller.hasPageActions)
        controller.showTasks(.open)
        XCTAssertFalse(controller.hasPageActions)
        controller.showSettings()
        XCTAssertFalse(controller.hasPageActions)
    }
}
