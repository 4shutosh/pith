import AppKit
import Foundation
import PithCore
@testable import PithMacApp
import PithMacCore
import SwiftUI
import XCTest

@MainActor
final class MarkdownFileTests: XCTestCase {
    private var folder: URL!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("pith-file-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        folder = folder.resolvingSymlinksInPath()
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func write(_ name: String, _ text: String) throws -> String {
        let url = folder.appendingPathComponent(name)
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url.path
    }

    func testLinksResolveToAnchorsNeighbouringMarkdownFilesOrTheOutsideWorld() {
        let from = "/notes/project/README.md"
        XCTAssertEqual(MarkdownLink.resolve("#Set-Up", from: from), .anchor("set-up"))
        XCTAssertEqual(MarkdownLink.resolve("#%C3%BCber", from: from), .anchor("über"))
        XCTAssertEqual(MarkdownLink.resolve("docs/My%20Guide.md#usage", from: from), .markdown(path: "/notes/project/docs/My Guide.md", anchor: "usage"))
        XCTAssertEqual(MarkdownLink.resolve("../CHANGELOG.MARKDOWN", from: from), .markdown(path: "/notes/CHANGELOG.MARKDOWN", anchor: nil))
        XCTAssertEqual(MarkdownLink.resolve("/abs/a.md", from: from), .markdown(path: "/abs/a.md", anchor: nil))
        XCTAssertEqual(MarkdownLink.resolve("file:///abs/b.md#top", from: from), .markdown(path: "/abs/b.md", anchor: "top"))
        XCTAssertEqual(MarkdownLink.resolve("img/logo.png", from: from), .external(URL(fileURLWithPath: "/notes/project/img/logo.png")))
        XCTAssertEqual(MarkdownLink.resolve("https://pith.app/x.md", from: from), .external(URL(string: "https://pith.app/x.md")!))
        XCTAssertEqual(MarkdownLink.resolve("mailto:a@b.c", from: from), .external(URL(string: "mailto:a@b.c")!))
        XCTAssertNil(MarkdownLink.resolve("  ", from: from))
        XCTAssertNil(MarkdownLink.resolve("#", from: from))
    }

    func testOpeningAFileShowsItsTextAndReloadsOnlyWhenTheFileChanges() async throws {
        let path = try write("note.md", "---\nstatus: draft\n---\n# One\n\nFirst")
        let controller = try OutlinerController(graph: try PithGraph.openInMemory())
        controller.openFile(path: path)
        await controller.file.settled()

        XCTAssertEqual(controller.listScreen, .file(path))
        XCTAssertEqual(controller.file.name, "note.md")
        XCTAssertEqual(controller.file.displayPath, (path as NSString).abbreviatingWithTildeInPath)
        XCTAssertEqual(controller.file.file?.text, "# One\n\nFirst")
        XCTAssertEqual(controller.file.file?.properties.map(\.key), ["status"])
        XCTAssertEqual(controller.sidebarDestination, .file(path))
        XCTAssertTrue(controller.hasPageActions)
        let menuActions = PageActionMenuBuilder.sections(controller: controller).flatMap(\.items).map(\.action)
        XCTAssertEqual(menuActions, [.findInPage, .revealFileInFinder, .copyFilePath, .openMarkdownFile])
        XCTAssertTrue(controller.isAvailable(.toggleFileOutline))
        XCTAssertFalse(controller.file.isOutlineOpen)
        controller.perform(.toggleFileOutline)
        XCTAssertTrue(controller.file.isOutlineOpen)
        controller.perform(.toggleFileOutline)
        XCTAssertFalse(controller.file.isOutlineOpen)
        let loaded = controller.file.revision

        await controller.file.refreshIfChanged()?.value
        XCTAssertEqual(controller.file.revision, loaded)
        controller.pollExternalChanges()
        await controller.file.settled()
        XCTAssertEqual(controller.file.revision, loaded)

        _ = try write("note.md", "# One\n\nSecond, longer")
        controller.pollExternalChanges()
        await controller.file.settled()
        XCTAssertEqual(controller.file.file?.text, "# One\n\nSecond, longer")
        XCTAssertEqual(controller.file.revision, loaded + 1)
    }

    func testAMissingFileReportsAFailureAndRecoversWhenItAppears() async throws {
        let path = folder.appendingPathComponent("later.md").path
        let controller = try OutlinerController(graph: try PithGraph.openInMemory())
        controller.openFile(path: path)
        await controller.file.settled()
        XCTAssertNil(controller.file.file)
        XCTAssertNotNil(controller.file.failure)

        _ = try write("later.md", "Here now")
        controller.pollExternalChanges()
        await controller.file.settled()
        XCTAssertEqual(controller.file.file?.text, "Here now")
        XCTAssertNil(controller.file.failure)
    }

    func testFileLinksNavigateWithHistoryAndAnchorsAskForTheHeadingOffset() async throws {
        let readme = try write("README.md", "# Top\n\n[guide](GUIDE.md#setup) [site](https://pith.app)\n\n## Usage")
        let guide = try write("GUIDE.md", "Intro\n\n## Setup\n\nSteps")
        let controller = try OutlinerController(graph: try PithGraph.openInMemory())
        controller.openFile(path: readme)
        await controller.file.settled()

        XCTAssertEqual(controller.followFileLink("https://pith.app"), URL(string: "https://pith.app"))
        XCTAssertEqual(controller.listScreen, .file(readme))

        XCTAssertNil(controller.followFileLink("#usage"))
        XCTAssertEqual(controller.file.anchorRequest?.offset, 57)

        controller.file.zoomedDiagram = "graph TD\n  A --> B"
        XCTAssertNil(controller.followFileLink("GUIDE.md#setup"))
        XCTAssertNil(controller.file.zoomedDiagram)
        await controller.file.settled()
        XCTAssertEqual(controller.listScreen, .file(guide))
        XCTAssertEqual(controller.file.file?.text, "Intro\n\n## Setup\n\nSteps")
        XCTAssertEqual(controller.file.anchorRequest?.offset, 7)

        var routed: [OpenRequest] = []
        controller.openInterceptor = { request in
            routed.append(request)
            return true
        }
        XCTAssertNil(controller.followFileLink("README.md#usage"))
        XCTAssertEqual(routed, [.file(path: readme, anchor: "usage")])
        XCTAssertEqual(controller.listScreen, .file(guide))
        controller.openInterceptor = nil

        XCTAssertTrue(controller.canGoBack)
        controller.goBack()
        await controller.file.settled()
        XCTAssertEqual(controller.listScreen, .file(readme))
        XCTAssertEqual(controller.file.file?.headings.map(\.slug), ["top", "usage"])
    }

    func testFindInAFileMatchesTheWholeTextAndFollowsReloads() async throws {
        let path = try write("find.md", "Alpha beta\n\nalpha")
        let controller = try OutlinerController(graph: try PithGraph.openInMemory())
        controller.openFile(path: path)
        await controller.file.settled()

        XCTAssertTrue(controller.isAvailable(.findInPage))
        XCTAssertTrue(controller.isAvailable(.revealFileInFinder))
        controller.perform(.findInPage)
        controller.updateFindQuery("ALPHA")
        await controller.findSettled()
        XCTAssertEqual(controller.find.matches.map { [$0.start, $0.len] }, [[0, 5], [12, 5]])

        _ = try write("find.md", "No match here, only alpha at the end")
        controller.pollExternalChanges()
        await controller.file.settled()
        await controller.findSettled()
        XCTAssertEqual(controller.find.matches.map { [$0.start, $0.len] }, [[20, 5]])

        controller.file.zoomedDiagram = "graph TD\n  A --> B"
        controller.openTodayJournal()
        XCTAssertFalse(controller.isAvailable(.revealFileInFinder))
        XCTAssertFalse(controller.find.isOpen)
        XCTAssertNil(controller.file.path)
        XCTAssertNil(controller.file.file)
        XCTAssertNil(controller.file.zoomedDiagram)

        controller.goBack()
        await controller.file.settled()
        XCTAssertEqual(controller.file.file?.text, "No match here, only alpha at the end")
    }

    func testOpeningAFileFromOutsideUsesANewTabAndReusesItTheSecondTime() async throws {
        let first = try write("a.md", "A")
        let second = try write("b.md", "B")
        let suite = "pith.tests.recent.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let sidebar = SidebarStore(defaults: defaults, storageKey: "sidebar")
        let workspace = Workspace(primary: try OutlinerController(graph: try PithGraph.openInMemory()), sidebarStore: sidebar)
        workspace.paneArea = CGSize(width: 1200, height: 800)

        workspace.openFile(first)
        XCTAssertEqual(workspace.layout.tabs.count, 2)
        XCTAssertEqual(workspace.layout.activeIndex, 1)
        XCTAssertEqual(workspace.focusedController.listScreen, .file(first))
        XCTAssertEqual(Workspace.title(for: workspace.focusedController), "a.md")
        XCTAssertFalse(workspace.focusedController.canGoBack)
        XCTAssertEqual(sidebar.recentFiles.map(\.path), [first])

        workspace.openFile(second)
        XCTAssertEqual(workspace.layout.tabs.count, 3)
        XCTAssertEqual(sidebar.recentFiles.map(\.path), [second, first])
        workspace.openFile(first)
        XCTAssertEqual(workspace.layout.tabs.count, 3)
        XCTAssertEqual(workspace.layout.activeIndex, 1)

        workspace.perform(.splitRight)
        XCTAssertEqual(workspace.focusedController.listScreen, .file(first))
        await workspace.focusedController.file.settled()
        XCTAssertEqual(workspace.focusedController.file.file?.text, "A")

        let split = workspace.layout.focusedPane
        workspace.focusedController.openFile(path: second)
        workspace.focus(workspace.layout.activeTab.layout.paneIds[0])
        XCTAssertNotEqual(workspace.layout.focusedPane, split)
        workspace.selectTab(at: 0)
        _ = try write("a.md", "A changed")
        workspace.openFile(first)
        XCTAssertEqual(workspace.layout.tabs.count, 3)
        XCTAssertEqual(workspace.layout.activeIndex, 1)
        XCTAssertNotEqual(workspace.layout.focusedPane, split)
        await workspace.focusedController.file.settled()
        XCTAssertEqual(workspace.focusedController.file.file?.text, "A changed")

        workspace.selectTab(at: 0)
        workspace.closeTab(at: 2)
        workspace.openFile(second)
        XCTAssertEqual(workspace.layout.tabs.count, 2)
        XCTAssertEqual(workspace.layout.focusedPane, split)
    }

    func testRecentFilesMergeWithPagesPersistAndCanBeRemoved() throws {
        let suite = "pith.tests.recent.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = SidebarStore(defaults: defaults, storageKey: "sidebar")

        store.recordOpenedFile("/tmp/docs/older.md", at: 100)
        store.recordOpenedFile("/tmp/docs/newer.md", at: 300)
        store.recordOpenedFile("/tmp/docs/older.md", at: 400)
        XCTAssertEqual(store.recentFiles.map(\.path), ["/tmp/docs/older.md", "/tmp/docs/newer.md"])

        let page = FfiPage(
            id: "p1",
            title: "Notes",
            journalDay: nil,
            documentMode: false,
            favorite: false,
            tracked: false,
            defaultTag: false,
            showLinkedRefs: true,
            showUnlinkedRefs: true,
            version: 1,
            updatedAt: 200
        )
        let merged = store.recentItems(in: PageLibrary([page]))
        XCTAssertEqual(
            merged.map(\.id),
            ["file:/tmp/docs/older.md", "file:/tmp/docs/newer.md", "page:p1"]
        )

        let reloaded = SidebarStore(defaults: defaults, storageKey: "sidebar")
        XCTAssertEqual(reloaded.recentFiles.map(\.path), ["/tmp/docs/older.md", "/tmp/docs/newer.md"])

        reloaded.removeRecentFile("/tmp/docs/older.md")
        XCTAssertEqual(reloaded.recentFiles.map(\.path), ["/tmp/docs/newer.md"])
    }

    func testRichMarkdownRenderingHandlesCheckboxesDividersCodeHighlightingTablesAndLocalImages() async throws {
        let png = try XCTUnwrap(NSImage(size: NSSize(width: 40, height: 20), flipped: false) { rect in
            Theme.nsAccent.setFill()
            rect.fill()
            return true
        }.tiffRepresentation)
        let imageURL = folder.appendingPathComponent("pic.png")
        try png.write(to: imageURL)

        let markdown = """
        - [ ] Open item
        - [x] Done item

        ---

        ```swift
        // comment
        let count = 42
        let name = "pith"
        ```

        ![Diagram](pic.png)

        ![Missing](missing.png)
        """
        let path = try write("rich.md", markdown)
        let controller = try OutlinerController(graph: try PithGraph.openInMemory())
        controller.openFile(path: path)
        await controller.file.settled()
        let file = try XCTUnwrap(controller.file.file)

        let view = DocumentTextView()
        view.appearance = NSAppearance(named: .aqua)
        view.textContainer?.containerSize = NSSize(width: 600, height: CGFloat.greatestFiniteMagnitude)
        let coordinator = MarkdownFileText.Coordinator()
        coordinator.wire(view, controller: controller)
        coordinator.load(file, into: view)
        coordinator.paint(view)

        let storage = try XCTUnwrap(view.textStorage)
        let ns = storage.string as NSString

        let openBox = ns.range(of: "- [ ] Open").location
        let doneBox = ns.range(of: "- [x] Done").location
        XCTAssertEqual(storage.attribute(.pithCheckbox, at: openBox, effectiveRange: nil) as? Bool, false)
        XCTAssertEqual(storage.attribute(.pithCheckbox, at: doneBox, effectiveRange: nil) as? Bool, true)
        XCTAssertNotNil(storage.attribute(.pithHidden, at: openBox + 2, effectiveRange: nil))
        XCTAssertNotNil(storage.attribute(.strikethroughStyle, at: doneBox + 6, effectiveRange: nil))

        let dividerLoc = ns.range(of: "---").location
        XCTAssertEqual(storage.attribute(.pithBlockDecoration, at: dividerLoc, effectiveRange: nil) as? String, BlockDecoration.divider.rawValue)
        XCTAssertNotNil(storage.attribute(.pithHidden, at: dividerLoc, effectiveRange: nil))

        let fenceLoc = ns.range(of: "```swift").location
        XCTAssertEqual(storage.attribute(.pithCodeLanguage, at: fenceLoc, effectiveRange: nil) as? String, "swift")
        XCTAssertNotNil(storage.attribute(.pithHidden, at: fenceLoc, effectiveRange: nil))
        let commentLoc = ns.range(of: "// comment").location
        XCTAssertEqual(storage.attribute(.foregroundColor, at: commentLoc, effectiveRange: nil) as? NSColor, Theme.nsSyntaxComment)
        let letLoc = ns.range(of: "let count").location
        XCTAssertEqual(storage.attribute(.foregroundColor, at: letLoc, effectiveRange: nil) as? NSColor, Theme.nsSyntaxKeyword)
        let numLoc = ns.range(of: "42").location
        XCTAssertEqual(storage.attribute(.foregroundColor, at: numLoc, effectiveRange: nil) as? NSColor, Theme.nsSyntaxNumber)
        let strLoc = ns.range(of: "\"pith\"").location
        XCTAssertEqual(storage.attribute(.foregroundColor, at: strLoc, effectiveRange: nil) as? NSColor, Theme.nsSyntaxString)

        let picLoc = ns.range(of: "![Diagram](pic.png)").location
        guard case .image = (storage.attribute(.pithReplacement, at: picLoc, effectiveRange: nil) as? BlockReplacement)?.content else {
            return XCTFail("local image not replaced")
        }
        let missingLoc = ns.range(of: "![Missing](missing.png)").location
        guard case let .imageAlt(alt) = (storage.attribute(.pithReplacement, at: missingLoc, effectiveRange: nil) as? BlockReplacement)?.content else {
            return XCTFail("missing image did not fall back to alt")
        }
        XCTAssertEqual(alt, "Missing")

        let wideTable = FfiDocumentTable(
            start: 0,
            len: 10,
            alignments: [.left, .left],
            rows: [
                ["Column", "Description"],
                ["Key", "A very long table cell description that definitely needs to wrap onto multiple lines in a narrow column"],
            ]
        )
        let widths = TableLayout.columnWidths(natural: TableLayout.naturalWidths(wideTable), available: 240, minimum: DocumentLayout.tableMinimumColumn)
        let heights = TableLayout.rowHeights(wideTable, widths: widths)
        XCTAssertEqual(heights.count, 2)
        XCTAssertGreaterThan(heights[1], DocumentLayout.tableRowHeight)
    }

    func testEmbeddedFencedCodeBlockInsideAParagraphGetsGitHubSyntaxHighlighting() async throws {
        let path = try write(
            "embedded.md",
            "**Lead:**\n```ts\nwhile (state.status === \"RUNNING\") {\n  db.load(MAX_STEPS)\n}\n```"
        )
        let controller = try OutlinerController(graph: try PithGraph.openInMemory())
        controller.openFile(path: path)
        await controller.file.settled()
        let file = try XCTUnwrap(controller.file.file)

        let view = DocumentTextView()
        view.appearance = NSAppearance(named: .darkAqua)
        view.textContainer?.containerSize = NSSize(width: 600, height: CGFloat.greatestFiniteMagnitude)
        let coordinator = MarkdownFileText.Coordinator()
        coordinator.wire(view, controller: controller)
        coordinator.load(file, into: view)
        coordinator.paint(view)

        let storage = try XCTUnwrap(view.textStorage)
        let ns = storage.string as NSString
        let tsLoc = ns.range(of: "ts\n").location
        XCTAssertNotNil(storage.attribute(.pithHidden, at: tsLoc, effectiveRange: nil))
        let whileLoc = ns.range(of: "while").location
        XCTAssertEqual(storage.attribute(.pithCodeLanguage, at: whileLoc, effectiveRange: nil) as? String, "ts")
        XCTAssertEqual(storage.attribute(.pithBlockDecoration, at: whileLoc, effectiveRange: nil) as? String, BlockDecoration.code.rawValue)
        XCTAssertEqual(storage.attribute(.foregroundColor, at: whileLoc, effectiveRange: nil) as? NSColor, Theme.nsSyntaxKeyword)
        XCTAssertEqual(storage.attribute(.foregroundColor, at: ns.range(of: "\"RUNNING\"").location, effectiveRange: nil) as? NSColor, Theme.nsSyntaxString)
        XCTAssertEqual(storage.attribute(.foregroundColor, at: ns.range(of: "load").location, effectiveRange: nil) as? NSColor, Theme.nsSyntaxFunction)
        XCTAssertEqual(storage.attribute(.foregroundColor, at: ns.range(of: "MAX_STEPS").location, effectiveRange: nil) as? NSColor, Theme.nsSyntaxNumber)
        XCTAssertEqual(storage.attribute(.foregroundColor, at: ns.range(of: "status").location, effectiveRange: nil) as? NSColor, Theme.nsSyntaxProperty)
    }

    func testFileOutlineMinimapVisibilityTickWidthsAndActiveScrollSection() {
        XCTAssertTrue(MarkdownOutline.showsMinimap(paneWidth: 900, headingCount: 3))
        XCTAssertFalse(MarkdownOutline.showsMinimap(paneWidth: 720, headingCount: 3))
        XCTAssertFalse(MarkdownOutline.showsMinimap(paneWidth: 1000, headingCount: 0))

        XCTAssertEqual(MarkdownOutline.tickWidth(indent: 0, isActive: true), 14)
        XCTAssertEqual(MarkdownOutline.tickWidth(indent: 0, isActive: false), 10)
        XCTAssertEqual(MarkdownOutline.tickWidth(indent: 1, isActive: false), 6)

        XCTAssertEqual(MarkdownOutline.activeIndex(offsets: [100, 420, 900], scrollTop: 0), 0)
        XCTAssertEqual(MarkdownOutline.activeIndex(offsets: [100, 420, 900], scrollTop: 350), 1)
        XCTAssertEqual(MarkdownOutline.activeIndex(offsets: [100, 420, 900], scrollTop: 850), 2)

        XCTAssertEqual(MarkdownOutline.indentLevel(for: 2, minimumLevel: 2), 0)
        XCTAssertEqual(MarkdownOutline.indentLevel(for: 4, minimumLevel: 2), 2)
        XCTAssertEqual(MarkdownOutline.indentLevel(for: 6, minimumLevel: 1), 3)
    }

    private let tenPointRows = OutlineRowMetrics(topRow: 10, subRow: 10, topGap: 0, subGap: 0)

    func testOutlineRowHeightsAddRowsAndGapsAfterTheFirst() {
        XCTAssertEqual(MarkdownOutline.tickRows.height(of: [0, 1, 1]), 31)
        XCTAssertEqual(MarkdownOutline.railRows.height(of: [0, 1, 0]), 23 + 22 + 33)
        XCTAssertEqual(MarkdownOutline.tickRows.height(of: []), 0)
    }

    func testOutlineThatFitsShowsEveryHeadingAtFullSize() {
        let fit = MarkdownOutline.fit(indents: [0, 1, 1, 0, 1], active: 0, height: 50, rows: tenPointRows, minimumScale: 1)
        XCTAssertEqual(fit, OutlineFit(indices: [0, 1, 2, 3, 4], scale: 1))
    }

    func testOutlineTicksCompressBeforeDroppingHeadings() {
        let fit = MarkdownOutline.fit(indents: [0, 1, 1, 0, 1], active: 0, height: 25, rows: tenPointRows, minimumScale: 0.4)
        XCTAssertEqual(fit, OutlineFit(indices: [0, 1, 2, 3, 4], scale: 0.5))
    }

    func testOutlineDropsDeepLevelsButOpensTheActiveSection() {
        let indents = [0, 1, 2, 2, 0, 1, 2]
        let fit = MarkdownOutline.fit(indents: indents, active: 0, height: 40, rows: tenPointRows, minimumScale: 1)
        XCTAssertEqual(fit, OutlineFit(indices: [0, 1, 4], scale: 1))
    }

    func testOutlineKeepsTheActiveHeadingAndItsAncestorsWhenDeep() {
        let indents = [0, 1, 2, 2, 0, 1, 2]
        let fit = MarkdownOutline.fit(indents: indents, active: 6, height: 40, rows: tenPointRows, minimumScale: 1)
        XCTAssertEqual(fit, OutlineFit(indices: [0, 4, 5, 6], scale: 1))
    }

    func testOutlineKeepsEveryAncestorOfAnActiveHeadingBelowTheShownDepth() {
        let indents = [0, 1, 1, 2, 3, 0, 1]
        let fit = MarkdownOutline.fit(indents: indents, active: 4, height: 60, rows: tenPointRows, minimumScale: 1)
        XCTAssertEqual(fit, OutlineFit(indices: [0, 1, 2, 3, 4, 5], scale: 1))
    }

    func testOutlineWithTooManyTopLevelHeadingsShowsAWindowAroundTheActiveOne() {
        let indents = Array(repeating: 0, count: 10)
        let fit = MarkdownOutline.fit(indents: indents, active: 7, height: 30, rows: tenPointRows, minimumScale: 1)
        XCTAssertEqual(fit, OutlineFit(indices: [6, 7, 8], scale: 1))
    }

    func testOutlineWithoutHeadingsIsEmpty() {
        XCTAssertEqual(
            MarkdownOutline.fit(indents: [], active: 0, height: 100, rows: tenPointRows, minimumScale: 1),
            OutlineFit(indices: [], scale: 1)
        )
    }

    func testTheFileViewHidesMarkersAndReplacesTablesAndDiagrams() async throws {
        let path = try write("render.md", "# Title\n\n**bold**\n\n| a |\n|---|\n| 1 |\n\n```mermaid\nsequenceDiagram\n  A->>B: hi\n```")
        let controller = try OutlinerController(graph: try PithGraph.openInMemory())
        controller.openFile(path: path)
        await controller.file.settled()
        let file = try XCTUnwrap(controller.file.file)
        let outcome = await MermaidRenderer.shared.render("sequenceDiagram\n  A->>B: hi", appearance: NSAppearance(named: .aqua)!)
        guard case .image = outcome else {
            return XCTFail("sequence diagram did not render: \(outcome)")
        }

        let view = DocumentTextView()
        view.appearance = NSAppearance(named: .aqua)
        view.textContainer?.containerSize = NSSize(width: 600, height: CGFloat.greatestFiniteMagnitude)
        let coordinator = MarkdownFileText.Coordinator()
        coordinator.wire(view, controller: controller)
        coordinator.load(file, into: view)
        coordinator.paint(view)

        let storage = try XCTUnwrap(view.textStorage)
        XCTAssertEqual(storage.string, file.text)
        func hidden(_ location: Int) -> Bool {
            storage.attribute(.pithHidden, at: location, effectiveRange: nil) != nil
        }
        func replacement(_ needle: String) -> BlockReplacement.Content? {
            let location = (storage.string as NSString).range(of: needle).location
            return (storage.attribute(.pithReplacement, at: location, effectiveRange: nil) as? BlockReplacement)?.content
        }
        XCTAssertTrue(hidden(0))
        XCTAssertFalse(hidden(2))
        XCTAssertTrue(hidden(9))
        XCTAssertFalse(hidden(11))
        guard case .table = replacement("| a |") else { return XCTFail("table not replaced") }
        guard case .diagram = replacement("```mermaid") else { return XCTFail("diagram not replaced") }

        let layout = try XCTUnwrap(view.layoutManager)
        func middle(of needle: String) -> NSPoint {
            let location = (storage.string as NSString).range(of: needle).location
            let line = layout.lineFragmentRect(forGlyphAt: layout.glyphIndexForCharacter(at: location), effectiveRange: nil)
            return NSPoint(x: line.midX, y: line.midY)
        }
        XCTAssertEqual(view.diagramLocation(at: middle(of: "```mermaid")), 38)
        XCTAssertNil(view.diagramLocation(at: middle(of: "| a |")))
        XCTAssertNil(view.diagramLocation(at: middle(of: "Title")))
        XCTAssertFalse(DocumentTextView().opensOnClick(at: middle(of: "```mermaid")))
        var opened: [String] = []
        coordinator.onOpenDiagram = { opened.append($0) }
        XCTAssertTrue(view.opensOnClick(at: middle(of: "```mermaid")))
        XCTAssertFalse(view.opensOnClick(at: middle(of: "Title")))
        view.onOpenDiagram?(38)
        view.onOpenDiagram?(2)
        XCTAssertEqual(opened, ["sequenceDiagram\n  A->>B: hi"])
    }

    func testFilesOpenedBeforeTheWorkspaceIsReadyWaitForIt() {
        var inbox = FileInbox()
        inbox.receive(["/a.md"])
        let first = inbox.take()
        XCTAssertEqual(first, ["/a.md"])
        XCTAssertEqual(inbox.waiting, [])
        XCTAssertEqual(inbox.take(), [])

        inbox.receive(["/b.md"])
        inbox.restore(first)
        XCTAssertEqual(inbox.waiting, ["/a.md", "/b.md"])
        XCTAssertEqual(inbox.take(), ["/a.md", "/b.md"])
    }

    func testFilesArrivingWhileEarlierOnesAreBeingOpenedAreDeliveredOnce() {
        let delegate = AppDelegate()
        var delivered: [[String]] = []
        var ready = false
        delegate.openFiles = { paths in
            guard ready else { return false }
            delivered.append(paths)
            if delivered.count == 1 {
                delegate.openFiles = delegate.openFiles
                delegate.application(NSApplication.shared, open: [URL(fileURLWithPath: "/c.md")])
            }
            return true
        }
        delegate.application(NSApplication.shared, open: [URL(fileURLWithPath: "/a.md"), URL(string: "https://x.dev")!])
        XCTAssertEqual(delivered, [])
        delegate.application(NSApplication.shared, open: [URL(fileURLWithPath: "/b.md")])
        XCTAssertEqual(delivered, [])
        ready = true
        delegate.deliverPendingFiles()
        XCTAssertEqual(delivered, [["/a.md", "/b.md"], ["/c.md"]])
        delegate.deliverPendingFiles()
        XCTAssertEqual(delivered.count, 2)
    }

    func testSteppingThroughMatchesRepaintsOnlyTheParagraphsThatHoldTheActiveOne() async throws {
        let path = try write("steps.md", "one x\n\ntwo\n\nthree x x")
        let controller = try OutlinerController(graph: try PithGraph.openInMemory())
        controller.openFile(path: path)
        await controller.file.settled()
        let file = try XCTUnwrap(controller.file.file)
        let view = DocumentTextView()
        view.textContainer?.containerSize = NSSize(width: 600, height: CGFloat.greatestFiniteMagnitude)
        let coordinator = MarkdownFileText.Coordinator()
        coordinator.wire(view, controller: controller)
        coordinator.load(file, into: view)
        let storage = try XCTUnwrap(view.textStorage)
        let found = [4, 16, 18].map { FfiPageMatch(blockId: "", start: UInt32($0), len: 1) }
        func active() -> [Bool] {
            [4, 16, 18].map {
                storage.attribute(.backgroundColor, at: $0, effectiveRange: nil) as? NSColor
                    == Theme.nsAccent.withAlphaComponent(0.45)
            }
        }

        coordinator.matches = MarkdownFileText.Coordinator.ranges(of: found, activeIndex: 0, in: file.text)
        coordinator.paint(view)
        XCTAssertEqual(active(), [true, false, false])
        XCTAssertEqual(coordinator.targets(of: .all), [0, 1, 2])

        let inactive = storage.attributes(at: 16, effectiveRange: nil) as NSDictionary
        let before = coordinator.matches
        coordinator.matches = MarkdownFileText.Coordinator.ranges(of: found, activeIndex: 2, in: file.text)
        let touched = coordinator.slots(holdingActiveOf: before, coordinator.matches)
        XCTAssertEqual(touched, [0, 2])
        coordinator.paint(view, .slots(touched))
        XCTAssertEqual(active(), [false, false, true])
        XCTAssertEqual(storage.attributes(at: 4, effectiveRange: nil) as NSDictionary, inactive)
        XCTAssertNil(storage.attribute(.backgroundColor, at: 8, effectiveRange: nil))
        XCTAssertEqual(coordinator.targets(of: .diagrams(source: nil)), [])
    }

    func testCommandNumberSwitchesTabsWhileViewingMarkdownFileWithOutlineMinimap() async throws {
        let path = try write("guide.md", "# One\n\nBody\n\n## Two\n\nMore\n")
        let graph = try PithGraph.openInMemory()
        let shortcuts = ShortcutStore(defaults: try XCTUnwrap(UserDefaults(suiteName: try TestDefaults.suiteName())), storageKey: "bindings")
        let primary = try OutlinerController(graph: graph, shortcuts: shortcuts)
        let workspace = Workspace(primary: primary)
        primary.openFile(path: path)
        await primary.file.settled()

        workspace.open(.screen(.allPages), .newTab)
        workspace.open(.screen(.shortcuts), .newTab)
        workspace.open(.journals, .newTab)
        workspace.selectTab(at: 0)
        XCTAssertEqual(workspace.layout.tabs.count, 4)
        XCTAssertEqual(workspace.layout.activeIndex, 0)

        let keyRouter = KeyRouter()
        var showSearch = false
        var showSidebar = false
        var sidebarCompact = false
        var sidebarPeek = false
        var themeMode = ThemeMode.dark
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1280, height: 820),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        let host = NSHostingView(
            rootView: ContentView(
                controller: primary,
                shortcuts: shortcuts,
                workspace: workspace,
                showSearch: Binding(get: { showSearch }, set: { showSearch = $0 }),
                showSidebar: Binding(get: { showSidebar }, set: { showSidebar = $0 }),
                sidebarCompact: Binding(get: { sidebarCompact }, set: { sidebarCompact = $0 }),
                sidebarPeek: Binding(get: { sidebarPeek }, set: { sidebarPeek = $0 }),
                themeMode: Binding(get: { themeMode }, set: { themeMode = $0 }),
                keyRouter: keyRouter,
                monitorSystemEvents: false
            )
        )
        host.frame = NSRect(x: 0, y: 0, width: 1280, height: 820)
        window.contentView = host
        window.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(50))
        window.layoutIfNeeded()
        defer {
            window.contentView = nil
        }

        let commandFour = KeyStroke(keyCode: 21, characters: "4", modifiers: .command)
        XCTAssertTrue(keyRouter.dispatch(commandFour))
        XCTAssertEqual(workspace.layout.activeIndex, 3)
    }
}
