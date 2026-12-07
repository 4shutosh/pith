import Foundation
import PithCore
import PithMacCore
import XCTest

final class PageActionsTests: XCTestCase {
    private func newId() -> String {
        UUID().uuidString.lowercased()
    }

    @MainActor
    private func makeSettings() -> (AppSettings, UserDefaults, String) {
        let suite = "app.pith.tests.pageActions.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return (AppSettings(defaults: defaults), defaults, suite)
    }

    @MainActor
    func testRegularPageMenuReflectsStateCountsAndToggles() async throws {
        let graph = try PithGraph.openInMemory()
        let controller = try OutlinerController(graph: graph)
        let (settings, defaults, suite) = makeSettings()
        defer { defaults.removePersistentDomain(forName: suite) }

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

        let sections = PageActionMenuBuilder.sections(controller: controller, settings: settings)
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
        settings.toggleLinkedReferences(for: pageId)
        settings.toggleUnlinkedReferences(for: pageId)

        let updated = PageActionMenuBuilder.sections(controller: controller, settings: settings).flatMap(\.items)
        XCTAssertEqual(updated[0].title, "Remove from Favorites")
        XCTAssertEqual(updated[0].icon, .star(filled: true))
        XCTAssertEqual(updated[1].action, .convertToOutline)
        XCTAssertEqual(updated[1].title, "Convert to Outline")
        XCTAssertEqual(updated[2].title, "Untrack Tag")
        XCTAssertTrue(updated[2].isChecked)
        XCTAssertFalse(updated[3].isChecked)
        XCTAssertFalse(updated[4].isChecked)
        XCTAssertFalse(updated[5].isEnabled)

        controller.selectPage(otherId)
        let otherItems = PageActionMenuBuilder.sections(controller: controller, settings: settings).flatMap(\.items)
        XCTAssertTrue(otherItems[3].isChecked)
        XCTAssertTrue(otherItems[4].isChecked)
    }

    @MainActor
    func testJournalPageDisablesNonJournalActionsAndNavigationSkipsDisabledItems() throws {
        let graph = try PithGraph.openInMemory()
        let controller = try OutlinerController(graph: graph)
        let (settings, defaults, suite) = makeSettings()
        defer { defaults.removePersistentDomain(forName: suite) }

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

        let sections = PageActionMenuBuilder.sections(controller: controller, settings: settings)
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
    func testNonPageScreensHidePageActionsAndSettingsPersistVisibility() throws {
        let graph = try PithGraph.openInMemory()
        let controller = try OutlinerController(graph: graph)
        let (settings, defaults, suite) = makeSettings()
        defer { defaults.removePersistentDomain(forName: suite) }

        controller.showAllPages()
        XCTAssertFalse(controller.hasPageActions)
        controller.showTasks(.open)
        XCTAssertFalse(controller.hasPageActions)
        controller.showSettings()
        XCTAssertFalse(controller.hasPageActions)

        let pageA = newId()
        let pageB = newId()
        XCTAssertTrue(settings.showsLinkedReferences(for: pageA))
        XCTAssertTrue(settings.showsUnlinkedReferences(for: pageA))
        settings.toggleLinkedReferences(for: pageA)
        settings.toggleUnlinkedReferences(for: pageA)

        XCTAssertFalse(settings.showsLinkedReferences(for: pageA))
        XCTAssertFalse(settings.showsUnlinkedReferences(for: pageA))
        XCTAssertTrue(settings.showsLinkedReferences(for: pageB))
        XCTAssertTrue(settings.showsUnlinkedReferences(for: pageB))

        let reloaded = AppSettings(defaults: defaults)
        XCTAssertFalse(reloaded.showsLinkedReferences(for: pageA))
        XCTAssertFalse(reloaded.showsUnlinkedReferences(for: pageA))
        XCTAssertTrue(reloaded.showsLinkedReferences(for: pageB))
        XCTAssertTrue(reloaded.showsUnlinkedReferences(for: pageB))

        reloaded.resetToDefaults()
        XCTAssertTrue(reloaded.showsLinkedReferences(for: pageA))
        XCTAssertTrue(reloaded.showsUnlinkedReferences(for: pageA))
    }
}
