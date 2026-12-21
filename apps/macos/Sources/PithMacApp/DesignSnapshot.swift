import AppKit
import PithCore
import PithMacCore
import SwiftUI

@MainActor
enum DesignSnapshot {
    static var outputDirectory: URL? {
        ProcessInfo.processInfo.environment["PITH_SNAPSHOT"].map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    static func run(
        controller: OutlinerController,
        workspace: Workspace,
        showSidebar: Binding<Bool>,
        themeMode: Binding<ThemeMode>,
        showSearch: Binding<Bool>
    ) async {
        guard let directory = outputDirectory else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        guard let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }) else { return }
        window.setContentSize(NSSize(width: 1280, height: 820))

        if ProcessInfo.processInfo.environment["PITH_SNAPSHOT_PANES"] != nil {
            await runWorkspace(workspace, window: window, directory: directory, themeMode: themeMode, showSidebar: showSidebar, showSearch: showSearch)
            NSApp.terminate(nil)
            return
        }

        if ProcessInfo.processInfo.environment["PITH_SNAPSHOT_FILE"] != nil {
            for _ in 0..<10 where workspace.focusedController.listScreen?.filePath == nil {
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
            if workspace.focusedController.listScreen?.filePath != nil {
                await workspace.focusedController.file.settled()
                await capture(window, directory, "21-file-opened")
            }
            for mode in [ThemeMode.dark, .light] {
                themeMode.wrappedValue = mode
                showSidebar.wrappedValue = true
                await runFileScene(controller, window: window, directory: directory, mode: mode)
            }
            NSApp.terminate(nil)
            return
        }

        for mode in [ThemeMode.dark, .light] {
            themeMode.wrappedValue = mode
            showSidebar.wrappedValue = true
            controller.openTodayJournal()
            await capture(window, directory, "\(mode.rawValue)-1-journals")

            if let first = controller.rows.first {
                controller.focusBlock(first.id)
                await capture(window, directory, "\(mode.rawValue)-2-editing")
                controller.blurFocus()
            }

            if let page = controller.favoritePages.last {
                controller.selectPage(page.id)
                await capture(window, directory, "\(mode.rawValue)-3-page")
                if let row = controller.rows.first(where: \.hasChildren) {
                    controller.zoom(into: row.id)
                    await capture(window, directory, "\(mode.rawValue)-4-zoom")
                }
            }

            controller.showAllPages()
            controller.directory.selectedTab = .pages
            await capture(window, directory, "\(mode.rawValue)-5-all-pages")
            scrollLongestToBottom(in: window)
            await capture(window, directory, "\(mode.rawValue)-5-all-pages-scrolled")

            controller.directory.selectedTab = .journals
            for width in [1280, 520, 380] {
                window.setContentSize(NSSize(width: width, height: 820))
                controller.directory.journalCalendar = nil
                await capture(window, directory, "\(mode.rawValue)-12-calendar-\(width)")
                controller.directory.journalCalendar = JournalDay(iso: "2026-11-26").map(JournalCalendarState.init(selected:))
                await capture(window, directory, "\(mode.rawValue)-12-calendar-\(width)-written")
                controller.directory.selectedTab = .pages
                await capture(window, directory, "\(mode.rawValue)-12-calendar-\(width)-pages-tab")
                controller.directory.selectedTab = .journals
            }
            controller.directory.journalCalendar = nil
            window.setContentSize(NSSize(width: 1280, height: 820))

            controller.showShortcuts()
            await capture(window, directory, "\(mode.rawValue)-7-shortcuts")
            scrollLongestToBottom(in: window)
            await capture(window, directory, "\(mode.rawValue)-8-shortcuts-scrolled")

            controller.openTodayJournal()
            if let nested = controller.rows.first(where: { $0.depth > 0 }) {
                controller.focusBlock(nested.id)
                controller.expandSelection()
                controller.expandSelection()
                await capture(window, directory, "\(mode.rawValue)-19-selection")
                controller.clearSelection()
            }

            controller.beginAddingTag()
            await capture(window, directory, "\(mode.rawValue)-18-add-tag")
            controller.cancelAddingTag()

            controller.showSettings()
            await capture(window, directory, "\(mode.rawValue)-9-settings")
            scrollLongestToBottom(in: window)
            await capture(window, directory, "\(mode.rawValue)-9-settings-sync")
            await captureSyncSetup(workspace.primary.sync.setup, window: window, directory: directory, mode: mode)
            for width in [520, 380] {
                window.setContentSize(NSSize(width: width, height: 820))
                scrollLongestToBottom(in: window)
                await capture(window, directory, "\(mode.rawValue)-9-settings-\(width)")
            }
            window.setContentSize(NSSize(width: 1280, height: 820))

            await controller.refreshTags().value
            if let tag = controller.tags.tags.max(by: { $0.counts.open < $1.counts.open }) {
                for style in TaskMarkStyle.allCases {
                    AppSettings.shared.taskMarkStyle = style
                    controller.showTasks(.tag(tag.page.id))
                    await controller.refreshTasks()?.value
                    await capture(window, directory, "\(mode.rawValue)-13-tag-\(style.rawValue)")
                }
                AppSettings.shared.taskMarkStyle = .arc
                for width in [520, 380] {
                    window.setContentSize(NSSize(width: width, height: 820))
                    await capture(window, directory, "\(mode.rawValue)-13-tag-\(width)")
                }
                window.setContentSize(NSSize(width: 1280, height: 820))
                if let task = controller.tasks.visibleItems.first {
                    controller.openTagPicker(for: task.row.id)
                    await capture(window, directory, "\(mode.rawValue)-15-tag-picker")
                    controller.closeTagPicker()
                }
                controller.selectPage(tag.page.id)
                await capture(window, directory, "\(mode.rawValue)-14-tag-page-rollups")
                controller.showTasks(.open)
                await controller.refreshTasks()?.value
                await capture(window, directory, "\(mode.rawValue)-15-tasks")
                if let page = controller.tasks.pages.first {
                    controller.tasks.select(.page(page.filter))
                    await capture(window, directory, "\(mode.rawValue)-15-tasks-page")
                }
                controller.tasks.query.status = .toDo
                await capture(window, directory, "\(mode.rawValue)-15-tasks-status")
                controller.tasks.query.status = nil
                controller.tasks.select(.page(.all))
                if let first = controller.tasks.visibleItems.first {
                    controller.openStatusMenu(StatusMenuRequest(blockId: first.row.id, current: TaskStatus(first.state), anchor: CGRect(x: 408, y: 238, width: 14, height: 14)))
                    await capture(window, directory, "\(mode.rawValue)-16-status-menu")
                    controller.closeStatusMenu()
                }
                for width in [520, 380] {
                    window.setContentSize(NSSize(width: width, height: 820))
                    await capture(window, directory, "\(mode.rawValue)-15-tasks-\(width)")
                }
                window.setContentSize(NSSize(width: 1280, height: 820))
            }

            if let docPageId = try? seedDocumentScene(controller) {
                _ = await MermaidRenderer.shared.render(documentSceneDiagram, appearance: window.effectiveAppearance)
                controller.selectPage(docPageId)
                for width in [1280, 520, 380] {
                    window.setContentSize(NSSize(width: width, height: 820))
                    await capture(window, directory, "\(mode.rawValue)-20-document-\(width)")
                    if width == 1280 {
                        scrollLongestToBottom(in: window)
                        await capture(window, directory, "\(mode.rawValue)-20-document-\(width)-end")
                    }
                }
                window.setContentSize(NSSize(width: 1280, height: 820))
            }

            await runFileScene(controller, window: window, directory: directory, mode: mode)

            controller.createNewBlankPage()
            await capture(window, directory, "\(mode.rawValue)-10-new-page")

            controller.openTodayJournal()
            showSidebar.wrappedValue = false
            await capture(window, directory, "\(mode.rawValue)-6-sidebar-hidden")

            for width in [1280, 520, 380] {
                window.setContentSize(NSSize(width: width, height: 820))
                for (name, query) in [("recent", ""), ("pith", "pith"), ("block", "planned week")] {
                    showSearch.wrappedValue = true
                    try? await Task.sleep(nanoseconds: 300_000_000)
                    controller.search.input = query
                    await capture(window, directory, "\(mode.rawValue)-11-palette-\(width)-\(name)")
                    showSearch.wrappedValue = false
                    try? await Task.sleep(nanoseconds: 300_000_000)
                }
            }
            window.setContentSize(NSSize(width: 1280, height: 820))
        }
        NSApp.terminate(nil)
    }

    private static let documentSceneTitle = "Writing sample"
    private static let documentSceneText = """
    # Quiet tools

    Good tools **disappear** while you work. They keep *state* out of the way and let ~~friction~~ thought lead, as in [[Reading list]].

    - Write first
      - edit later, once the first draft has settled and the shape of the argument is clear enough to cut
        - third level
    - Keep `notes` close

    Notes on a later line
    ## Second level
    ### Third level
    #### Fourth level

    > Attention is the scarce part. 日本語 🙂

    | Tool | Mode | Notes |
    | :--- | :---: | ---: |
    | pith | **local** | 12 |
    | sync | later | 3 |

    ```swift
    let focus = true

    print(focus)
    ```
    """

    @MainActor
    private static let documentSceneDiagram = """
    sequenceDiagram
      Writer->>pith: types a paragraph
      pith-->>Writer: renders live
    """

    private static let fileSceneWideDiagram = """
    sequenceDiagram
      participant Caller as Homeowner (Phone)
      participant Voice as Voice Orchestrator (VAD + STT + TTS)
      participant Ingress as Work-Agent Ingress API
      participant Actor as Durable Work Agent
      participant CRM as ServiceTitan (3P CRM)
      participant Client as Contractor Dashboard / Mobile
      Caller->>Voice: Calls contractor
      Voice->>Ingress: POST /workflows/ticket
      Ingress-->Actor: Spawn Durable Work Agent
      Actor->>CRM: POST /tickets with an idempotency key
      Actor-->Client: Push notification and dashboard update
    """

    private static let fileSceneFlowchart = """
    flowchart LR
      File[README.md] --> Core[pith-core]
      Core --> View[File view]
    """

    private static func runFileScene(_ controller: OutlinerController, window: NSWindow, directory: URL, mode: ThemeMode) async {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("pith-snapshot-file", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("README.md")
        let text = "---\nstatus: draft\nowner: docs\n---\n\n" + documentSceneText
            + "\n\n1. Open the file\n2. Read it in [the guide](GUIDE.md#setup)\n\n```mermaid\n" + documentSceneDiagram
            + "\n```\n\n```mermaid\n" + fileSceneFlowchart + "\n```\n\n```mermaid\n" + fileSceneWideDiagram + "\n```\n"
        guard (try? text.write(to: file, atomically: true, encoding: .utf8)) != nil else { return }
        let given = ProcessInfo.processInfo.environment["PITH_SNAPSHOT_FILE"] ?? ""
        controller.openFile(path: FileManager.default.fileExists(atPath: given) ? given : file.path)
        await controller.file.settled()
        let diagrams = controller.file.file?.paragraphs.flatMap(\.style.diagrams).map(\.source) ?? []
        var widest: (source: String, width: CGFloat)?
        for diagram in diagrams {
            if case let .image(image) = await MermaidRenderer.shared.render(diagram, appearance: window.effectiveAppearance),
               image.size.width > widest?.width ?? 0 {
                widest = (diagram, image.size.width)
            }
        }
        for width in [1280, 520, 380] {
            window.setContentSize(NSSize(width: width, height: 820))
            await capture(window, directory, "\(mode.rawValue)-21-file-\(width)")
            if width == 1280 {
                scrollLongestToBottom(in: window)
                await capture(window, directory, "\(mode.rawValue)-21-file-\(width)-end")
                controller.file.zoomedDiagram = widest?.source
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                await capture(window, directory, "\(mode.rawValue)-21-file-\(width)-zoom")
                controller.file.zoomedDiagram = nil
            }
        }
        window.setContentSize(NSSize(width: 1280, height: 820))
        try? FileManager.default.removeItem(at: folder)
    }

    private static func runWorkspace(
        _ workspace: Workspace,
        window: NSWindow,
        directory: URL,
        themeMode: Binding<ThemeMode>,
        showSidebar: Binding<Bool>,
        showSearch: Binding<Bool>
    ) async {
        showSidebar.wrappedValue = true
        for mode in [ThemeMode.dark, .light] {
            themeMode.wrappedValue = mode
            window.setContentSize(NSSize(width: 1280, height: 820))
            await capture(window, directory, "\(mode.rawValue)-panes-1-single")

            workspace.perform(.splitRight)
            if let page = workspace.primary.recentPages.first {
                workspace.focusedController.selectPage(page.id)
            }
            await capture(window, directory, "\(mode.rawValue)-panes-2-split-right")

            workspace.perform(.splitDown)
            workspace.focusedController.showTasks(.open)
            await capture(window, directory, "\(mode.rawValue)-panes-3-three")

            workspace.perform(.focusPaneLeft)
            await capture(window, directory, "\(mode.rawValue)-panes-4-focus-left")

            workspace.perform(.maximizePane)
            await capture(window, directory, "\(mode.rawValue)-panes-5-maximized")
            workspace.perform(.maximizePane)

            let recent = workspace.primary.recentPages
            if let first = recent.first, let last = recent.last {
                workspace.open(.page(first.id), .newTab)
                workspace.focusedController.showAllPages()
                workspace.open(.page(last.id), .newTab)
            }
            await capture(window, directory, "\(mode.rawValue)-panes-6-tabs")
            workspace.focusedController.search.placement = .newTab
            showSearch.wrappedValue = true
            await capture(window, directory, "\(mode.rawValue)-panes-6-new-tab-palette")
            showSearch.wrappedValue = false
            try? await Task.sleep(nanoseconds: 300_000_000)
            workspace.splitChoosing(toward: .right)
            await capture(window, directory, "\(mode.rawValue)-panes-6-split-chooser")
            workspace.focusedController.search.input = "team"
            try? await Task.sleep(nanoseconds: 400_000_000)
            await capture(window, directory, "\(mode.rawValue)-panes-6-split-chooser-search")
            workspace.focusedController.dismissPicker?()
            workspace.dockPreview = .left
            await capture(window, directory, "\(mode.rawValue)-panes-6-dock-preview")
            workspace.dockPreview = nil
            for width in [520, 380] {
                window.setContentSize(NSSize(width: width, height: 820))
                await capture(window, directory, "\(mode.rawValue)-panes-6-tabs-\(width)")
            }

            showSidebar.wrappedValue = false
            window.setContentSize(NSSize(width: 1680, height: 1000))
            workspace.perform(.previousTab)
            workspace.perform(.previousTab)
            workspace.perform(.focusPaneRight)
            for _ in 0..<3 {
                workspace.perform(.splitRight)
            }
            await capture(window, directory, "\(mode.rawValue)-panes-7-limit")

            while workspace.closeFocusedPane() {}
            showSidebar.wrappedValue = true
        }
    }

    private static func seedDocumentScene(_ controller: OutlinerController) throws -> String {
        let meta = FfiTxMeta(writer: .user, actor: "snapshot", session: nil, summary: "seed document scene", undoGroup: nil)
        if let existing = try controller.graph.getPageByTitle(title: documentSceneTitle) {
            return existing.id
        }
        _ = try controller.graph.startPage(title: documentSceneTitle, meta: meta)
        let page = try controller.graph.getPageByTitle(title: documentSceneTitle)
        guard let page else { throw CocoaError(.fileNoSuchFile) }
        _ = try controller.graph.setPageDocumentMode(pageId: page.id, documentMode: true, meta: meta)
        let empty = try controller.graph.readDocument(pageId: page.id)
        _ = try controller.graph.applyDocumentEdit(
            pageId: page.id,
            base: empty.paragraphs,
            edit: FfiDocumentEdit(start: 0, end: 0, replacement: "status:: draft\nsource:: [[Reading list]]\n\n" + documentSceneText + "\n\n```mermaid\n" + documentSceneDiagram + "\n```"),
            meta: meta,
            withPatch: false
        )
        controller.applyChanges()
        return page.id
    }

    private static func captureSyncSetup(_ setup: SyncSetupFlow, window: NSWindow, directory: URL, mode: ThemeMode) async {
        let invite = "pith-sync://join?server=https%3A%2F%2Fsync.example.com&graph=0190a1b2-c3d4-7e5f-8a9b-0c1d2e3f4a5b&key=ABCDEFGHIJKLMNOPQRSTUVWXYZ234567ABCDEFGHIJKLMNOPQRSQ"
        setup.startJoin(clipboard: invite)
        setup.password = "secret"
        await captureBottom(window, directory, "\(mode.rawValue)-9-sync-invite")
        setup.startManualJoin()
        setup.enterKey("ABCDEFGHIJKLMNOP")
        await captureBottom(window, directory, "\(mode.rawValue)-9-sync-manual")
        setup.startSetup()
        setup.server = "sync.example.com"
        setup.password = "secret"
        await captureBottom(window, directory, "\(mode.rawValue)-9-sync-server")
        setup.continueSetup()
        await captureBottom(window, directory, "\(mode.rawValue)-9-sync-key")
        setup.reset()
    }

    private static func captureBottom(_ window: NSWindow, _ directory: URL, _ name: String) async {
        try? await Task.sleep(nanoseconds: 300_000_000)
        scrollLongestToBottom(in: window)
        await capture(window, directory, name)
    }

    private static func scrollLongestToBottom(in window: NSWindow) {
        guard let root = window.contentView else { return }
        var scrollViews: [NSScrollView] = []
        var queue: [NSView] = [root]
        while let view = queue.popLast() {
            if let scroll = view as? NSScrollView {
                scrollViews.append(scroll)
            }
            queue.append(contentsOf: view.subviews)
        }
        guard let longest = scrollViews.max(by: {
            ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0)
        }), let document = longest.documentView else { return }
        let bottom = max(0, document.frame.height - longest.contentView.bounds.height)
        longest.contentView.scroll(to: NSPoint(x: 0, y: document.isFlipped ? bottom : 0))
        longest.reflectScrolledClipView(longest.contentView)
    }

    private static func capture(_ window: NSWindow, _ directory: URL, _ name: String) async {
        try? await Task.sleep(nanoseconds: 700_000_000)
        guard let image = CGWindowListCreateImage(
            .null,
            .optionIncludingWindow,
            CGWindowID(window.windowNumber),
            [.boundsIgnoreFraming, .bestResolution]
        ) else { return }
        let rep = NSBitmapImageRep(cgImage: image)
        try? rep.representation(using: .png, properties: [:])?.write(to: directory.appendingPathComponent("\(name).png"))
    }
}
