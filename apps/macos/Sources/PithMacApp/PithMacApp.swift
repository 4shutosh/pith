import AppKit
import Combine
import Foundation
import PithCore
import PithMacCore
import SwiftUI

struct ContentView: View {
    let controller: OutlinerController
    @ObservedObject var shortcuts: ShortcutStore
    @ObservedObject var settings: AppSettings = .shared
    let bootstrap: AppBootstrap?
    @ObservedObject var workspace: Workspace
    @Binding var showSearch: Bool
    @Binding var showSidebar: Bool
    @Binding var sidebarCompact: Bool
    @Binding var sidebarPeek: Bool
    @Binding var themeMode: ThemeMode
    var onNewWindow: (() -> Void)? = nil
    var onBecomeKey: (() -> Void)? = nil
    @StateObject private var keyRouter: KeyRouter
    private let monitorSystemEvents: Bool

    init(
        controller: OutlinerController,
        shortcuts: ShortcutStore,
        bootstrap: AppBootstrap? = nil,
        workspace: Workspace? = nil,
        showSearch: Binding<Bool>,
        showSidebar: Binding<Bool>,
        sidebarCompact: Binding<Bool>,
        sidebarPeek: Binding<Bool>,
        themeMode: Binding<ThemeMode>,
        onNewWindow: (() -> Void)? = nil,
        onBecomeKey: (() -> Void)? = nil,
        keyRouter: KeyRouter? = nil,
        monitorSystemEvents: Bool = true
    ) {
        self.controller = controller
        self.shortcuts = shortcuts
        self.bootstrap = bootstrap
        self._workspace = ObservedObject(wrappedValue: workspace ?? Workspace(primary: controller))
        self._showSearch = showSearch
        self._showSidebar = showSidebar
        self._sidebarCompact = sidebarCompact
        self._sidebarPeek = sidebarPeek
        self._themeMode = themeMode
        self.onNewWindow = onNewWindow
        self.onBecomeKey = onBecomeKey
        self._keyRouter = StateObject(wrappedValue: keyRouter ?? KeyRouter())
        self.monitorSystemEvents = monitorSystemEvents
    }

    var body: some View {
        ActiveWorkspaceView(
            controller: workspace.focusedController,
            shortcuts: shortcuts,
            settings: settings,
            bootstrap: bootstrap,
            workspace: workspace,
            showSearch: $showSearch,
            showSidebar: $showSidebar,
            sidebarCompact: $sidebarCompact,
            sidebarPeek: $sidebarPeek,
            themeMode: $themeMode,
            onNewWindow: onNewWindow,
            onBecomeKey: onBecomeKey,
            keyRouter: keyRouter,
            monitorSystemEvents: monitorSystemEvents
        )
    }
}

private struct ActiveWorkspaceView: View {
    @ObservedObject var controller: OutlinerController
    @ObservedObject var shortcuts: ShortcutStore
    @ObservedObject var settings: AppSettings
    let bootstrap: AppBootstrap?
    @ObservedObject var workspace: Workspace
    @Binding var showSearch: Bool
    @Binding var showSidebar: Bool
    @Binding var sidebarCompact: Bool
    @Binding var sidebarPeek: Bool
    @Binding var themeMode: ThemeMode
    let onNewWindow: (() -> Void)?
    let onBecomeKey: (() -> Void)?
    let keyRouter: KeyRouter
    let monitorSystemEvents: Bool
    @State private var isPeeking = false
    @State private var trafficLightCenterY: CGFloat = EditorLayout.chromeHeight / 2
    @State private var titleBarControlsLeading: CGFloat = 78
    @State private var peekZones: Set<SidebarPeek.Zone> = []
    @State private var focusBeforePalette: String?
    @State private var showPageActions = false
    private let timer = Timer.publish(every: 1.0, on: .main, in: .default).autoconnect()

    private static let sidebarWidth = EditorLayout.sidebarWidth
    private static let minimumTopBarHeight: CGFloat = EditorLayout.chromeHeight

    private func topBar(compact: Bool, docked: Bool, sidebarShown: Bool) -> some View {
        HStack(spacing: 2) {
            SidebarToggleButton(label: compact ? "Hover to show sidebar" : (showSidebar ? "Hide sidebar" : "Show sidebar")) {
                if SidebarPeek.clickPins(compact: compact) {
                    performer.perform(.toggleSidebar)
                }
            }
            .onHover { if compact { peek(.toggle, $0) } }
            ThemeToggleButton(mode: $themeMode)
            WorkspaceTabStrip(
                workspace: workspace,
                shortcuts: shortcuts,
                showsPageActions: controller.hasPageActions,
                isPageActionsOpen: showPageActions,
                onTogglePageActions: {
                    withAnimation(Motion.pop) { showPageActions.toggle() }
                },
                onNewTab: { performer.perform(.newTab) },
                onSplit: { performer.chooseSplit($0) }
            )
            .padding(.leading, tabStripGap(docked: docked))
        }
        .padding(.leading, titleBarControlsLeading)
        .frame(height: topBarHeight)
        .frame(maxWidth: .infinity)
        .background(
            WindowChromeArea(
                trafficLightCenterY: $trafficLightCenterY,
                controlsLeadingX: $titleBarControlsLeading,
                onWindow: { window in
                    keyRouter.targetWindow = window
                    if window.isKeyWindow {
                        onBecomeKey?()
                    }
                }
            )
        )
        .background {
            ZStack(alignment: .leading) {
                Theme.sidebar
                if compact && sidebarShown {
                    HStack(spacing: 0) {
                        Theme.sidebar
                            .frame(width: Self.sidebarWidth)
                        Theme.divider
                            .frame(width: 1)
                    }
                    .transition(.opacity)
                }
            }
        }
        .animation(Motion.drawer, value: docked)
        .animation(Motion.drawer, value: sidebarShown)
    }

    private func tabStripGap(docked: Bool) -> CGFloat {
        let controlsEnd = titleBarControlsLeading + 2 * 28 + 2 * 2
        let editorEdge = Self.sidebarWidth + 1
        return docked ? max(PaneMetrics.stripInset, editorEdge - controlsEnd) : PaneMetrics.stripInset
    }

    private func paneScreen(_ paneController: OutlinerController, width: CGFloat) -> PaneScreen {
        PaneScreen(
            controller: paneController,
            shortcuts: shortcuts,
            settings: settings,
            sync: workspace.primary.sync,
            bootstrap: bootstrap,
            showSearch: $showSearch,
            themeMode: $themeMode,
            width: width
        )
    }

    private var topBarHeight: CGFloat {
        max(Self.minimumTopBarHeight, (trafficLightCenterY * 2).rounded())
    }

    private func peek(_ zone: SidebarPeek.Zone, _ inside: Bool, sidebarVisible: Bool = true) {
        guard SidebarPeek.accepts(zone, inside: inside, sidebarVisible: sidebarVisible) else { return }
        if inside {
            peekZones.insert(zone)
            withAnimation(Motion.drawer) { isPeeking = true }
            return
        }
        peekZones.remove(zone)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            if peekZones.isEmpty {
                withAnimation(Motion.drawer) { isPeeking = false }
            }
        }
    }

    var body: some View {
        GeometryReader { proxy in
            let compact = !EditorLayout.sidebarDocks(windowWidth: proxy.size.width)
            let docked = showSidebar && !compact
            let sidebarShown = compact ? (isPeeking || sidebarPeek) : showSidebar
            let hasOverlay = showSearch || controller.tagPickerBlockId != nil || controller.statusMenu != nil || showPageActions

            ZStack(alignment: .top) {
            ZStack(alignment: .topLeading) {
                WorkspaceView(workspace: workspace) { paneController, paneWidth in
                    paneScreen(paneController, width: paneWidth)
                }
                .padding(.leading, docked ? Self.sidebarWidth + 1 : PaneMetrics.surfaceGap)
                .padding(.trailing, PaneMetrics.surfaceGap)
                .padding(.bottom, PaneMetrics.surfaceGap)
                .padding(.top, topBarHeight)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.sidebar)
                .accessibilityHidden(hasOverlay)

                if compact && sidebarPeek {
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture {
                            withAnimation(Motion.drawer) { sidebarPeek = false }
                        }
                        .accessibilityHidden(true)
                }


                HStack(spacing: 0) {
                    Sidebar(controller: controller, shortcuts: shortcuts, tags: controller.tags, sync: workspace.primary.sync, showSearch: $showSearch)
                        .padding(.top, topBarHeight)
                        .frame(width: Self.sidebarWidth)
                        .background(Theme.sidebar)
                    Rectangle()
                        .fill(compact ? Theme.divider : Color.clear)
                        .frame(width: 1)
                }
                .onHover { if compact { peek(.sidebar, $0, sidebarVisible: sidebarShown) } }
                .compositingGroup()
                .shadow(color: compact && sidebarShown ? Theme.shadow.opacity(0.45) : .clear, radius: 12, x: 3)
                .offset(x: sidebarShown ? 0 : -(Self.sidebarWidth + 1))
                .allowsHitTesting(sidebarShown)
                .accessibilityHidden(!sidebarShown || hasOverlay)

                if let blockId = controller.tagPickerBlockId {
                    ZStack(alignment: .top) {
                        Theme.sidebar.opacity(0.55)
                            .ignoresSafeArea()
                            .onTapGesture { controller.closeTagPicker() }
                            .accessibilityHidden(true)
                            .transition(.opacity)
                        TagPicker(
                            tags: controller.tags.tags,
                            current: controller.tagPickerTags,
                            onToggle: { controller.toggleTaskTag(blockId, $0) },
                            onDismiss: { controller.closeTagPicker() }
                        )
                        .padding(.top, PaletteLayout.top)
                        .transition(.scale(scale: 0.97).combined(with: .opacity))
                    }
                    .accessibilityAddTraits(.isModal)
                    .zIndex(9)
                }

                if let request = controller.statusMenu {
                    ZStack(alignment: .topLeading) {
                        Color.clear
                            .contentShape(Rectangle())
                            .onTapGesture { controller.closeStatusMenu() }
                            .accessibilityHidden(true)
                        let origin = MenuPlacement.origin(anchor: request.anchor, menu: TaskStatusMenu.size, container: proxy.size)
                        TaskStatusMenu(current: request.current, style: settings.taskMarkStyle) { state in
                            controller.pickStatus(state)
                        } onDismiss: {
                            controller.closeStatusMenu()
                        }
                        .padding(.leading, origin.x)
                        .padding(.top, origin.y)
                        .transition(.scale(scale: 0.97, anchor: .topLeading).combined(with: .opacity))
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .accessibilityAddTraits(.isModal)
                    .zIndex(11)
                }

                if showSearch {
                    ZStack(alignment: .top) {
                        Theme.sidebar.opacity(0.55)
                            .ignoresSafeArea()
                            .onTapGesture { dismissPalette(restoreFocus: true) }
                            .accessibilityHidden(true)
                            .transition(.opacity)

                        QuickSearchSheet(
                            controller: controller,
                            shortcuts: shortcuts,
                            search: controller.search,
                            isPresented: $showSearch,
                            layout: PaletteLayout(container: proxy.size),
                            onDismiss: { dismissPalette(restoreFocus: true) },
                            onCommand: { action in
                                focusBeforePalette = nil
                                performer.perform(action)
                            }
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.elevatedBorder, lineWidth: 1))
                        .shadow(color: Theme.shadow, radius: 28, y: 12)
                        .padding(.top, PaletteLayout.top)
                        .transition(.scale(scale: 0.97).combined(with: .opacity))
                    }
                    .accessibilityAddTraits(.isModal)
                    .zIndex(10)
                }
            }
            topBar(compact: compact, docked: docked, sidebarShown: sidebarShown)
                .accessibilityHidden(hasOverlay)

            if showPageActions && controller.hasPageActions {
                ZStack(alignment: .topTrailing) {
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture {
                            withAnimation(Motion.fast) { showPageActions = false }
                        }
                        .accessibilityHidden(true)
                    PageActionsMenu(
                        controller: controller,
                        unlinked: controller.unlinked,
                        shortcuts: shortcuts,
                        isSplit: workspace.layout.activeTab.layout.paneIds.count > 1,
                        pageTitle: Workspace.title(for: controller, dateFormat: settings.dateFormat),
                        onPerform: { action in performer.perform(action) },
                        onDismiss: {
                            withAnimation(Motion.fast) { showPageActions = false }
                        }
                    )
                    .padding(.top, topBarHeight + 4)
                    .padding(.trailing, PaneMetrics.stripInset + PaneMetrics.chromeButton + PaneMetrics.tabSpacing)
                    .transition(.scale(scale: 0.97, anchor: .topTrailing).combined(with: .opacity))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                .accessibilityAddTraits(.isModal)
                .zIndex(12)
            }
            }
            .overlay(alignment: .bottomTrailing) {
                TransferBanner(transfer: controller.transfer) {
                    controller.cancelTransfer()
                }
                .padding(16)
            }
            .animation(Motion.pop, value: showSearch)
            .animation(Motion.pop, value: controller.tagPickerBlockId)
            .animation(Motion.pop, value: controller.statusMenu)
            .animation(Motion.pop, value: showPageActions)
            .coordinateSpace(name: RootSpace.name)
            .onAppear { sidebarCompact = compact }
            .onChange(of: compact) { now in
                sidebarCompact = now
                isPeeking = false
                sidebarPeek = false
            }
            .onChange(of: controller.sidebarDestination) { _ in
                if sidebarPeek {
                    withAnimation(Motion.drawer) { sidebarPeek = false }
                }
            }
        }
        .keyScope(.global, whileEditingText: true) { handleGlobalKey($0) }
        .environmentObject(keyRouter)
        .background(Theme.sidebar)
        .ignoresSafeArea()
        .onAppear {
            if monitorSystemEvents {
                keyRouter.startMonitoring()
            }
        }
        .onDisappear {
            workspace.saveSession()
            flushDrafts()
            keyRouter.stopMonitoring()
        }
        .onChange(of: showSearch) { open in
            if open {
                focusBeforePalette = controller.focusedBlockId
                showPageActions = false
            }
        }
        .onChange(of: workspace.layout.focusedPane) { _ in
            showPageActions = false
        }
        .onChange(of: controller.selectedPageId) { _ in
            showPageActions = false
        }
        .onChange(of: controller.hasPageActions) { available in
            if !available { showPageActions = false }
        }
        .onReceive(timer) { _ in
            if keyRouter.targetWindow?.occlusionState.contains(.visible) ?? true {
                pollExternalChanges()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            pollExternalChanges()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { notification in
            guard let window = notification.object as? NSWindow, window === keyRouter.targetWindow else { return }
            onBecomeKey?()
        }
        .confirmationDialog(
            "Delete page “\(controller.pendingPageDelete?.title ?? "")”?",
            isPresented: Binding(
                get: { controller.pendingPageDelete != nil },
                set: { if !$0 { controller.pendingPageDelete = nil } }
            )
        ) {
            Button("Delete Page", role: .destructive) { controller.confirmPendingDelete() }
            Button("Cancel", role: .cancel) { controller.pendingPageDelete = nil }
        } message: {
            Text("You can undo this with ⌘Z.")
        }
        .confirmationDialog(
            "Restore deleted page “\(controller.pendingPageRestore?.title ?? "")”?",
            isPresented: Binding(
                get: { controller.pendingPageRestore != nil },
                set: { if !$0 { controller.pendingPageRestore = nil } }
            )
        ) {
            Button("Restore & Open") { controller.confirmPendingRestore() }
            Button("Cancel", role: .cancel) { controller.pendingPageRestore = nil }
        } message: {
            Text("Restores the page and its blocks. You can undo this with ⌘Z.")
        }
        .task {
            await DesignSnapshot.run(
                controller: controller,
                workspace: workspace,
                showSidebar: $showSidebar,
                themeMode: $themeMode,
                showSearch: $showSearch
            )
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willResignActiveNotification)) { _ in
            workspace.saveSession()
            flushDrafts()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
            workspace.saveSession()
            flushDrafts()
        }
    }

    private func pollExternalChanges() {
        workspace.pollExternalChanges()
    }

    private func flushDrafts() {
        workspace.flushDrafts()
    }

    private var performer: ActionPerformer {
        ActionPerformer(
            controller: controller,
            bootstrap: bootstrap,
            workspace: workspace,
            showSidebar: $showSidebar,
            sidebarCompact: $sidebarCompact,
            sidebarPeek: $sidebarPeek,
            themeMode: $themeMode,
            showSearch: $showSearch,
            onNewWindow: onNewWindow,
            onCloseWindow: { keyRouter.targetWindow?.performClose(nil) },
            onDismissPalette: { dismissPalette(restoreFocus: true) }
        )
    }

    private func handleGlobalKey(_ stroke: KeyStroke) -> Bool {
        if !showSearch, workspace.handleTabNumber(stroke) {
            return true
        }
        guard let action = shortcuts.action(matching: stroke, in: .global), controller.isAvailable(action) else {
            return false
        }
        performer.perform(action)
        return true
    }

    private func dismissPalette(restoreFocus: Bool) {
        let previous = focusBeforePalette
        focusBeforePalette = nil
        withAnimation(Motion.fast) {
            showSearch = false
        }
        if restoreFocus, let previous {
            DispatchQueue.main.async {
                controller.focusBlock(previous)
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    var reopenMainWindow: (() -> Void)?
    private var inbox = FileInbox()
    var openFiles: (([String]) -> Bool)? {
        didSet { deliverPendingFiles() }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        inbox.receive(urls.filter(\.isFileURL).map(\.path))
        deliverPendingFiles()
    }

    func deliverPendingFiles() {
        guard let openFiles else { return }
        let files = inbox.take()
        guard !files.isEmpty else { return }
        if !NSApp.windows.contains(where: { $0.isVisible && $0.canBecomeMain }) {
            reopenMainWindow?()
        }
        if !openFiles(files) {
            inbox.restore(files)
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        FlightRecorder.shared.note("app active")
    }

    func applicationDidResignActive(_ notification: Notification) {
        FlightRecorder.shared.note("app inactive")
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if ProcessInfo.processInfo.environment["PITH_SNAPSHOT"] == nil {
            FlightRecorder.shared.watchMainThread(
                writingTo: URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".pith/diagnostics", isDirectory: true)
            )
        }
        NSApp.setActivationPolicy(.regular)
        if #available(macOS 14.0, *) {
            NSApp.activate()
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            reopenMainWindow?()
        }
        return true
    }
}

@MainActor
final class WindowChromeState: ObservableObject {
    @Published var showSearch = false
    @Published var sidebarCompact = false
    @Published var sidebarPeek = false
}

@MainActor
final class AppBootstrap: ObservableObject {
    @Published var controller: OutlinerController?
    @Published private(set) var workspace: Workspace?
    private var workspaceChanges: AnyCancellable?
    private var primaryWindowId: UUID?
    private var secondaryWorkspaces: [UUID: Workspace] = [:]
    private weak var keyWorkspace: Workspace?
    private weak var keyChrome: WindowChromeState?
    private let fallbackChrome = WindowChromeState()
    @Published var controllerId: UUID = UUID()
    @Published var startupError: String?
    @Published var switchError: String?
    let treeStore: TreeStore
    private let sessionStore: WorkspaceSessionStore
    private var envOverridePath: String?
    private let autoStartSync: Bool
    private let credentialStoreFactory: () -> SyncCredentialStore

    var dbPath: String {
        envOverridePath ?? treeStore.activeTree.path
    }

    var activeTreeName: String {
        if let override = envOverridePath {
            return treeStore.tree(forPath: override)?.name ?? TreeStore.defaultName(forPath: override)
        }
        return treeStore.activeTree.name
    }

    var activeTreeId: UUID? {
        if let override = envOverridePath {
            return treeStore.tree(forPath: override)?.id
        }
        return treeStore.activeTree.id
    }

    init(
        treeStore: TreeStore? = nil,
        envOverridePath: String? = ProcessInfo.processInfo.environment["PITH_DB"],
        isSnapshot: Bool? = nil,
        sessionStore: WorkspaceSessionStore? = nil
    ) {
        Typography.registerBundledFonts()
        self.treeStore = treeStore ?? .shared
        self.sessionStore = sessionStore ?? .shared
        if let raw = envOverridePath?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
            self.envOverridePath = TreeStore.normalizePath(raw)
        } else {
            self.envOverridePath = nil
        }
        let snapshot = isSnapshot ?? (DesignSnapshot.outputDirectory != nil)
        self.autoStartSync = !snapshot
        self.credentialStoreFactory = {
            snapshot ? InMemoryCredentialStore() as SyncCredentialStore : KeychainCredentialStore()
        }
        openGraph()
    }

    func openGraph() {
        let path = dbPath
        do {
            let next = try buildController(at: path)
            replaceController(with: next, path: path)
            self.startupError = nil
            self.switchError = nil
        } catch {
            if controller == nil {
                self.startupError = error.localizedDescription
            } else {
                self.switchError = error.localizedDescription
            }
        }
    }

    @discardableResult
    func switchTree(_ id: UUID) -> Bool {
        guard let target = treeStore.trees.first(where: { $0.id == id }) else { return false }
        if controller != nil && dbPath == target.path {
            envOverridePath = nil
            treeStore.select(id)
            switchError = nil
            return true
        }
        controller?.flushDraft()
        do {
            let next = try buildController(at: target.path)
            replaceController(with: next, path: target.path)
            envOverridePath = nil
            treeStore.select(id)
            startupError = nil
            switchError = nil
            return true
        } catch {
            if controller == nil {
                startupError = error.localizedDescription
            } else {
                switchError = error.localizedDescription
            }
            return false
        }
    }

    @discardableResult
    func createTree(name: String? = nil, path: String) -> Bool {
        let normalized = TreeStore.normalizePath(path)
        if let existing = treeStore.tree(forPath: normalized) {
            return switchTree(existing.id)
        }
        controller?.flushDraft()
        do {
            let next = try buildController(at: normalized)
            replaceController(with: next, path: normalized)
            envOverridePath = nil
            treeStore.add(name: name, path: normalized, activate: true)
            startupError = nil
            switchError = nil
            return true
        } catch {
            if controller == nil {
                startupError = error.localizedDescription
            } else {
                switchError = error.localizedDescription
            }
            return false
        }
    }

    @discardableResult
    func openExistingTree(path: String) -> Bool {
        createTree(name: nil, path: path)
    }

    @discardableResult
    func removeTree(_ id: UUID) -> Bool {
        guard treeStore.canRemove(id) else { return false }
        if activeTreeId == id {
            guard let fallback = treeStore.trees.first(where: { $0.id != id }) else { return false }
            guard switchTree(fallback.id) else { return false }
        }
        guard let removed = treeStore.remove(id) else { return false }
        sessionStore.remove(forTreePath: removed.path)
        return true
    }

    private func buildController(at path: String) throws -> OutlinerController {
        let dir = (path as NSString).deletingLastPathComponent
        try FileManager.default.createDirectory(
            atPath: dir,
            withIntermediateDirectories: true
        )
        let graph = try PithGraph.open(path: path)
        return try OutlinerController(
            graph: graph,
            shortcuts: ShortcutStore.shared,
            worker: try GraphWorker(path: path),
            background: try GraphWorker(path: path, qos: .utility),
            dbPath: path,
            credentialStore: credentialStoreFactory(),
            autoStartSync: autoStartSync
        )
    }

    private func replaceController(with next: OutlinerController, path: String) {
        workspace?.saveSession()
        workspace?.flushDrafts()
        controller?.flushDraft()
        controller?.sync.stop()
        let nextWorkspace = Workspace(primary: next, sessionStore: sessionStore, treePath: path)
        nextWorkspace.onLocalWrite = { [weak self, weak nextWorkspace] in
            guard let self, let source = nextWorkspace else { return }
            self.broadcastToOtherWindows(from: source)
        }
        observeActiveWorkspace(nextWorkspace)
        for secondary in secondaryWorkspaces.values {
            secondary.flushDrafts()
        }
        secondaryWorkspaces.removeAll()
        primaryWindowId = nil
        workspace = nextWorkspace
        keyWorkspace = nextWorkspace
        controller = next
        controllerId = UUID()
    }

    private func observeActiveWorkspace(_ ws: Workspace?) {
        workspaceChanges = ws?.$layout
            .map { MenuShape(focusedPane: $0.focusedPane, tabs: $0.tabs.count, panes: $0.activeTab.layout.paneIds.count, isMaximized: $0.activeTab.isMaximized) }
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
    }

    var activeWorkspace: Workspace? {
        keyWorkspace ?? workspace
    }

    var activeChrome: WindowChromeState {
        keyChrome ?? fallbackChrome
    }

    func claimWorkspace(for windowId: UUID) -> Workspace? {
        if primaryWindowId == nil || primaryWindowId == windowId {
            primaryWindowId = windowId
            return workspace
        }
        if let existing = secondaryWorkspaces[windowId] {
            return existing
        }
        guard let primary = controller, let sibling = try? primary.makeSibling() else {
            return workspace
        }
        let created = Workspace(primary: sibling)
        created.onLocalWrite = { [weak self, weak created] in
            guard let self, let source = created else { return }
            self.broadcastToOtherWindows(from: source)
        }
        secondaryWorkspaces[windowId] = created
        return created
    }

    func releaseWindow(_ windowId: UUID) {
        if primaryWindowId == windowId {
            workspace?.saveSession()
            workspace?.flushDrafts()
            primaryWindowId = nil
            return
        }
        if let removed = secondaryWorkspaces.removeValue(forKey: windowId) {
            removed.flushDrafts()
            if keyWorkspace === removed {
                keyWorkspace = workspace
                keyChrome = nil
                observeActiveWorkspace(workspace)
                objectWillChange.send()
            }
        }
    }

    func activate(workspace active: Workspace, chrome: WindowChromeState? = nil) {
        let workspaceChanged = keyWorkspace !== active
        let chromeChanged = chrome != nil && keyChrome !== chrome
        guard workspaceChanged || chromeChanged else { return }
        keyWorkspace = active
        if let chrome {
            keyChrome = chrome
        }
        if workspaceChanged {
            observeActiveWorkspace(active)
        }
        objectWillChange.send()
    }

    private func broadcastToOtherWindows(from source: Workspace) {
        if let main = workspace, main !== source {
            main.receiveExternalChanges()
        }
        for other in secondaryWorkspaces.values where other !== source {
            other.receiveExternalChanges()
        }
    }
}

private struct MenuShape: Equatable {
    let focusedPane: UUID
    let tabs: Int
    let panes: Int
    let isMaximized: Bool
}

struct StartupErrorView: View {
    let dbPath: String
    let message: String
    let trees: [TreeEntry]
    let onRetry: () -> Void
    let onSwitchTree: (UUID) -> Void
    let onOpenTree: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Unable to open Pith tree")
                .font(Typography.ui(TypeScale.sectionTitle, .semibold))
                .foregroundStyle(Theme.textStrong)
                .accessibilityAddTraits(.isHeader)
            Text(message)
                .font(Typography.ui(TypeScale.listRow))
                .foregroundStyle(Theme.textBody)
                .fixedSize(horizontal: false, vertical: true)
            Text(TreeStore.displayPath(dbPath))
                .font(Typography.mono(TypeScale.code))
                .foregroundStyle(Theme.textSecondary)
                .textSelection(.enabled)
            HStack(spacing: 12) {
                Button("Retry", action: onRetry)
                    .buttonStyle(.borderedProminent)
                Button("Open Another Tree…", action: onOpenTree)
                    .buttonStyle(.bordered)
                Button("Reveal in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: dbPath)])
                }
                .buttonStyle(.bordered)
                Button("Quit") {
                    NSApp.terminate(nil)
                }
                .buttonStyle(.bordered)
            }
            let otherTrees = trees.filter { $0.path != TreeStore.normalizePath(dbPath) }
            if !otherTrees.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Switch to another tree")
                        .font(Typography.ui(TypeScale.meta, .medium))
                        .foregroundStyle(Theme.textTertiary)
                    ForEach(otherTrees) { tree in
                        Button(tree.name) {
                            onSwitchTree(tree.id)
                        }
                        .buttonStyle(.bordered)
                    }
                }
                .padding(.top, 4)
            }
        }
        .padding(32)
        .frame(maxWidth: 520, alignment: .leading)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.canvas)
    }
}

private struct WindowSceneView: View {
    @ObservedObject var bootstrap: AppBootstrap
    @ObservedObject var shortcuts: ShortcutStore
    let appDelegate: AppDelegate
    @Binding var themeMode: ThemeMode
    let onNewWindow: () -> Void
    @State private var windowId = UUID()
    @StateObject private var chrome = WindowChromeState()
    @AppStorage("pith.showSidebar", store: AppDefaults.store) private var showSidebar = true
    @State private var windowWorkspace: Workspace?

    var body: some View {
        let activeWorkspace = windowWorkspace ?? bootstrap.workspace
        Group {
            if let ws = activeWorkspace {
                ContentView(
                    controller: ws.focusedController,
                    shortcuts: shortcuts,
                    bootstrap: bootstrap,
                    workspace: ws,
                    showSearch: $chrome.showSearch,
                    showSidebar: $showSidebar,
                    sidebarCompact: $chrome.sidebarCompact,
                    sidebarPeek: $chrome.sidebarPeek,
                    themeMode: $themeMode,
                    onNewWindow: onNewWindow,
                    onBecomeKey: { bootstrap.activate(workspace: ws, chrome: chrome) }
                )
                .id(bootstrap.controllerId)
            } else {
                StartupErrorView(
                    dbPath: bootstrap.dbPath,
                    message: bootstrap.startupError ?? "Unknown error",
                    trees: bootstrap.treeStore.trees,
                    onRetry: { bootstrap.openGraph() },
                    onSwitchTree: { bootstrap.switchTree($0) },
                    onOpenTree: {
                        TreeFilePanels.pickExistingTree { path in
                            bootstrap.openExistingTree(path: path)
                        }
                    }
                )
            }
        }
        .frame(minWidth: EditorLayout.minimumWindowWidth, minHeight: EditorLayout.minimumWindowHeight)
        .preferredColorScheme(themeMode.colorScheme)
        .onAppear {
            windowWorkspace = bootstrap.claimWorkspace(for: windowId)
            if let ws = windowWorkspace {
                bootstrap.activate(workspace: ws, chrome: chrome)
            }
            appDelegate.reopenMainWindow = onNewWindow
            appDelegate.openFiles = { [weak bootstrap] paths in
                guard let workspace = bootstrap?.activeWorkspace else { return false }
                paths.forEach(workspace.openFile)
                return true
            }
            NSApp.appearance = themeMode.appearance
        }
        .onDisappear {
            bootstrap.releaseWindow(windowId)
            windowWorkspace = nil
        }
        .onChange(of: bootstrap.controllerId) { _ in
            windowWorkspace = bootstrap.claimWorkspace(for: windowId)
            if let ws = windowWorkspace {
                bootstrap.activate(workspace: ws, chrome: chrome)
            }
        }
        .onChange(of: themeMode) { NSApp.appearance = $0.appearance }
        .onChange(of: bootstrap.workspace == nil) { _ in appDelegate.deliverPendingFiles() }
    }
}

@main
struct PithMacApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @Environment(\.openWindow) private var openWindow
    @StateObject private var bootstrap = AppBootstrap()
    @ObservedObject private var shortcuts = ShortcutStore.shared
    @AppStorage("pith.showSidebar", store: AppDefaults.store) private var showSidebar = true
    @AppStorage("pith.theme", store: AppDefaults.store) private var themeMode: ThemeMode = .system

    var body: some Scene {
        WindowGroup("Pith", id: "main") {
            WindowSceneView(
                bootstrap: bootstrap,
                shortcuts: shortcuts,
                appDelegate: appDelegate,
                themeMode: $themeMode,
                onNewWindow: { openWindow(id: "main") }
            )
        }
        .windowStyle(.hiddenTitleBar)
        .commands {
            if let ws = bootstrap.activeWorkspace {
                let chrome = bootstrap.activeChrome
                AppCommands(
                    controller: ws.focusedController,
                    workspace: ws,
                    bootstrap: bootstrap,
                    treeStore: bootstrap.treeStore,
                    shortcuts: shortcuts,
                    showSearch: Binding(get: { chrome.showSearch }, set: { chrome.showSearch = $0 }),
                    showSidebar: $showSidebar,
                    sidebarCompact: Binding(get: { chrome.sidebarCompact }, set: { chrome.sidebarCompact = $0 }),
                    sidebarPeek: Binding(get: { chrome.sidebarPeek }, set: { chrome.sidebarPeek = $0 }),
                    themeMode: $themeMode,
                    onNewWindow: { openWindow(id: "main") }
                )
            }
        }
    }
}

struct AppCommands: Commands {
    let controller: OutlinerController
    let workspace: Workspace
    @ObservedObject var bootstrap: AppBootstrap
    @ObservedObject var treeStore: TreeStore
    @ObservedObject var shortcuts: ShortcutStore
    @Binding var showSearch: Bool
    @Binding var showSidebar: Bool
    @Binding var sidebarCompact: Bool
    @Binding var sidebarPeek: Bool
    @Binding var themeMode: ThemeMode
    let onNewWindow: () -> Void

    private var performer: ActionPerformer {
        ActionPerformer(
            controller: controller,
            bootstrap: bootstrap,
            workspace: workspace,
            showSidebar: $showSidebar,
            sidebarCompact: $sidebarCompact,
            sidebarPeek: $sidebarPeek,
            themeMode: $themeMode,
            showSearch: $showSearch,
            onNewWindow: onNewWindow,
            onCloseWindow: { NSApp.keyWindow?.performClose(nil) }
        )
    }

    static let placedActions: Set<AppAction> = [
        .newWindow, .newTab, .newPage, .closePane, .openSettings,
        .importLogseqGraph, .importMarkdown, .exportMarkdown,
        .newTree, .openTree,
    ]

    var body: some Commands {
        CommandGroup(replacing: .appSettings) {
            Button(AppAction.openSettings.title) { performer.perform(.openSettings) }
                .dynamicShortcut(.openSettings, in: shortcuts)
        }
        CommandGroup(replacing: .newItem) {
            Button(AppAction.newWindow.title) { performer.perform(.newWindow) }
                .dynamicShortcut(.newWindow, in: shortcuts)
            Button(AppAction.newTab.title) { performer.perform(.newTab) }
                .dynamicShortcut(.newTab, in: shortcuts)
            Button(AppAction.newPage.title) { performer.perform(.newPage) }
                .dynamicShortcut(.newPage, in: shortcuts)
        }
        CommandGroup(replacing: .saveItem) {
            Button(AppAction.closePane.title) { performer.perform(.closePane) }
                .dynamicShortcut(.closePane, in: shortcuts)
        }
        CommandGroup(replacing: .undoRedo) {
            Button("Undo") { controller.undo() }
                .keyboardShortcut("z", modifiers: .command)
            Button("Redo") { controller.redo() }
                .keyboardShortcut("z", modifiers: [.command, .shift])
        }
        CommandGroup(replacing: .importExport) {
            Button(AppAction.importLogseqGraph.title) { performer.perform(.importLogseqGraph) }
                .dynamicShortcut(.importLogseqGraph, in: shortcuts)
            Button(AppAction.importMarkdown.title) { performer.perform(.importMarkdown) }
                .dynamicShortcut(.importMarkdown, in: shortcuts)
            Button(AppAction.exportMarkdown.title) { performer.perform(.exportMarkdown) }
                .dynamicShortcut(.exportMarkdown, in: shortcuts)
        }
        CommandMenu("Trees") {
            ForEach(treeStore.trees) { tree in
                Button {
                    bootstrap.switchTree(tree.id)
                } label: {
                    if bootstrap.activeTreeId == tree.id {
                        Text("✓ \(tree.name)")
                    } else {
                        Text(tree.name)
                    }
                }
            }
            Divider()
            Button(AppAction.newTree.title) { performer.perform(.newTree) }
                .dynamicShortcut(.newTree, in: shortcuts)
            Button(AppAction.openTree.title) { performer.perform(.openTree) }
                .dynamicShortcut(.openTree, in: shortcuts)
        }
        CommandMenu("Page") {
            menuItems(for: .page)
        }
        CommandMenu("Navigate") {
            menuItems(for: .navigation)
        }
        CommandGroup(after: .sidebar) {
            Picker("Appearance", selection: $themeMode) {
                ForEach(ThemeMode.allCases, id: \.self) { mode in
                    Text(mode.label).tag(mode)
                }
            }
            menuItems(for: .window)
        }
    }

    @ViewBuilder
    private func menuItems(for category: ShortcutCategory) -> some View {
        ForEach(AppAction.allCases.filter { $0.category == category && $0.scope == .global && !Self.placedActions.contains($0) }) { action in
            Button(action.title) { performer.perform(action) }
                .dynamicShortcut(action, in: shortcuts)
        }
    }
}

extension View {
    @ViewBuilder
    func dynamicShortcut(_ action: AppAction, in store: ShortcutStore) -> some View {
        if let shortcut = store.combo(for: action)?.swiftUIShortcut {
            self.keyboardShortcut(shortcut)
        } else {
            self
        }
    }
}
