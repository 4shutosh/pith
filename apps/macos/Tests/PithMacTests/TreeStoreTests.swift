import Foundation
@testable import PithMacApp
import PithMacCore
import XCTest

@MainActor
final class TreeStoreTests: XCTestCase {
    private func freshStore(defaultPath: String = "/tmp/pith-test-default/pith.db") throws -> (TreeStore, UserDefaults) {
        let defaults = try TestDefaults.make(self)
        let store = TreeStore(defaults: defaults, defaultPath: defaultPath)
        return (store, defaults)
    }

    func testInitialStoreHasSingleDefaultTreeAndPersistsChanges() throws {
        let (store, defaults) = try freshStore(defaultPath: "/tmp/pith-home/.pith/pith.db")

        XCTAssertEqual(store.trees.count, 1)
        XCTAssertEqual(store.activeTree.name, "My notes")
        XCTAssertEqual(store.activeTree.path, "/tmp/pith-home/.pith/pith.db")
        XCTAssertFalse(store.canRemove(store.activeTree.id))

        let work = store.add(name: "Work", path: "/tmp/pith-home/.pith/trees/work.db")
        XCTAssertEqual(store.trees.count, 2)
        XCTAssertEqual(store.activeTreeId, work.id)
        XCTAssertEqual(store.activeTree.name, "Work")
        XCTAssertEqual(store.activeTree.path, "/tmp/pith-home/.pith/trees/work.db")

        let reloaded = TreeStore(defaults: defaults, defaultPath: "/tmp/pith-home/.pith/pith.db")
        XCTAssertEqual(reloaded.trees.map(\.name), ["My notes", "Work"])
        XCTAssertEqual(reloaded.activeTreeId, work.id)
    }

    func testAddingDuplicatePathActivatesExistingWithoutDuplicating() throws {
        let (store, _) = try freshStore(defaultPath: "/tmp/pith-dup/pith.db")
        let first = store.activeTree
        let added = store.add(name: "Work", path: "/tmp/pith-dup/work.db")
        XCTAssertEqual(store.activeTreeId, added.id)

        let duplicate = store.add(name: "Ignored Name", path: "/tmp/pith-dup/../pith-dup/pith.db")
        XCTAssertEqual(duplicate.id, first.id)
        XCTAssertEqual(duplicate.name, "My notes")
        XCTAssertEqual(store.trees.count, 2)
        XCTAssertEqual(store.activeTreeId, first.id)
    }

    func testRenameSelectAndRemoveBehaveSafely() throws {
        let (store, _) = try freshStore(defaultPath: "/tmp/pith-ops/pith.db")
        let firstId = store.activeTree.id
        let second = store.add(name: nil, path: "/tmp/pith-ops/personal.db")
        XCTAssertEqual(second.name, "personal")

        store.rename(second.id, to: "  Personal Notes  ")
        XCTAssertEqual(store.activeTree.name, "Personal Notes")

        store.rename(second.id, to: "   ")
        XCTAssertEqual(store.activeTree.name, "Personal Notes")

        XCTAssertEqual(store.select(firstId)?.id, firstId)
        XCTAssertEqual(store.activeTreeId, firstId)

        let removed = store.remove(firstId)
        XCTAssertEqual(removed?.id, firstId)
        XCTAssertEqual(store.trees.count, 1)
        XCTAssertEqual(store.activeTreeId, second.id)

        XCTAssertNil(store.remove(second.id))
        XCTAssertEqual(store.trees.count, 1)
    }

    func testDisplayPathAndSlugAndSuggestedPath() {
        XCTAssertEqual(
            TreeStore.displayPath("/Users/alice/.pith/pith.db", homeDirectory: "/Users/alice"),
            "~/.pith/pith.db"
        )
        XCTAssertEqual(
            TreeStore.displayPath("/Users/alice-other/.pith/pith.db", homeDirectory: "/Users/alice"),
            "/Users/alice-other/.pith/pith.db"
        )
        XCTAssertEqual(
            TreeStore.displayPath("/Volumes/Notes/work.db", homeDirectory: "/Users/alice"),
            "/Volumes/Notes/work.db"
        )

        XCTAssertEqual(TreeStore.slug(forName: "Work Notes 2026!"), "work-notes-2026")
        XCTAssertEqual(TreeStore.slug(forName: "   ---   "), "tree")
        XCTAssertEqual(TreeStore.defaultName(forPath: "/tmp/my-journal.db"), "my-journal")

        let existing: Set<String> = ["/tmp/trees/work.db", "/tmp/trees/work-2.db"]
        XCTAssertEqual(
            TreeStore.suggestedPath(forName: "Work", in: "/tmp/trees", existingPaths: existing, fileExists: { _ in false }),
            "/tmp/trees/work-3.db"
        )
    }

    func testBootstrapSwitchesBetweenDatabasesAndRecoversFromOpenFailure() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("pith-trees-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let firstPath = dir.appendingPathComponent("default.db").path
        let secondPath = dir.appendingPathComponent("work.db").path
        let corruptPath = dir.appendingPathComponent("corrupt.db").path
        try Data("not a sqlite database".utf8).write(to: URL(fileURLWithPath: corruptPath))

        let defaults = try TestDefaults.make(self)
        let store = TreeStore(defaults: defaults, defaultPath: firstPath)
        let firstId = store.activeTree.id

        let bootstrap = AppBootstrap(treeStore: store, envOverridePath: nil, isSnapshot: true)
        let firstController = try XCTUnwrap(bootstrap.controller)
        let firstControllerId = bootstrap.controllerId
        firstController.openPageByTitle("Alpha Page")
        firstController.flushDraft()
        XCTAssertTrue(firstController.library.byId.values.contains(where: { $0.title == "Alpha Page" }))

        XCTAssertTrue(bootstrap.createTree(name: "Work", path: secondPath))
        let secondController = try XCTUnwrap(bootstrap.controller)
        XCTAssertNotEqual(bootstrap.controllerId, firstControllerId)
        XCTAssertEqual(bootstrap.activeTreeName, "Work")
        XCTAssertFalse(secondController.library.byId.values.contains(where: { $0.title == "Alpha Page" }))
        secondController.openPageByTitle("Work Page")
        secondController.flushDraft()

        XCTAssertTrue(bootstrap.switchTree(firstId))
        let backToFirst = try XCTUnwrap(bootstrap.controller)
        XCTAssertEqual(bootstrap.activeTreeName, "My notes")
        XCTAssertTrue(backToFirst.library.byId.values.contains(where: { $0.title == "Alpha Page" }))
        XCTAssertFalse(backToFirst.library.byId.values.contains(where: { $0.title == "Work Page" }))

        let beforeFailId = bootstrap.controllerId
        XCTAssertFalse(bootstrap.openExistingTree(path: corruptPath))
        XCTAssertNotNil(bootstrap.switchError)
        XCTAssertEqual(bootstrap.controllerId, beforeFailId)
        XCTAssertEqual(store.trees.count, 2)

        XCTAssertTrue(bootstrap.removeTree(firstId))
        XCTAssertEqual(store.trees.count, 1)
        XCTAssertEqual(bootstrap.activeTreeName, "Work")
        XCTAssertTrue(FileManager.default.fileExists(atPath: firstPath))
    }
}
