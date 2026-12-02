import Foundation
import PithCore
import PithMacCore
import XCTest

@MainActor
final class CommandTests: XCTestCase {
    private let setup = FfiTxMeta(writer: .user, actor: "setup", session: nil, summary: "seed", undoGroup: nil)

    private func page(_ graph: PithGraph, _ title: String) throws -> String {
        let id = newId()
        _ = try graph.applyOps(ops: [.createPage(id: id, title: title, journalDay: nil, documentMode: false)], meta: setup)
        return id
    }

    private func titles(_ controller: OutlinerController) -> [String] {
        controller.paletteItems.map(\.title)
    }

    func testTheJournalsStreamOffersDayCommandsButNoPageEdits() throws {
        let controller = try OutlinerController(graph: try PithGraph.openInMemory())
        XCTAssertEqual(
            titles(controller),
            ["Go to Today and Write", "Go to Journals", "Go to All Pages", "Go to Tasks", "Search Keyboard Shortcuts", "Keyboard Shortcuts Settings", "Previous Journal Day", "Next Journal Day", "New Page", "Focus Editor", "Track a Tag…", "Import Logseq Graph…", "Import Markdown…", "Export as Markdown…", "Toggle Sidebar", "Toggle Light / Dark", "Settings", "New Tree…", "Open Tree…"]
        )
    }

    func testARegularPageOffersFavoriteRenameAndDelete() throws {
        let graph = try PithGraph.openInMemory()
        let id = try page(graph, "Roadmap")
        let controller = try OutlinerController(graph: graph)
        controller.selectPage(id)

        XCTAssertEqual(
            titles(controller),
            ["Go to Today and Write", "Go to Journals", "Go to All Pages", "Go to Tasks", "Search Keyboard Shortcuts", "Keyboard Shortcuts Settings", "Navigate Back", "New Page", "Focus Editor", "Find in Page", "Expand All Blocks", "Collapse All Blocks", "Add to Favorites", "Rename Page", "Delete Page…", "Track as Tag", "Set as Default Tag", "Track a Tag…", "Import Logseq Graph…", "Import Markdown…", "Export as Markdown…", "Convert to Document", "Toggle Sidebar", "Toggle Light / Dark", "Settings", "New Tree…", "Open Tree…"]
        )
        XCTAssertEqual(controller.paletteItems.first(where: { $0.action == .toggleFavorite })?.shortcut, "⌘D")

        controller.perform(.toggleFavorite)
        XCTAssertEqual(controller.favoritePages.map(\.title), ["Roadmap"])
        XCTAssertEqual(controller.paletteItems.first(where: { $0.action == .toggleFavorite })?.title, "Remove from Favorites")

        XCTAssertFalse(controller.isEditingTitle)
        controller.perform(.renamePage)
        XCTAssertTrue(controller.isEditingTitle)
        controller.openTodayJournal()
        XCTAssertFalse(controller.isEditingTitle)
    }

    func testDeletingAPageWaitsForConfirmation() throws {
        let graph = try PithGraph.openInMemory()
        let id = try page(graph, "Scratch")
        let controller = try OutlinerController(graph: graph)
        controller.selectPage(id)

        controller.perform(.deletePage)
        XCTAssertEqual(controller.pendingPageDelete?.title, "Scratch")
        XCTAssertTrue(controller.library.contains { $0.id == id })

        controller.confirmPendingDelete()
        XCTAssertNil(controller.pendingPageDelete)
        XCTAssertFalse(controller.library.contains { $0.id == id })
    }

    func testJournalPagesCanBeFavoritedButNotRenamedOrDeleted() throws {
        let graph = try PithGraph.openInMemory()
        _ = try graph.startJournal(date: "2020-01-02", meta: setup)
        let controller = try OutlinerController(graph: graph)
        controller.openJournal(date: "2020-01-02")

        XCTAssertTrue(controller.isAvailable(.toggleFavorite))
        XCTAssertFalse(controller.isAvailable(.renamePage))
        XCTAssertFalse(controller.isAvailable(.deletePage))
        let journalId = try XCTUnwrap(controller.selectedPageId)
        controller.requestDelete(journalId)
        XCTAssertNil(controller.pendingPageDelete)
    }

    func testThePaletteFiltersByTitleAndKeywords() throws {
        let graph = try PithGraph.openInMemory()
        let id = try page(graph, "Roadmap")
        let controller = try OutlinerController(graph: graph)
        controller.selectPage(id)

        XCTAssertEqual(controller.paletteItems(matching: "fav").map(\.title), ["Add to Favorites"])
        XCTAssertEqual(controller.paletteItems(matching: "dark").map(\.title), ["Toggle Light / Dark"])
        XCTAssertEqual(controller.paletteItems(matching: "go pages").map(\.title), ["Go to All Pages"])
        XCTAssertEqual(controller.paletteItems(matching: "zzz").map(\.title), [])
    }
}
