import AppKit
import PithCore
@testable import PithMacApp
@testable import PithMacCore
import SwiftUI
import XCTest

@MainActor
final class WorkspaceTests: XCTestCase {
    private let seed = FfiTxMeta(writer: .user, actor: "setup", session: nil, summary: "seed", undoGroup: nil)

    private struct Scene {
        let workspace: Workspace
        let primary: OutlinerController
        let pageId: String
        let blockId: String
    }

    private func makeScene() throws -> Scene {
        let graph = try PithGraph.openInMemory()
        let pageId = newId()
        let blockId = newId()
        _ = try graph.applyOps(ops: [
            .createPage(id: pageId, title: "Alpha", journalDay: nil, documentMode: false),
            .insertBlock(id: blockId, pageId: pageId, parentId: nil, orderKey: try orderKeyBetween(lower: nil, upper: nil), content: "First"),
        ], meta: seed)
        let primary = try OutlinerController(graph: graph)
        primary.debounceNanoseconds = 60_000_000_000
        primary.selectPage(pageId)
        let workspace = Workspace(primary: primary)
        workspace.paneArea = CGSize(width: 1200, height: 800)
        return Scene(workspace: workspace, primary: primary, pageId: pageId, blockId: blockId)
    }

    func testASplitShowsTheSamePageInItsOwnPane() throws {
        let scene = try makeScene()
        scene.workspace.perform(.splitRight)

        let panes = scene.workspace.layout.activeTab.layout.paneIds
        XCTAssertEqual(panes.count, 2)
        let added = scene.workspace.focusedController
        XCTAssertFalse(added === scene.primary)
        XCTAssertEqual(added.pageTitle, "Alpha")
        XCTAssertEqual(added.rows.map(\.rawContent), ["First"])

        added.showAllPages()
        XCTAssertNil(scene.primary.listScreen)
        XCTAssertEqual(scene.primary.pageTitle, "Alpha")
    }

    func testAnEditInOnePaneShowsInTheOtherAtOnce() throws {
        let scene = try makeScene()
        scene.workspace.perform(.splitRight)
        let editor = scene.workspace.focusedController

        editor.focusBlock(scene.blockId)
        editor.updateDraft(blockId: scene.blockId, text: "First, edited", isComposing: false, caret: 13)
        editor.flushDraft()

        XCTAssertEqual(scene.primary.rows.map(\.rawContent), ["First, edited"])
    }

    func testAHiddenTabCatchesUpWhenItIsShownAgain() throws {
        let scene = try makeScene()
        scene.workspace.open(.page(scene.pageId), .newTab)
        let editor = scene.workspace.focusedController
        XCTAssertFalse(editor === scene.primary)

        editor.focusBlock(scene.blockId)
        editor.updateDraft(blockId: scene.blockId, text: "Edited in tab two", isComposing: false, caret: 17)
        editor.flushDraft()
        XCTAssertEqual(editor.rows.map(\.rawContent), ["Edited in tab two"])

        scene.workspace.selectTab(at: 0)
        XCTAssertTrue(scene.workspace.focusedController === scene.primary)
        XCTAssertEqual(scene.primary.rows.map(\.rawContent), ["Edited in tab two"])
    }

    func testAPaneHiddenByMaximizeCatchesUpWhenRestored() throws {
        let scene = try makeScene()
        scene.workspace.perform(.splitRight)
        let editor = scene.workspace.focusedController
        scene.workspace.perform(.maximizePane)

        editor.focusBlock(scene.blockId)
        editor.updateDraft(blockId: scene.blockId, text: "Edited while maximized", isComposing: false, caret: 22)
        editor.flushDraft()

        scene.workspace.perform(.maximizePane)
        XCTAssertEqual(scene.primary.rows.map(\.rawContent), ["Edited while maximized"])
    }

    func testAClosedPaneLetsGoOfItsController() throws {
        let scene = try makeScene()
        scene.workspace.perform(.splitRight)
        weak var added = scene.workspace.focusedController
        XCTAssertNotNil(added)

        XCTAssertTrue(scene.workspace.closeFocusedPane())
        XCTAssertNil(added)
    }

    func testEveryTabKeepsItsPanesMountedAndOnlyTheActiveTabShows() throws {
        let scene = try makeScene()
        let first = scene.workspace.layout.focusedPane
        scene.workspace.open(.page(scene.pageId), .newTab)
        let second = scene.workspace.layout.focusedPane
        let bounds = CGRect(x: 0, y: 0, width: 1000, height: 600)

        let surfaces = PaneSurface.all(in: scene.workspace.layout, bounds: bounds, inset: 0)
        XCTAssertEqual(surfaces, [
            PaneSurface(id: first, rect: bounds, isShown: false, isDimmed: false),
            PaneSurface(id: second, rect: bounds, isShown: true, isDimmed: false),
        ])
    }

    func testChoosingAnOpenTabForASplitMovesThatTabIntoIt() throws {
        let scene = try makeScene()
        scene.workspace.open(.pageTitled("Beta"), .newTab)
        let beta = scene.workspace.focusedController
        XCTAssertEqual(scene.workspace.otherTabs, [PaletteTab(index: 0, title: "Alpha", paneCount: 1)])

        scene.workspace.open(.tab(0), .split(.left))

        XCTAssertEqual(scene.workspace.layout.tabs.count, 1)
        XCTAssertEqual(scene.workspace.layout.activeTab.layout.paneIds.count, 2)
        XCTAssertTrue(scene.workspace.focusedController === scene.primary)
        scene.workspace.perform(.focusPaneRight)
        XCTAssertTrue(scene.workspace.focusedController === beta)
    }

    func testAnOpenTabIsOfferedFirstInTheSplitChooser() {
        let tabs = [
            PaletteTab(index: 0, title: "Alpha", paneCount: 1),
            PaletteTab(index: 2, title: "Reading list", paneCount: 3),
        ]
        let all = PaletteResults.build(query: "", filter: .all, hits: [], commands: [], recents: [], expanded: [], tabs: tabs)
        XCTAssertEqual(all.rows.map(\.id), ["tab:0", "tab:2"])
        XCTAssertEqual(all.rows.map(\.section), ["Open tabs", "Open tabs"])

        let filtered = PaletteResults.build(query: "read", filter: .all, hits: [], commands: [], recents: [], expanded: [], tabs: tabs)
        XCTAssertEqual(filtered.rows.map(\.id), ["tab:2", "create"])

        let none = PaletteResults.build(query: "", filter: .all, hits: [], commands: [], recents: [], expanded: [])
        XCTAssertEqual(none.rows.map(\.id), [])
    }

    func testASplitFromTheChooserOpensAnEmptyPaneThatPicksItsPage() throws {
        let scene = try makeScene()
        scene.workspace.splitChoosing(toward: .right)

        XCTAssertEqual(scene.workspace.layout.activeTab.layout.paneIds.count, 2)
        let added = scene.workspace.focusedController
        XCTAssertFalse(added === scene.primary)
        XCTAssertEqual(added.listScreen, .picker)

        added.pick(PaletteRow(.page(PalettePage(id: scene.pageId, title: "Alpha", highlighted: [], isJournal: false, backlinkCount: nil))))

        XCTAssertNil(added.listScreen)
        XCTAssertEqual(added.currentPage?.id, scene.pageId)
        XCTAssertFalse(added.canGoBack)
    }

    func testATabKeepsItsPagesNameWhileASplitIsBeingChosen() throws {
        let scene = try makeScene()
        scene.workspace.splitChoosing(toward: .right)

        let titled = scene.workspace.titleController(for: scene.workspace.layout.activeTab)
        XCTAssertTrue(titled === scene.primary)
        XCTAssertEqual(Workspace.title(for: titled), "Alpha")

        var refreshes = 0
        let observation = scene.workspace.objectWillChange.sink { refreshes += 1 }
        scene.workspace.focusedController.showAllPages()
        observation.cancel()

        XCTAssertEqual(refreshes, 1)
        XCTAssertEqual(Workspace.title(for: scene.workspace.titleController(for: scene.workspace.layout.activeTab)), "All pages")
    }

    func testLeavingTheChooserClosesItsPane() throws {
        let scene = try makeScene()
        scene.workspace.splitChoosing(toward: .down)
        scene.workspace.focusedController.dismissPicker?()

        XCTAssertEqual(scene.workspace.layout.activeTab.layout.paneIds.count, 1)
        XCTAssertTrue(scene.workspace.focusedController === scene.primary)
    }

    func testPickingAnOpenTabPutsItInTheChoosersPlace() throws {
        let scene = try makeScene()
        scene.workspace.open(.pageTitled("Beta"), .newTab)
        let beta = scene.workspace.focusedController
        scene.workspace.selectTab(at: 0)
        scene.workspace.splitChoosing(toward: .right)
        let chooser = scene.workspace.focusedController
        XCTAssertEqual(chooser.pickerTabs?(), [PaletteTab(index: 1, title: "Beta", paneCount: 1)])

        chooser.pick(PaletteRow(.tab(PaletteTab(index: 1, title: "Beta", paneCount: 1))))

        XCTAssertEqual(scene.workspace.layout.tabs.count, 1)
        XCTAssertEqual(scene.workspace.layout.activeTab.layout.paneIds.count, 2)
        XCTAssertTrue(scene.workspace.focusedController === beta)
        scene.workspace.perform(.focusPaneLeft)
        XCTAssertTrue(scene.workspace.focusedController === scene.primary)
    }

    func testClosingPanesEndsAtOneAndThenDeclines() throws {
        let scene = try makeScene()
        scene.workspace.perform(.splitRight)
        scene.workspace.open(.page(scene.pageId), .newTab)
        XCTAssertEqual(scene.workspace.layout.tabs.count, 2)

        XCTAssertTrue(scene.workspace.closeFocusedPane())
        XCTAssertEqual(scene.workspace.layout.tabs.count, 1)
        XCTAssertTrue(scene.workspace.closeFocusedPane())
        XCTAssertTrue(scene.workspace.layout.isSinglePane)
        XCTAssertTrue(scene.workspace.focusedController === scene.primary)
        XCTAssertFalse(scene.workspace.closeFocusedPane())
        XCTAssertTrue(scene.workspace.layout.isSinglePane)
    }

    func testPaneCommandsAreOfferedOnlyWhenTheyCanDoSomething() throws {
        let scene = try makeScene()
        for action in [AppAction.focusPaneLeft, .focusPaneRight, .maximizePane, .nextTab, .previousTab] {
            XCTAssertFalse(scene.primary.isAvailable(action), action.rawValue)
        }
        for action in [AppAction.newTab, .splitRight, .splitDown, .closePane] {
            XCTAssertTrue(scene.primary.isAvailable(action), action.rawValue)
        }

        scene.workspace.perform(.splitRight)
        let right = scene.workspace.focusedController
        XCTAssertTrue(right.isAvailable(.focusPaneLeft))
        XCTAssertFalse(right.isAvailable(.focusPaneRight))
        XCTAssertFalse(right.isAvailable(.focusPaneUp))
        XCTAssertTrue(right.isAvailable(.maximizePane))

        scene.workspace.perform(.maximizePane)
        XCTAssertFalse(right.isAvailable(.focusPaneLeft))

        scene.workspace.open(.page(scene.pageId), .newTab)
        XCTAssertTrue(scene.workspace.focusedController.isAvailable(.nextTab))
    }

    func testOnlyTheFocusedPaneTakesKeys() throws {
        let scene = try makeScene()
        let left = scene.workspace.layout.focusedPane
        scene.workspace.perform(.splitRight)
        let right = scene.workspace.layout.focusedPane

        XCTAssertFalse(scene.workspace.gate(for: left).isOpen())
        XCTAssertTrue(scene.workspace.gate(for: right).isOpen())

        scene.workspace.perform(.focusPaneLeft)
        XCTAssertTrue(scene.workspace.gate(for: left).isOpen())
        XCTAssertFalse(scene.workspace.gate(for: right).isOpen())
    }

    func testOpeningElsewhereLeavesTheSourcePaneAlone() throws {
        let scene = try makeScene()
        scene.primary.showAllPages()

        scene.workspace.open(.page(scene.pageId), .newTab)
        XCTAssertEqual(scene.workspace.layout.tabs.count, 2)
        XCTAssertEqual(scene.workspace.layout.activeIndex, 1)
        XCTAssertEqual(scene.workspace.focusedController.pageTitle, "Alpha")
        XCTAssertEqual(scene.primary.listScreen, .allPages)

        scene.workspace.open(.zoom(scene.blockId), .split(.right))
        XCTAssertEqual(scene.workspace.layout.activeTab.layout.paneIds.count, 2)
        XCTAssertEqual(scene.workspace.focusedController.zoomedBlockId, scene.blockId)
    }

    func testANewTabStartsWithNoHistoryEvenAfterTheFirstPaneCloses() throws {
        let scene = try makeScene()
        scene.primary.showAllPages()
        XCTAssertTrue(scene.primary.canGoBack)
        scene.workspace.perform(.splitRight)
        scene.workspace.perform(.focusPaneLeft)
        XCTAssertTrue(scene.workspace.focusedController === scene.primary)
        XCTAssertTrue(scene.workspace.closeFocusedPane())

        scene.workspace.open(.pageTitled("Beta"), .newTab)
        let opened = scene.workspace.focusedController
        XCTAssertFalse(opened === scene.primary)
        XCTAssertEqual(opened.pageTitle, "Beta")
        XCTAssertFalse(opened.canGoBack)
    }

    func testEveryPaneSharesOneSyncAndOneTransferState() throws {
        let scene = try makeScene()
        scene.workspace.perform(.splitRight)
        let added = scene.workspace.focusedController
        XCTAssertFalse(added === scene.primary)
        XCTAssertTrue(added.sync === scene.primary.sync)
        XCTAssertTrue(added.transfer === scene.primary.transfer)
    }

    func testTabNumbersSelectTabsOnlyWhenThereAreSeveral() throws {
        let scene = try makeScene()
        let commandOne = KeyStroke(keyCode: 18, characters: "1", modifiers: .command)
        XCTAssertFalse(scene.workspace.handleTabNumber(commandOne))

        scene.workspace.open(.page(scene.pageId), .newTab)
        XCTAssertEqual(scene.workspace.layout.activeIndex, 1)
        XCTAssertTrue(scene.workspace.handleTabNumber(commandOne))
        XCTAssertEqual(scene.workspace.layout.activeIndex, 0)
        XCTAssertFalse(scene.workspace.handleTabNumber(KeyStroke(keyCode: 20, characters: "3", modifiers: .command)))
        XCTAssertFalse(scene.workspace.handleTabNumber(KeyStroke(keyCode: 18, characters: "1")))
    }

    func testNoTwoDefaultShortcutsInOverlappingScopesShareAKey() {
        var owners: [KeyCombo: [AppAction]] = [:]
        for action in AppAction.allCases {
            if let combo = action.defaultCombo {
                owners[combo, default: []].append(action)
            }
        }
        for (combo, actions) in owners where actions.count > 1 {
            for (index, first) in actions.enumerated() {
                for second in actions[(index + 1)...] {
                    XCTAssertFalse(
                        first.scope.overlaps(with: second.scope),
                        "\(combo.displayString) is the default for both \(first.rawValue) and \(second.rawValue)"
                    )
                }
            }
        }
    }

    func testOpeningAPaneStaysFastOnALargeLibrary() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["PITH_PERF"] == "1", "set PITH_PERF=1 to run")
        let graph = try PithGraph.openInMemory()
        var batch: [FfiOp] = []
        for page in 0..<10_000 {
            let id = newId()
            batch.append(.createPage(id: id, title: "Library \(page)", journalDay: nil, documentMode: false))
            batch.append(.insertBlock(id: newId(), pageId: id, parentId: nil, orderKey: try orderKeyBetween(lower: nil, upper: nil), content: "Note \(page)"))
            if batch.count >= 2000 {
                _ = try graph.applyOps(ops: batch, meta: seed)
                batch = []
            }
        }
        let workspace = Workspace(primary: try OutlinerController(graph: graph))
        workspace.paneArea = CGSize(width: 4000, height: 2000)
        let clock = ContinuousClock()
        var samples: [Double] = []
        for _ in 0..<3 {
            let elapsed = clock.measure { workspace.perform(.splitRight) }
            samples.append(Double(elapsed.components.attoseconds) / 1e15 + Double(elapsed.components.seconds) * 1000)
        }
        print("PERF open pane on 10k pages (ms):", samples.map { String(format: "%.1f", $0) }.joined(separator: ", "))
        XCTAssertEqual(workspace.layout.activeTab.layout.paneIds.count, 4)
        XCTAssertLessThan(samples.max() ?? .infinity, 50)
    }

    private func footprintMegabytes() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : 0
    }

    func testManyTabsStayCheapOnALargeLibrary() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["PITH_PERF"] == "1", "set PITH_PERF=1 to run")
        let graph = try PithGraph.openInMemory()
        var batch: [FfiOp] = []
        var firstPage = ""
        var firstBlock = ""
        for page in 0..<10_000 {
            let id = newId()
            let block = newId()
            if page == 0 {
                firstPage = id
                firstBlock = block
            }
            batch.append(.createPage(id: id, title: "Library \(page)", journalDay: nil, documentMode: false))
            batch.append(.insertBlock(id: block, pageId: id, parentId: nil, orderKey: try orderKeyBetween(lower: nil, upper: nil), content: "Note \(page)"))
            if batch.count >= 2000 {
                _ = try graph.applyOps(ops: batch, meta: seed)
                batch = []
            }
        }
        let primary = try OutlinerController(graph: graph)
        primary.debounceNanoseconds = 60_000_000_000
        primary.selectPage(firstPage)
        let workspace = Workspace(primary: primary)
        workspace.paneArea = CGSize(width: 1200, height: 800)
        let clock = ContinuousClock()
        func milliseconds(_ work: () -> Void) -> Double {
            let elapsed = clock.measure(work)
            return Double(elapsed.components.attoseconds) / 1e15 + Double(elapsed.components.seconds) * 1000
        }

        let before = footprintMegabytes()
        for _ in 0..<8 {
            workspace.open(.page(firstPage), .newTab)
        }
        let perTab = (footprintMegabytes() - before) / 8

        let editor = workspace.focusedController
        editor.focusBlock(firstBlock)
        let edit = milliseconds {
            editor.updateDraft(blockId: firstBlock, text: "Edited", isComposing: false, caret: 6)
            editor.flushDraft()
        }
        let idleSwitch = milliseconds { workspace.selectTab(at: 1) }
        let staleSwitch = milliseconds { workspace.selectTab(at: 0) }
        print(String(format: "PERF 8 tabs on 10k pages: %.2f MB per tab, edit %.2f ms, switch %.2f ms, switch to stale tab %.2f ms", perTab, edit, idleSwitch, staleSwitch))
        XCTAssertEqual(primary.rows.map(\.rawContent), ["Edited"])
        XCTAssertLessThan(perTab, 8)
        XCTAssertLessThan(edit, 16)
        XCTAssertLessThan(max(idleSwitch, staleSwitch), 16)
    }

    func testClosingAndMaximizingASpecificPaneTargetsThatPane() throws {
        let scene = try makeScene()
        let first = scene.workspace.layout.focusedPane
        scene.workspace.perform(.splitRight)
        let second = scene.workspace.layout.focusedPane
        XCTAssertNotEqual(first, second)

        scene.workspace.toggleMaximize(first)
        XCTAssertTrue(scene.workspace.layout.activeTab.isMaximized)
        XCTAssertEqual(scene.workspace.layout.focusedPane, first)

        scene.workspace.toggleMaximize(first)
        XCTAssertFalse(scene.workspace.layout.activeTab.isMaximized)

        XCTAssertTrue(scene.workspace.closePane(second))
        XCTAssertEqual(scene.workspace.layout.activeTab.layout.paneIds, [first])
        XCTAssertFalse(scene.workspace.closePane(first))
    }

    func testTabHitTestBlocksWindowDragOverWindowChrome() throws {
        let scene = try makeScene()
        scene.workspace.open(.page(scene.pageId), .newTab)
        let shortcuts = ShortcutStore()
        var centerY: CGFloat = 19
        var leadingX: CGFloat = 78
        let root = WorkspaceTabStrip(
            workspace: scene.workspace,
            shortcuts: shortcuts,
            onNewTab: {},
            onSplit: { _ in }
        )
        .padding(.leading, 80)
        .frame(height: 38)
        .frame(maxWidth: .infinity)
        .background(
            WindowChromeArea(
                trafficLightCenterY: .init(get: { centerY }, set: { centerY = $0 }),
                controlsLeadingX: .init(get: { leadingX }, set: { leadingX = $0 })
            )
        )
        .coordinateSpace(name: RootSpace.name)

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 600),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        let host = NSHostingView(rootView: VStack(spacing: 0) { root; Spacer() }.ignoresSafeArea().frame(width: 900, height: 600))
        window.contentView = host
        window.orderBack(nil)
        host.layoutSubtreeIfNeeded()

        let pointInContent = NSPoint(x: 100, y: host.isFlipped ? 14 : 600 - 14)
        let pointInTheme = host.convert(pointInContent, to: host.superview)
        let hitInTheme = host.superview?.hitTest(pointInTheme)
        XCTAssertEqual(hitInTheme?.mouseDownCanMoveWindow, false)

        scene.workspace.paneFrame = CGRect(x: 0, y: 38, width: 900, height: 562)
        scene.workspace.paneArea = CGSize(width: 900, height: 562)
        let downPoint = NSPoint(x: 100, y: 600 - 19)
        let dragPoint = NSPoint(x: 750, y: 300)
        let down = NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: downPoint,
            modifierFlags: [],
            timestamp: 1,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 1,
            clickCount: 1,
            pressure: 1
        )!
        let upAtDown = NSEvent.mouseEvent(
            with: .leftMouseUp,
            location: downPoint,
            modifierFlags: [],
            timestamp: 1.5,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 1,
            clickCount: 1,
            pressure: 1
        )!
        window.sendEvent(down)
        window.sendEvent(upAtDown)
        XCTAssertEqual(scene.workspace.layout.activeIndex, 0)
        scene.workspace.selectTab(at: 1)

        let drag = NSEvent.mouseEvent(
            with: .leftMouseDragged,
            location: dragPoint,
            modifierFlags: [],
            timestamp: 2,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 1,
            clickCount: 1,
            pressure: 1
        )!
        let up = NSEvent.mouseEvent(
            with: .leftMouseUp,
            location: dragPoint,
            modifierFlags: [],
            timestamp: 3,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 1,
            clickCount: 1,
            pressure: 1
        )!
        window.sendEvent(down)
        window.sendEvent(drag)
        XCTAssertEqual(scene.workspace.dockPreview, .right)
        window.sendEvent(up)
        XCTAssertEqual(scene.workspace.layout.activeTab.layout.paneIds.count, 2)
        XCTAssertEqual(scene.workspace.layout.tabs.count, 1)
    }

    func testCommandWClosesTabThenClosesWindowOnLastTab() throws {
        let scene = try makeScene()
        scene.workspace.open(.screen(.allPages), .newTab)
        XCTAssertEqual(scene.workspace.layout.tabs.count, 2)

        final class TrackingWindow: NSWindow {
            var closeRequested = false
            override func performClose(_ sender: Any?) {
                closeRequested = true
                super.performClose(sender)
            }
        }

        let keyRouter = KeyRouter()
        var showSearch = false
        var showSidebar = false
        var sidebarCompact = false
        var sidebarPeek = false
        var themeMode = ThemeMode.dark
        let window = TrackingWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1000, height: 700),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        let host = NSHostingView(
            rootView: ContentView(
                controller: scene.primary,
                shortcuts: scene.primary.shortcuts,
                workspace: scene.workspace,
                showSearch: Binding(get: { showSearch }, set: { showSearch = $0 }),
                showSidebar: Binding(get: { showSidebar }, set: { showSidebar = $0 }),
                sidebarCompact: Binding(get: { sidebarCompact }, set: { sidebarCompact = $0 }),
                sidebarPeek: Binding(get: { sidebarPeek }, set: { sidebarPeek = $0 }),
                themeMode: Binding(get: { themeMode }, set: { themeMode = $0 }),
                keyRouter: keyRouter,
                monitorSystemEvents: false
            )
        )
        host.frame = NSRect(x: 0, y: 0, width: 1000, height: 700)
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        window.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        defer {
            window.contentView = nil
            window.orderOut(nil)
        }

        let commandW = KeyStroke(keyCode: 13, characters: "w", modifiers: .command)
        XCTAssertTrue(keyRouter.dispatch(commandW))
        XCTAssertEqual(scene.workspace.layout.tabs.count, 1)
        XCTAssertFalse(window.closeRequested)

        XCTAssertTrue(keyRouter.dispatch(commandW))
        XCTAssertEqual(scene.workspace.layout.tabs.count, 1)
        XCTAssertTrue(window.closeRequested)
    }

    func testTabTitleFollowsJournalDateFormatSetting() throws {
        let scene = try makeScene()
        scene.primary.openJournal(date: "2026-04-01")

        XCTAssertEqual(Workspace.title(for: scene.primary, dateFormat: .iso), "2026-04-01")
        XCTAssertEqual(Workspace.title(for: scene.primary, dateFormat: .medium), "Apr 1, 2026")
        XCTAssertEqual(Workspace.title(for: scene.primary, dateFormat: .weekday), "Wed, Apr 1, 2026")
        XCTAssertEqual(Workspace.title(for: scene.primary, dateFormat: .dayFirst), "1 Apr 2026")

        scene.primary.selectPage(scene.pageId)
        XCTAssertEqual(Workspace.title(for: scene.primary, dateFormat: .medium), "Alpha")
    }

    func testMovePaneToTabAndUnsplitTabActionsManageSplitPanes() throws {
        let scene = try makeScene()
        XCTAssertFalse(scene.workspace.isAvailable(.movePaneToTab))
        XCTAssertFalse(scene.workspace.isAvailable(.unsplitTab))

        let firstPane = scene.workspace.layout.focusedPane
        scene.workspace.perform(.splitRight)
        let secondPane = scene.workspace.layout.focusedPane
        XCTAssertTrue(scene.workspace.isAvailable(.movePaneToTab))
        XCTAssertTrue(scene.workspace.isAvailable(.unsplitTab))

        scene.workspace.perform(.movePaneToTab)
        XCTAssertEqual(scene.workspace.layout.tabs.count, 2)
        XCTAssertEqual(scene.workspace.layout.tabs[0].layout.paneIds, [firstPane])
        XCTAssertEqual(scene.workspace.layout.tabs[1].layout.paneIds, [secondPane])
        XCTAssertEqual(scene.workspace.layout.focusedPane, secondPane)
        XCTAssertFalse(scene.workspace.isAvailable(.movePaneToTab))

        scene.workspace.perform(.splitRight)
        scene.workspace.perform(.splitDown)
        XCTAssertEqual(scene.workspace.layout.activeTab.layout.paneIds.count, 3)

        scene.workspace.perform(.unsplitTab)
        XCTAssertEqual(scene.workspace.layout.tabs.count, 4)
        XCTAssertTrue(scene.workspace.layout.tabs.allSatisfy { $0.layout.paneIds.count == 1 })
    }

    func testSwitchingBetweenTwoReadOnlyFileTabsUpdatesFocusedDestination() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("pith-ro-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let fileA = dir.appendingPathComponent("alpha.md").path
        let fileB = dir.appendingPathComponent("beta.md").path
        try "# Alpha\n\nBody A\n".write(toFile: fileA, atomically: true, encoding: .utf8)
        try "# Beta\n\nBody B\n".write(toFile: fileB, atomically: true, encoding: .utf8)

        let standardizedA = (fileA as NSString).standardizingPath
        let standardizedB = (fileB as NSString).standardizingPath
        let scene = try makeScene()

        scene.workspace.openFile(fileA)
        let tabA = scene.workspace.layout.activeIndex
        XCTAssertEqual(scene.workspace.focusedController.sidebarDestination, .file(standardizedA))

        scene.workspace.openFile(fileB)
        let tabB = scene.workspace.layout.activeIndex
        XCTAssertNotEqual(tabA, tabB)
        XCTAssertEqual(scene.workspace.focusedController.sidebarDestination, .file(standardizedB))

        scene.workspace.selectTab(at: tabA)
        XCTAssertEqual(scene.workspace.focusedController.sidebarDestination, .file(standardizedA))

        scene.workspace.selectTab(at: tabB)
        XCTAssertEqual(scene.workspace.focusedController.sidebarDestination, .file(standardizedB))
    }

    func testMultipleWindowsClaimIndependentWorkspacesAndBroadcastLocalWrites() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("pith-win-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let dbPath = dir.appendingPathComponent("graph.sqlite").path
        let suite = "pith.test.multiwindow.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let bootstrap = AppBootstrap(
            treeStore: TreeStore(defaults: defaults, defaultPath: dbPath),
            envOverridePath: dbPath,
            isSnapshot: true,
            sessionStore: WorkspaceSessionStore(defaults: defaults)
        )
        let window1 = UUID()
        let window2 = UUID()

        guard let ws1 = bootstrap.claimWorkspace(for: window1),
              let ws2 = bootstrap.claimWorkspace(for: window2) else {
            return XCTFail("expected two workspaces")
        }
        XCTAssertFalse(ws1 === ws2)
        XCTAssertTrue(bootstrap.claimWorkspace(for: window2) === ws2)

        let pageId = newId()
        let blockId = newId()
        _ = try ws1.primary.graph.applyOps(
            ops: [
                .createPage(id: pageId, title: "Shared", journalDay: nil, documentMode: false),
                .insertBlock(id: blockId, pageId: pageId, parentId: nil, orderKey: try orderKeyBetween(lower: nil, upper: nil), content: "Before"),
            ],
            meta: seed
        )
        ws1.primary.applyChanges()
        ws1.primary.selectPage(pageId)
        ws2.primary.selectPage(pageId)
        XCTAssertEqual(ws1.primary.rows.map(\.rawContent), ["Before"])
        XCTAssertEqual(ws2.primary.rows.map(\.rawContent), ["Before"])

        ws2.primary.focusBlock(blockId)
        ws2.primary.updateDraft(blockId: blockId, text: "After", isComposing: false, caret: 5)
        ws2.primary.flushDraft()

        XCTAssertEqual(ws1.primary.rows.map(\.rawContent), ["After"])

        let chrome2 = WindowChromeState()
        bootstrap.activate(workspace: ws2, chrome: chrome2)
        XCTAssertTrue(bootstrap.activeWorkspace === ws2)
        XCTAssertTrue(bootstrap.activeChrome === chrome2)

        bootstrap.releaseWindow(window2)
        XCTAssertTrue(bootstrap.activeWorkspace === ws1)
        bootstrap.releaseWindow(window1)
    }

    func testInteractingWithInactiveReadOnlyPaneFocusesItInSplit() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("pith-split-ro-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let fileA = dir.appendingPathComponent("alpha.md").path
        let fileB = dir.appendingPathComponent("beta.md").path
        try "# Alpha\n\nBody A\n".write(toFile: fileA, atomically: true, encoding: .utf8)
        try "# Beta\n\nBody B\n".write(toFile: fileB, atomically: true, encoding: .utf8)

        let scene = try makeScene()
        scene.primary.openFile(path: fileA)
        let leftPane = scene.workspace.layout.focusedPane
        scene.workspace.open(.file(path: fileB, anchor: nil), .split(.right))
        let rightPane = scene.workspace.layout.focusedPane
        XCTAssertNotEqual(leftPane, rightPane)
        XCTAssertEqual(scene.workspace.layout.focusedPane, rightPane)

        var showSearch = false
        var showSidebar = true
        var sidebarCompact = false
        var sidebarPeek = false
        var themeMode = ThemeMode.dark
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1100, height: 700),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        let host = NSHostingView(
            rootView: ContentView(
                controller: scene.primary,
                shortcuts: scene.primary.shortcuts,
                workspace: scene.workspace,
                showSearch: Binding(get: { showSearch }, set: { showSearch = $0 }),
                showSidebar: Binding(get: { showSidebar }, set: { showSidebar = $0 }),
                sidebarCompact: Binding(get: { sidebarCompact }, set: { sidebarCompact = $0 }),
                sidebarPeek: Binding(get: { sidebarPeek }, set: { sidebarPeek = $0 }),
                themeMode: Binding(get: { themeMode }, set: { themeMode = $0 }),
                monitorSystemEvents: false
            )
        )
        host.frame = NSRect(x: 0, y: 0, width: 1100, height: 700)
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        window.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        defer {
            window.contentView = nil
            window.orderOut(nil)
        }

        scene.primary.file.interactionBegan.send()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(scene.workspace.layout.focusedPane, leftPane)
        XCTAssertEqual(
            scene.workspace.focusedController.sidebarDestination,
            .file((fileA as NSString).standardizingPath)
        )

        scene.workspace.controller(for: rightPane).file.interactionBegan.send()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(scene.workspace.layout.focusedPane, rightPane)
        XCTAssertEqual(
            scene.workspace.focusedController.sidebarDestination,
            .file((fileB as NSString).standardizingPath)
        )
    }
}
