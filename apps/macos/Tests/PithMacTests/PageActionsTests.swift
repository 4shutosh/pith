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
                .toggleTableOfContents,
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
        XCTAssertTrue(updated[5].isChecked)
        XCTAssertFalse(updated[6].isEnabled)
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

    @MainActor
    func testTableOfContentsExtractsHeadingsFromOutlineAndDocumentPages() throws {
        let graph = try PithGraph.openInMemory()
        let controller = try OutlinerController(graph: graph)
        let meta = FfiTxMeta(writer: .user, actor: "test", session: nil, summary: "seed", undoGroup: nil)
        let pageId = newId()
        let h1 = newId()
        let body = newId()
        let h2 = newId()
        _ = try graph.applyOps(
            ops: [
                .createPage(id: pageId, title: "Guide", journalDay: nil, documentMode: false),
                .insertBlock(id: h1, pageId: pageId, parentId: nil, orderKey: "a0", content: "# Overview"),
                .insertBlock(id: body, pageId: pageId, parentId: h1, orderKey: "a0", content: "Plain note"),
                .insertBlock(id: h2, pageId: pageId, parentId: nil, orderKey: "a1", content: "## Details"),
            ],
            meta: meta
        )
        controller.applyChanges()
        controller.selectPage(pageId)

        let outlineHeadings = PageTableOfContents.fromOutline(rows: controller.rows)
        XCTAssertEqual(outlineHeadings.map(\.title), ["Overview", "Details"])
        XCTAssertEqual(outlineHeadings.map(\.level), [1, 2])
        XCTAssertEqual(outlineHeadings.map(\.blockId), [h1, h2])

        controller.perform(.convertToDocument)
        let docView = try XCTUnwrap(controller.document.view)
        let docHeadings = PageTableOfContents.fromDocument(view: docView)
        XCTAssertEqual(docHeadings.map(\.title), ["Overview", "Details"])
        XCTAssertEqual(docHeadings.map(\.level), [1, 2])
        XCTAssertNotNil(docHeadings[0].documentOffset)
        XCTAssertNotNil(docHeadings[1].documentOffset)
        XCTAssertGreaterThan(docHeadings[1].documentOffset ?? 0, docHeadings[0].documentOffset ?? 0)
    }

    @MainActor
    func testOutdentingFirstNestedBlockAfterHeadingInDocumentModeMovesItToRoot() throws {
        let graph = try PithGraph.openInMemory()
        let controller = try OutlinerController(graph: graph)
        let meta = FfiTxMeta(writer: .user, actor: "test", session: nil, summary: "seed", undoGroup: nil)
        let pageId = newId()
        let headingId = newId()
        let childId = newId()
        _ = try graph.applyOps(
            ops: [
                .createPage(id: pageId, title: "Doc", journalDay: nil, documentMode: true),
                .insertBlock(id: headingId, pageId: pageId, parentId: nil, orderKey: "a0", content: "# Heading"),
                .insertBlock(id: childId, pageId: pageId, parentId: headingId, orderKey: "a0", content: "First node block"),
            ],
            meta: meta
        )
        controller.applyChanges()
        controller.selectPage(pageId)

        let before = try XCTUnwrap(controller.document.view)
        XCTAssertEqual(before.paragraphs.map(\.depth), [0, 1])

        XCTAssertTrue(controller.indentDocumentBlock(childId, outdent: true))
        let after = try XCTUnwrap(controller.document.view)
        XCTAssertEqual(after.paragraphs.map(\.depth), [0, 0])
        XCTAssertEqual(after.paragraphs.map(\.blockId), [headingId, childId])
    }

    @MainActor
    func testExternallyDeletedBlockOrPageDoesNotSurfaceEntityNotFoundError() throws {
        let graph = try PithGraph.openInMemory()
        let controller = try OutlinerController(graph: graph)
        let meta = FfiTxMeta(writer: .user, actor: "test", session: nil, summary: "seed", undoGroup: nil)
        let pageId = newId()
        let blockId = newId()
        _ = try graph.applyOps(
            ops: [
                .createPage(id: pageId, title: "Scratch", journalDay: nil, documentMode: false),
                .insertBlock(id: blockId, pageId: pageId, parentId: nil, orderKey: "a0", content: "Hello"),
            ],
            meta: meta
        )
        controller.applyChanges()
        controller.selectPage(pageId)
        controller.focusBlock(blockId)
        controller.updateDraft(blockId: blockId, text: "Hello edited", isComposing: false, caret: 12)

        _ = try graph.applyOps(ops: [.deleteBlock(id: blockId, expectedVersion: nil)], meta: meta)
        controller.flushDraft()
        XCTAssertNil(controller.errorMessage)

        _ = try graph.applyOps(ops: [.deletePage(id: pageId, expectedVersion: nil)], meta: meta)
        controller.applyChanges()
        XCTAssertNil(controller.errorMessage)
        XCTAssertNotEqual(controller.selectedPageId, pageId)
    }
}
