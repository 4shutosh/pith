import Foundation
import PithCore
@testable import PithMacApp
@testable import PithMacCore
import XCTest

@MainActor
final class WorkspaceSessionTests: XCTestCase {
    private let seed = FfiTxMeta(writer: .user, actor: "setup", session: nil, summary: "seed", undoGroup: nil)

    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("pith-session-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: dir)
        }
        return dir
    }

    private func makeSeededGraph(at path: String) throws -> (alphaId: String, betaId: String, workId: String, blockId: String) {
        let graph = try PithGraph.open(path: path)
        let alphaId = newId()
        let betaId = newId()
        let workId = newId()
        let blockId = newId()
        _ = try graph.applyOps(ops: [
            .createPage(id: alphaId, title: "Alpha", journalDay: nil, documentMode: false),
            .insertBlock(id: blockId, pageId: alphaId, parentId: nil, orderKey: try orderKeyBetween(lower: nil, upper: nil), content: "Alpha note"),
            .createPage(id: betaId, title: "Beta", journalDay: nil, documentMode: false),
            .createPage(id: workId, title: "Work", journalDay: nil, documentMode: false),
        ], meta: seed)
        _ = try graph.setTagTracked(pageId: workId, tracked: true, meta: seed)
        return (alphaId, betaId, workId, blockId)
    }

    func testTabsSplitsAndActiveTabReopenAcrossRestart() throws {
        let dir = try makeTempDir()
        let dbPath = dir.appendingPathComponent("graph.db").path
        let mdPath = dir.appendingPathComponent("notes.md").path
        try "# Hello\n\nBody\n".write(toFile: mdPath, atomically: true, encoding: .utf8)
        let ids = try makeSeededGraph(at: dbPath)

        let defaults = try TestDefaults.make(self)
        let sessionStore = WorkspaceSessionStore(defaults: defaults)
        let sidebar1 = SidebarStore(defaults: defaults, storageKey: "sidebar.1")

        let primary1 = try OutlinerController(graph: try PithGraph.open(path: dbPath))
        primary1.selectPage(ids.alphaId)
        let workspace1 = Workspace(primary: primary1, sidebarStore: sidebar1, sessionStore: sessionStore, treePath: dbPath)
        workspace1.paneArea = CGSize(width: 1200, height: 800)

        workspace1.open(.page(ids.betaId), .split(.right))
        let divider = try XCTUnwrap(workspace1.layout.activeTab.layout.dividers(in: CGRect(x: 0, y: 0, width: 1000, height: 600)).first)
        workspace1.moveDivider(divider, to: 350)
        workspace1.perform(.focusPaneLeft)

        workspace1.openFile(mdPath)
        workspace1.open(.screen(.tasks(.tag(ids.workId))), .newTab)
        workspace1.selectTab(at: 1)
        workspace1.saveSession()

        let sidebar2 = SidebarStore(defaults: defaults, storageKey: "sidebar.2")
        let primary2 = try OutlinerController(graph: try PithGraph.open(path: dbPath))
        let workspace2 = Workspace(primary: primary2, sidebarStore: sidebar2, sessionStore: sessionStore, treePath: dbPath)

        XCTAssertEqual(workspace2.layout.tabs.count, 3)
        XCTAssertEqual(workspace2.layout.activeIndex, 1)
        XCTAssertEqual(workspace2.focusedController.listScreen, .file((mdPath as NSString).standardizingPath))
        XCTAssertFalse(workspace2.focusedController.canGoBack)
        XCTAssertTrue(sidebar2.recentFiles.isEmpty)

        let tab0 = workspace2.layout.tabs[0]
        XCTAssertEqual(tab0.layout.paneIds.count, 2)
        XCTAssertEqual(tab0.layout.columns, 2)
        XCTAssertEqual(tab0.focusedPane, tab0.layout.paneIds[0])
        XCTAssertEqual(workspace2.controller(for: tab0.layout.paneIds[0]).selectedPageId, ids.alphaId)
        XCTAssertEqual(workspace2.controller(for: tab0.layout.paneIds[1]).selectedPageId, ids.betaId)
        let restoredDivider = try XCTUnwrap(tab0.layout.dividers(in: CGRect(x: 0, y: 0, width: 1000, height: 600)).first)
        XCTAssertEqual(restoredDivider.position, 350, accuracy: 0.5)

        let tab2 = workspace2.layout.tabs[2]
        XCTAssertEqual(workspace2.controller(for: tab2.focusedPane).listScreen, .tasks(.tag(ids.workId)))
    }

    func testNavigatingInsideAnExistingTabPersistsWithoutLayoutChanges() throws {
        let dir = try makeTempDir()
        let dbPath = dir.appendingPathComponent("graph.db").path
        let ids = try makeSeededGraph(at: dbPath)
        let defaults = try TestDefaults.make(self)
        let sessionStore = WorkspaceSessionStore(defaults: defaults)

        let primary1 = try OutlinerController(graph: try PithGraph.open(path: dbPath))
        let workspace1 = Workspace(primary: primary1, sessionStore: sessionStore, treePath: dbPath)
        workspace1.focusedController.selectPage(ids.alphaId)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))

        let primary2 = try OutlinerController(graph: try PithGraph.open(path: dbPath))
        let workspace2 = Workspace(primary: primary2, sessionStore: sessionStore, treePath: dbPath)

        XCTAssertEqual(workspace2.layout.tabs.count, 1)
        XCTAssertFalse(workspace2.focusedController.isJournalStream)
        XCTAssertEqual(workspace2.focusedController.selectedPageId, ids.alphaId)
    }

    func testZoomedBlockReopensAndFallsBackToPageWhenBlockIsDeleted() throws {
        let dir = try makeTempDir()
        let dbPath = dir.appendingPathComponent("graph.db").path
        let ids = try makeSeededGraph(at: dbPath)
        let defaults = try TestDefaults.make(self)
        let sessionStore = WorkspaceSessionStore(defaults: defaults)

        let primary1 = try OutlinerController(graph: try PithGraph.open(path: dbPath))
        let workspace1 = Workspace(primary: primary1, sessionStore: sessionStore, treePath: dbPath)
        workspace1.focusedController.selectPage(ids.alphaId)
        workspace1.focusedController.zoom(into: ids.blockId)
        workspace1.saveSession()

        let primary2 = try OutlinerController(graph: try PithGraph.open(path: dbPath))
        let workspace2 = Workspace(primary: primary2, sessionStore: sessionStore, treePath: dbPath)
        XCTAssertEqual(workspace2.focusedController.selectedPageId, ids.alphaId)
        XCTAssertEqual(workspace2.focusedController.zoomedBlockId, ids.blockId)

        let graph = try PithGraph.open(path: dbPath)
        _ = try graph.applyOps(ops: [.deleteBlock(id: ids.blockId, expectedVersion: nil)], meta: seed)

        let primary3 = try OutlinerController(graph: try PithGraph.open(path: dbPath))
        let workspace3 = Workspace(primary: primary3, sessionStore: sessionStore, treePath: dbPath)
        XCTAssertEqual(workspace3.focusedController.selectedPageId, ids.alphaId)
        XCTAssertNil(workspace3.focusedController.zoomedBlockId)
    }

    func testDeletedPagesUntrackedTagsAndMissingFilesArePrunedOnReopen() throws {
        let dir = try makeTempDir()
        let dbPath = dir.appendingPathComponent("graph.db").path
        let mdPath = dir.appendingPathComponent("gone.md").path
        try "# Gone\n".write(toFile: mdPath, atomically: true, encoding: .utf8)
        let ids = try makeSeededGraph(at: dbPath)
        let defaults = try TestDefaults.make(self)
        let sessionStore = WorkspaceSessionStore(defaults: defaults)

        let primary1 = try OutlinerController(graph: try PithGraph.open(path: dbPath))
        primary1.selectPage(ids.alphaId)
        let workspace1 = Workspace(primary: primary1, sessionStore: sessionStore, treePath: dbPath)
        workspace1.paneArea = CGSize(width: 1200, height: 800)

        workspace1.open(.page(ids.betaId), .newTab)
        workspace1.open(.file(path: mdPath, anchor: nil), .split(.right))
        workspace1.open(.screen(.tasks(.tag(ids.workId))), .newTab)
        workspace1.open(.screen(.allPages), .newTab)
        workspace1.saveSession()

        let graph = try PithGraph.open(path: dbPath)
        _ = try graph.applyOps(ops: [
            .deletePage(id: ids.betaId, expectedVersion: nil),
        ], meta: seed)
        _ = try graph.setTagTracked(pageId: ids.workId, tracked: false, meta: seed)
        try FileManager.default.removeItem(atPath: mdPath)

        let primary2 = try OutlinerController(graph: try PithGraph.open(path: dbPath))
        let workspace2 = Workspace(primary: primary2, sessionStore: sessionStore, treePath: dbPath)

        XCTAssertEqual(workspace2.layout.tabs.count, 2)
        XCTAssertEqual(workspace2.layout.activeIndex, 1)
        XCTAssertEqual(workspace2.controller(for: workspace2.layout.tabs[0].focusedPane).selectedPageId, ids.alphaId)
        XCTAssertEqual(workspace2.focusedController.listScreen, .allPages)
    }

    func testEphemeralPickerAndUntitledPanesAreNotSaved() throws {
        let dir = try makeTempDir()
        let dbPath = dir.appendingPathComponent("graph.db").path
        let ids = try makeSeededGraph(at: dbPath)
        let defaults = try TestDefaults.make(self)
        let sessionStore = WorkspaceSessionStore(defaults: defaults)

        let primary1 = try OutlinerController(graph: try PithGraph.open(path: dbPath))
        primary1.selectPage(ids.alphaId)
        let workspace1 = Workspace(primary: primary1, sessionStore: sessionStore, treePath: dbPath)
        workspace1.paneArea = CGSize(width: 1200, height: 800)

        workspace1.splitChoosing(toward: .right)
        workspace1.open(.page(ids.betaId), .newTab)
        workspace1.focusedController.createNewBlankPage()
        workspace1.saveSession()

        let primary2 = try OutlinerController(graph: try PithGraph.open(path: dbPath))
        let workspace2 = Workspace(primary: primary2, sessionStore: sessionStore, treePath: dbPath)

        XCTAssertEqual(workspace2.layout.tabs.count, 1)
        XCTAssertEqual(workspace2.layout.activeTab.layout.paneIds.count, 1)
        XCTAssertEqual(workspace2.focusedController.selectedPageId, ids.alphaId)
    }

    func testAllInvalidTargetsFallBackToDefaultJournalView() throws {
        let dir = try makeTempDir()
        let dbPath = dir.appendingPathComponent("graph.db").path
        let ids = try makeSeededGraph(at: dbPath)
        let defaults = try TestDefaults.make(self)
        let sessionStore = WorkspaceSessionStore(defaults: defaults)

        let primary1 = try OutlinerController(graph: try PithGraph.open(path: dbPath))
        primary1.selectPage(ids.betaId)
        let workspace1 = Workspace(primary: primary1, sessionStore: sessionStore, treePath: dbPath)
        workspace1.saveSession()

        let graph = try PithGraph.open(path: dbPath)
        _ = try graph.applyOps(ops: [.deletePage(id: ids.betaId, expectedVersion: nil)], meta: seed)

        let primary2 = try OutlinerController(graph: try PithGraph.open(path: dbPath))
        let workspace2 = Workspace(primary: primary2, sessionStore: sessionStore, treePath: dbPath)

        XCTAssertEqual(workspace2.layout.tabs.count, 1)
        XCTAssertTrue(workspace2.focusedController.isJournalStream)
    }

    func testAppBootstrapPreservesSeparateTabsPerTreeAndRestoresOnRestart() throws {
        let dir = try makeTempDir()
        let tree1Path = dir.appendingPathComponent("one.db").path
        let tree2Path = dir.appendingPathComponent("two.db").path
        let tree1Ids = try makeSeededGraph(at: tree1Path)
        let tree2Ids = try makeSeededGraph(at: tree2Path)

        let defaults = try TestDefaults.make(self)
        let treeStore = TreeStore(defaults: defaults, storageKey: "trees.test", defaultPath: tree1Path)
        let sessionStore = WorkspaceSessionStore(defaults: defaults, storageKey: "sessions.test")

        let boot1 = AppBootstrap(treeStore: treeStore, envOverridePath: nil, isSnapshot: true, sessionStore: sessionStore)
        let ws1 = try XCTUnwrap(boot1.workspace)
        ws1.focusedController.selectPage(tree1Ids.alphaId)
        ws1.open(.page(tree1Ids.betaId), .newTab)

        XCTAssertTrue(boot1.createTree(name: "Two", path: tree2Path))
        let ws2 = try XCTUnwrap(boot1.workspace)
        ws2.focusedController.selectPage(tree2Ids.betaId)

        let tree1Id = treeStore.trees[0].id
        let tree2Id = treeStore.trees[1].id
        XCTAssertTrue(boot1.switchTree(tree1Id))
        let ws1Again = try XCTUnwrap(boot1.workspace)
        XCTAssertEqual(ws1Again.layout.tabs.count, 2)
        XCTAssertEqual(ws1Again.layout.activeIndex, 1)
        XCTAssertEqual(ws1Again.controller(for: ws1Again.layout.tabs[0].focusedPane).selectedPageId, tree1Ids.alphaId)
        XCTAssertEqual(ws1Again.focusedController.selectedPageId, tree1Ids.betaId)

        let boot2 = AppBootstrap(treeStore: treeStore, envOverridePath: nil, isSnapshot: true, sessionStore: sessionStore)
        let reopened = try XCTUnwrap(boot2.workspace)
        XCTAssertEqual(reopened.layout.tabs.count, 2)
        XCTAssertEqual(reopened.layout.activeIndex, 1)
        XCTAssertEqual(reopened.controller(for: reopened.layout.tabs[0].focusedPane).selectedPageId, tree1Ids.alphaId)
        XCTAssertEqual(reopened.focusedController.selectedPageId, tree1Ids.betaId)

        XCTAssertTrue(boot2.removeTree(tree2Id))
        XCTAssertNil(sessionStore.load(forTreePath: tree2Path))
    }
}
