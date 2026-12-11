import AppKit
import Combine
import PithMacCore
import SwiftUI

@MainActor
final class Workspace: ObservableObject {
    @Published private(set) var layout: WorkspaceLayout {
        didSet {
            FlightRecorder.shared.note(
                "layout",
                "tabs=\(layout.tabs.count) active=\(layout.activeIndex) panes=\(layout.activeTab.layout.paneIds.count) maximized=\(layout.activeTab.isMaximized)"
            )
            if !isRestoring {
                refreshNewlyVisible(since: oldValue)
                saveSession()
            }
        }
    }
    @Published private(set) var notice: String?
    @Published var dockPreview: PaneDirection?
    let primary: OutlinerController
    var paneArea: CGSize = .zero
    var paneFrame: CGRect = .zero
    var onLocalWrite: (() -> Void)?

    private static let noRoomNotice = "No room to split here. Widen the window or close a pane."

    private var controllers: [UUID: OutlinerController]
    private var gates: [UUID: KeyScopeGate] = [:]
    private var controllerObservations: [ObjectIdentifier: AnyCancellable] = [:]
    private let sidebarStore: SidebarStore
    private let sessionStore: WorkspaceSessionStore?
    private let treePath: String?
    private var noticeTicket = 0
    private var isRouting = false
    private var isBroadcasting = false
    private var isRestoring = false
    private var saveScheduled = false
    private var lastSavedSession: WorkspaceSession?
    private var routedClick: Int?

    init(
        primary: OutlinerController,
        sidebarStore: SidebarStore? = nil,
        sessionStore: WorkspaceSessionStore? = nil,
        treePath: String? = nil
    ) {
        let pane = UUID()
        self.primary = primary
        self.controllers = [pane: primary]
        self.sidebarStore = sidebarStore ?? .shared
        self.sessionStore = sessionStore
        self.treePath = treePath
        self.layout = WorkspaceLayout(tab: UUID(), pane: pane)
        if !restoreSession() {
            connect(primary)
        }
    }

    var focusedController: OutlinerController {
        controller(for: layout.focusedPane)
    }

    func controller(for pane: UUID) -> OutlinerController {
        controllers[pane] ?? primary
    }

    func gate(for pane: UUID) -> KeyScopeGate {
        if let existing = gates[pane] {
            return existing
        }
        let created = KeyScopeGate { [weak self] in self?.layout.focusedPane == pane }
        gates[pane] = created
        return created
    }

    func titleController(for tab: WorkspaceTab) -> OutlinerController {
        let focused = controller(for: tab.focusedPane)
        guard focused.listScreen == .picker else { return focused }
        return tab.layout.paneIds.lazy.map { self.controller(for: $0) }.first { $0.listScreen != .picker } ?? focused
    }

    static func title(
        for controller: OutlinerController,
        dateFormat: JournalDateFormat? = nil
    ) -> String {
        switch controller.listScreen {
        case .allPages: return "All pages"
        case .shortcuts: return "Keyboard shortcuts"
        case .settings: return "Settings"
        case .picker: return "New split"
        case .tasks: return "Tasks"
        case let .file(path): return (path as NSString).lastPathComponent
        case nil:
            if controller.isJournalStream { return "Journals" }
            guard let raw = controller.pageTitle else { return "New page" }
            let format = dateFormat ?? AppSettings.shared.dateFormat
            return controller.isShowingJournal ? format.format(raw) : raw
        }
    }

    func isAvailable(_ action: AppAction) -> Bool {
        let tab = layout.activeTab
        switch action {
        case .newTab, .splitRight, .splitDown, .closePane:
            return true
        case .previousTab, .nextTab:
            return layout.tabs.count > 1
        case .maximizePane, .movePaneToTab, .unsplitTab:
            return tab.layout.paneIds.count > 1
        default:
            guard let direction = action.paneDirection, !tab.isMaximized else { return false }
            return tab.layout.neighbor(of: tab.focusedPane, toward: direction) != nil
        }
    }

    func perform(_ action: AppAction) {
        switch action {
        case .previousTab: moveFocus { $0.cycleTab(by: -1) }
        case .nextTab: moveFocus { $0.cycleTab(by: 1) }
        case .splitRight: split(toward: .right)
        case .splitDown: split(toward: .down)
        case .closePane: closeFocusedPane()
        case .maximizePane: layout.toggleMaximized()
        case .movePaneToTab: detachPane(layout.focusedPane)
        case .unsplitTab: unsplitTab(at: layout.activeIndex)
        default:
            if let direction = action.paneDirection {
                moveFocus { $0.focus(toward: direction) }
            }
        }
    }

    func handleTabNumber(_ stroke: KeyStroke) -> Bool {
        guard stroke.modifiers == .command, case let .character(digit) = stroke.key,
              let number = Int(digit), (1...9).contains(number), number <= layout.tabs.count,
              layout.tabs.count > 1 else { return false }
        selectTab(at: number - 1)
        return true
    }

    func splitChoosing(toward direction: PaneDirection) {
        guard canSplit(toward: direction) else { return }
        do {
            focusedController.flushDraft()
            let controller = try focusedController.makeSibling()
            connect(controller)
            controller.showPicker()
            controller.forgetHistory()
            place(controller, toward: direction, placingCaret: false)
        } catch {
            show(error.localizedDescription)
        }
    }

    private func pane(of controller: OutlinerController) -> UUID? {
        controllers.first { $0.value === controller }?.key
    }

    private func pickTab(_ index: Int, for controller: OutlinerController) {
        guard let pane = pane(of: controller) else { return }
        var refusal: PaneRefusal?
        var docked = false
        moveFocus(placingCaret: false) {
            let tabs = $0.tabs.count
            refusal = $0.dock(tabAt: index, replacing: pane, in: paneArea)
            docked = $0.tabs.count < tabs
        }
        if docked {
            release([pane])
        } else if refusal == .noRoom {
            show(Self.noRoomNotice)
        } else if refusal != nil {
            show("That tab has too many panes to fit here")
        }
    }

    private func dismissPicker(for controller: OutlinerController) {
        guard let pane = pane(of: controller), controller.listScreen == .picker else { return }
        focus(pane)
        if layout.focusedPane == pane {
            closeFocusedPane()
        }
    }

    func split(toward direction: PaneDirection) {
        guard canSplit(toward: direction),
              let controller = openController(showing: Self.request(showing: focusedController)) else { return }
        place(controller, toward: direction, placingCaret: true)
    }

    func open(_ request: OpenRequest, _ placement: OpenPlacement) {
        guard !isRouting else { return }
        if case let .tab(index) = request {
            if case let .split(direction) = placement {
                dock(tabAt: index, toward: direction)
            } else {
                selectTab(at: index)
            }
            return
        }
        if case let .split(direction) = placement, !canSplit(toward: direction) { return }
        guard let controller = openController(showing: request) else { return }
        switch placement {
        case .newTab:
            let pane = UUID()
            controllers[pane] = controller
            moveFocus(placingCaret: false) { $0.addTab(id: UUID(), pane: pane) }
        case let .split(direction):
            place(controller, toward: direction, placingCaret: false)
        }
    }

    func openFile(_ path: String) {
        let standardized = (path as NSString).standardizingPath
        let showing = { (pane: UUID) in self.controller(for: pane).listScreen == .file(standardized) }
        let panes = [layout.focusedPane] + layout.tabs.map(\.focusedPane) + layout.paneIds
        if let pane = panes.first(where: showing) {
            moveFocus { $0.focus(pane) }
            controller(for: pane).file.refreshIfChanged()
            return
        }
        open(.file(path: standardized, anchor: nil), .newTab)
    }

    func announce(_ message: String) {
        show(message)
    }

    @discardableResult
    func closeFocusedPane() -> Bool {
        guard !layout.isSinglePane else { return false }
        var closed: [UUID] = []
        moveFocus { closed = $0.closeFocusedPane() }
        release(closed)
        return true
    }

    @discardableResult
    func closePane(_ pane: UUID) -> Bool {
        guard layout.activeTab.layout.paneIds.contains(pane),
              layout.activeTab.layout.paneIds.count > 1 else { return false }
        var closed: [UUID] = []
        moveFocus {
            $0.focus(pane)
            closed = $0.closeFocusedPane()
        }
        release(closed)
        return true
    }

    func toggleMaximize(_ pane: UUID) {
        guard layout.activeTab.layout.paneIds.contains(pane),
              layout.activeTab.layout.paneIds.count > 1 else { return }
        if layout.focusedPane != pane {
            moveFocus(placingCaret: false) { $0.focus(pane) }
        }
        layout.toggleMaximized()
    }

    @discardableResult
    func detachPane(_ pane: UUID) -> Bool {
        var detached = false
        moveFocus(placingCaret: false) { detached = $0.detachPane(pane) }
        return detached
    }

    @discardableResult
    func unsplitTab(at index: Int) -> Bool {
        var unsplit = false
        moveFocus(placingCaret: false) { unsplit = $0.unsplitTab(at: index) }
        return unsplit
    }

    func receiveExternalChanges() {
        catchUp(visibleControllers)
    }

    func closeTab(at index: Int) {
        var closed: [UUID] = []
        moveFocus { closed = $0.closeTab(at: index) }
        release(closed)
    }

    var otherTabs: [PaletteTab] {
        layout.tabs.enumerated().compactMap { index, tab in
            index == layout.activeIndex ? nil : PaletteTab(
                index: index,
                title: Self.title(for: controller(for: tab.focusedPane)),
                paneCount: tab.layout.paneIds.count
            )
        }
    }

    func closeOtherTabs(keeping index: Int) {
        var closed: [UUID] = []
        moveFocus { closed = $0.closeOtherTabs(keeping: index) }
        release(closed)
    }

    func moveTab(from source: Int, to destination: Int) {
        layout.moveTab(from: source, to: destination)
    }

    func dock(tabAt index: Int, toward direction: PaneDirection) {
        var refusal: PaneRefusal?
        moveFocus(placingCaret: false) { refusal = $0.dock(tabAt: index, toward: direction, in: paneArea) }
        switch refusal {
        case .gridLimit:
            show(direction.axis == .columns ? "Four panes across is the limit" : "Four panes down is the limit")
        case .noRoom:
            show(Self.noRoomNotice)
        case nil:
            break
        }
    }

    func selectTab(at index: Int) {
        moveFocus { $0.selectTab(at: index) }
    }

    func focus(_ pane: UUID) {
        guard pane != layout.focusedPane, layout.paneIds.contains(pane) else { return }
        if let routedClick, NSApp?.currentEvent?.eventNumber == routedClick { return }
        moveFocus(placingCaret: false) { $0.focus(pane) }
    }

    func moveDivider(_ divider: PaneDivider, to position: CGFloat) {
        layout.moveDivider(divider, to: position)
    }

    func equalize(_ divider: PaneDivider) {
        layout.equalize(divider)
    }

    func pollExternalChanges() {
        for controller in visibleControllers {
            controller.pollExternalChanges()
        }
    }

    func flushDrafts() {
        for controller in liveControllers {
            controller.flushDraft()
        }
    }

    func saveSession() {
        guard !isRestoring, let sessionStore, let treePath else { return }
        saveScheduled = false
        let snapshot = WorkspaceSession.capture(layout: layout) { pane in
            let controller = self.controller(for: pane)
            return SavedPaneTarget.from(
                listScreen: controller.listScreen,
                isJournalStream: controller.isJournalStream,
                selectedPageId: controller.selectedPageId,
                zoomedBlockId: controller.zoomedBlockId,
                pendingPage: controller.pendingPage
            )
        }
        guard snapshot != lastSavedSession else { return }
        lastSavedSession = snapshot
        sessionStore.save(snapshot, forTreePath: treePath)
    }

    private func scheduleSaveSession() {
        guard !isRestoring, !saveScheduled, sessionStore != nil, treePath != nil else { return }
        saveScheduled = true
        DispatchQueue.main.async { [weak self] in
            self?.saveSession()
        }
    }

    private func restoreSession() -> Bool {
        guard let sessionStore, let treePath, let stored = sessionStore.load(forTreePath: treePath) else {
            return false
        }
        guard let resolved = stored.resolved(validate: validate),
              let restoredLayout = resolved.workspaceLayout else {
            return false
        }
        let targets = resolved.paneTargets
        let primaryPane = restoredLayout.focusedPane
        var restoredControllers: [UUID: OutlinerController] = [:]
        isRestoring = true
        defer { isRestoring = false }

        for paneId in restoredLayout.paneIds {
            guard let target = targets[paneId] else { return false }
            let controller: OutlinerController
            if paneId == primaryPane {
                controller = primary
            } else {
                guard let sibling = try? primary.makeSibling() else { return false }
                controller = sibling
            }
            apply(target, to: controller)
            controller.forgetHistory()
            restoredControllers[paneId] = controller
        }

        controllers = restoredControllers
        layout = restoredLayout
        for controller in restoredControllers.values {
            connect(controller)
        }
        lastSavedSession = resolved
        if resolved != stored {
            sessionStore.save(resolved, forTreePath: treePath)
        }
        return true
    }

    private func validate(_ target: SavedPaneTarget) -> SavedPaneTarget? {
        switch target {
        case .journals, .allPages, .shortcuts, .settings, .tasksOpen, .pendingJournal:
            return target
        case let .page(id, zoomed):
            guard primary.library[id] != nil else { return nil }
            if let zoomed {
                if let row = try? primary.graph.blockRow(blockId: zoomed) {
                    return .page(id: row.pageId, zoomedBlockId: zoomed)
                }
                return .page(id: id, zoomedBlockId: nil)
            }
            return .page(id: id, zoomedBlockId: nil)
        case let .tasksTag(tagId):
            return primary.library[tagId]?.tracked == true ? target : nil
        case let .file(path):
            let standardized = (path as NSString).standardizingPath
            return FileManager.default.fileExists(atPath: standardized) ? .file(standardized) : nil
        }
    }

    private func apply(_ target: SavedPaneTarget, to controller: OutlinerController) {
        switch target {
        case .journals:
            break
        case let .page(id, zoomed):
            controller.selectPage(id)
            if let zoomed {
                controller.zoom(into: zoomed)
            }
        case let .pendingJournal(date):
            controller.openJournal(date: date)
        case .allPages:
            controller.showAllPages()
        case .shortcuts:
            controller.showShortcuts()
        case .settings:
            controller.showSettings()
        case .tasksOpen:
            controller.showTasks(.open)
        case let .tasksTag(tagId):
            controller.showTasks(.tag(tagId))
        case let .file(path):
            controller.openFile(path: path)
        }
    }

    private var visibleControllers: [OutlinerController] {
        Self.visiblePanes(in: layout).compactMap { controllers[$0] }
    }

    private static func visiblePanes(in layout: WorkspaceLayout) -> [UUID] {
        let tab = layout.activeTab
        return tab.isMaximized ? [tab.focusedPane] : tab.layout.paneIds
    }

    private func refreshNewlyVisible(since previous: WorkspaceLayout) {
        let before = Set(Self.visiblePanes(in: previous))
        let revealed = Self.visiblePanes(in: layout).filter { !before.contains($0) }
        guard !revealed.isEmpty else { return }
        catchUp(revealed.compactMap { controllers[$0] })
    }

    private func catchUp(_ stale: [OutlinerController]) {
        guard !isBroadcasting else { return }
        isBroadcasting = true
        defer { isBroadcasting = false }
        for controller in stale {
            controller.applyChanges(fromRemote: true)
        }
    }

    private var liveControllers: [OutlinerController] {
        var seen = Set<ObjectIdentifier>()
        return ([primary] + controllers.values).filter { seen.insert(ObjectIdentifier($0)).inserted }
    }

    private static func request(showing controller: OutlinerController) -> OpenRequest? {
        if let screen = controller.listScreen {
            return .screen(screen)
        }
        if case let .journal(date) = controller.pendingPage {
            return .journal(date)
        }
        guard !controller.isJournalStream, let page = controller.selectedPageId else { return nil }
        return controller.zoomedBlockId.map(OpenRequest.zoom) ?? .page(page)
    }

    private func connect(_ controller: OutlinerController) {
        controller.openElsewhere = { [weak self] request, placement in
            self?.open(request, placement)
        }
        controller.openInterceptor = { [weak self] request in
            guard let self, !self.isRouting, let placement = Self.clickPlacement() else { return false }
            self.routedClick = NSApp.currentEvent?.eventNumber
            self.open(request, placement)
            return true
        }
        controller.paneActionAvailable = { [weak self] action in
            self?.isAvailable(action) ?? false
        }
        controller.pickerTabs = { [weak self] in self?.otherTabs ?? [] }
        controller.pickerChanged = { [weak self] in self?.objectWillChange.send() }
        controller.pickTab = { [weak self, weak controller] index in
            guard let self, let controller else { return }
            self.pickTab(index, for: controller)
        }
        controller.dismissPicker = { [weak self, weak controller] in
            guard let self, let controller else { return }
            self.dismissPicker(for: controller)
        }
        controller.onChangesApplied = { [weak self, weak controller] fromRemote in
            self?.broadcastChanges(from: controller, fromRemote: fromRemote)
        }
        controller.onFileOpened = { [weak self] path in
            guard let self, !self.isRestoring else { return }
            self.sidebarStore.recordOpenedFile(path)
        }
        if sessionStore != nil, treePath != nil {
            controllerObservations[ObjectIdentifier(controller)] = Publishers.CombineLatest(
                Publishers.CombineLatest4(
                    controller.$listScreen,
                    controller.$isJournalStream,
                    controller.$selectedPageId,
                    controller.$zoomedBlockId
                ),
                controller.$pendingPage
            )
            .map { group, pending in
                SavedPaneTarget.from(
                    listScreen: group.0,
                    isJournalStream: group.1,
                    selectedPageId: group.2,
                    zoomedBlockId: group.3,
                    pendingPage: pending
                )
            }
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] _ in
                self?.scheduleSaveSession()
            }
        }
    }

    private func broadcastChanges(from source: OutlinerController?, fromRemote: Bool) {
        guard !isBroadcasting else { return }
        isBroadcasting = true
        defer { isBroadcasting = false }
        for controller in visibleControllers where controller !== source {
            controller.applyChanges(fromRemote: fromRemote)
        }
        if !fromRemote {
            onLocalWrite?()
        }
    }

    private static func clickPlacement() -> OpenPlacement? {
        guard let event = NSApp?.currentEvent, event.type == .leftMouseUp || event.type == .leftMouseDown else {
            return nil
        }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard flags.contains(.command), !flags.contains(.shift), !flags.contains(.control) else { return nil }
        return flags.contains(.option) ? .split(.right) : .newTab
    }

    func canSplit(toward direction: PaneDirection) -> Bool {
        var probe = layout
        switch probe.split(toward: direction, adding: UUID(), in: paneArea) {
        case nil:
            return true
        case .gridLimit:
            show(direction.axis == .columns ? "Four panes across is the limit" : "Four panes down is the limit")
            return false
        case .noRoom:
            show(Self.noRoomNotice)
            return false
        }
    }

    private func place(_ controller: OutlinerController, toward direction: PaneDirection, placingCaret: Bool) {
        let pane = UUID()
        var refusal: PaneRefusal?
        controllers[pane] = controller
        moveFocus(placingCaret: placingCaret) { refusal = $0.split(toward: direction, adding: pane, in: paneArea) }
        if refusal != nil {
            release([pane])
            show(Self.noRoomNotice)
        }
    }

    private func moveFocus(placingCaret: Bool = true, _ change: (inout WorkspaceLayout) -> Void) {
        let before = layout.focusedPane
        let wasEditing = controllers[before].map { $0.focusedBlockId != nil || $0.document.isEditing } ?? false
        var next = layout
        change(&next)
        guard next != layout else { return }
        let after = next.focusedPane
        if after != before, let leaving = controllers[before] {
            leaving.flushDraft()
            leaving.blurFocus()
        }
        layout = next
        guard after != before else { return }
        let entering = controller(for: after)
        if placingCaret, wasEditing, entering.listScreen == nil {
            entering.focusEditor()
        }
    }

    private func openController(showing request: OpenRequest?) -> OutlinerController? {
        do {
            focusedController.flushDraft()
            let controller = try focusedController.makeSibling()
            connect(controller)
            isRouting = true
            defer { isRouting = false }
            switch request {
            case let .page(id): controller.selectPage(id)
            case .journals: controller.openTodayJournal()
            case let .journal(date): controller.openJournal(date: date)
            case let .pageTitled(title): controller.openPageByTitle(title)
            case let .block(id): controller.openBlock(id: id)
            case let .zoom(id):
                controller.openBlock(id: id)
                controller.zoom(into: id)
            case .screen(.allPages): controller.showAllPages()
            case .screen(.shortcuts): controller.showShortcuts()
            case .screen(.settings): controller.showSettings()
            case let .screen(.tasks(scope)): controller.showTasks(scope)
            case .screen(.picker): controller.showPicker()
            case let .screen(.file(path)): controller.openFile(path: path)
            case let .file(path, anchor): controller.openFile(path: path, anchor: anchor)
            case .tab, nil:
                break
            }
            controller.forgetHistory()
            return controller
        } catch {
            show(error.localizedDescription)
            return nil
        }
    }

    private func release(_ panes: [UUID]) {
        for pane in panes {
            if let controller = controllers.removeValue(forKey: pane) {
                controllerObservations.removeValue(forKey: ObjectIdentifier(controller))
            }
            gates[pane] = nil
        }
    }

    private func show(_ message: String) {
        noticeTicket += 1
        let ticket = noticeTicket
        withAnimation(Motion.pop) { notice = message }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.4) { [weak self] in
            guard let self, self.noticeTicket == ticket else { return }
            withAnimation(Motion.fast) { self.notice = nil }
        }
    }
}
