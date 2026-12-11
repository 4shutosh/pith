import AppKit
import PithMacCore
import SwiftUI

enum PaneMetrics {
    static let dividerGrip: CGFloat = 9
    static let tabHeight: CGFloat = 28
    static let tabInset: CGFloat = 12
    static let tabSpacing: CGFloat = 4
    static let tabCloseSize: CGFloat = 18
    static let tabCloseTrailing: CGFloat = 5
    static let stripInset: CGFloat = 8
    static let chromeButton: CGFloat = 28
    static let cornerButton: CGFloat = 24
    static let cornerHoverWidth: CGFloat = 124
    static let cornerHoverHeight: CGFloat = 44
    static let unfocusedVeil: Double = 0.38
    static let surfaceGap: CGFloat = 8
    static let surfaceRadius: CGFloat = 10
}

enum WorkspaceSpace {
    static let name = "pithWorkspace"
}

struct PaneScreen: View {
    @ObservedObject var controller: OutlinerController
    @ObservedObject var shortcuts: ShortcutStore
    @ObservedObject var settings: AppSettings
    let sync: SyncStateModel
    let bootstrap: AppBootstrap?
    @Binding var showSearch: Bool
    @Binding var themeMode: ThemeMode
    let width: CGFloat

    private func column(_ maximumWidth: CGFloat) -> EditorLayout {
        EditorLayout.compute(windowWidth: width, sidebarOpen: false, maximumWidth: maximumWidth)
    }

    var body: some View {
        if controller.listScreen == .picker {
            let directory = column(EditorLayout.maximumContentWidth)
            PanePickerView(
                controller: controller,
                search: controller.search,
                contentLeading: directory.leading,
                contentWidth: directory.width
            )
        } else if controller.listScreen == .allPages {
            let directory = column(EditorLayout.directoryWidth)
            PageListView(
                controller: controller,
                directory: controller.directory,
                showSearch: $showSearch,
                contentLeading: directory.leading,
                contentWidth: directory.width
            )
        } else if controller.listScreen == .shortcuts {
            let directory = column(EditorLayout.directoryWidth)
            ShortcutsView(
                shortcuts: shortcuts,
                contentLeading: directory.leading,
                contentWidth: directory.width
            )
        } else if controller.listScreen?.taskScope != nil {
            let directory = column(EditorLayout.boardWidth)
            TaskWorkspaceView(
                controller: controller,
                tasks: controller.tasks,
                tags: controller.tags,
                contentLeading: directory.leading,
                contentWidth: directory.width
            )
        } else if controller.listScreen?.filePath != nil {
            let layout = column(EditorLayout.maximumContentWidth)
            MarkdownFileView(
                controller: controller,
                model: controller.file,
                find: controller.find,
                paneWidth: width,
                contentLeading: layout.leading,
                contentWidth: layout.width
            )
        } else if controller.listScreen == .settings {
            let directory = column(EditorLayout.directoryWidth)
            SettingsView(
                controller: controller,
                sync: sync,
                settings: settings,
                bootstrap: bootstrap,
                themeMode: $themeMode,
                todayTitle: controller.todayTitle,
                contentLeading: directory.leading,
                contentWidth: directory.width
            )
        } else {
            let layout = column(EditorLayout.maximumContentWidth)
            OutlinerView(
                controller: controller,
                find: controller.find,
                contentLeading: layout.leading,
                contentWidth: layout.width
            )
        }
    }
}

struct WorkspaceView: View {
    @ObservedObject var workspace: Workspace
    let screen: (OutlinerController, CGFloat) -> PaneScreen

    var body: some View {
        GeometryReader { proxy in
            let half = PaneMetrics.surfaceGap / 2
            let bounds = CGRect(origin: .zero, size: proxy.size).insetBy(dx: -half, dy: -half)
            let tab = workspace.layout.activeTab
            let surfaces = PaneSurface.all(in: workspace.layout, bounds: bounds, inset: half)
            let dividers = tab.isMaximized ? [] : tab.layout.dividers(in: bounds)

            ZStack(alignment: .topLeading) {
                ForEach(surfaces) { surface in
                    let controller = workspace.controller(for: surface.id)
                    let isSplit = surface.isShown && tab.layout.paneIds.count > 1
                    PaneHost(
                        controller: controller,
                        gate: workspace.gate(for: surface.id),
                        isShown: surface.isShown,
                        isDimmed: surface.isDimmed,
                        isSplit: isSplit,
                        isMaximized: isSplit && tab.isMaximized,
                        onFocus: { if surface.isShown { workspace.focus(surface.id) } },
                        onDetach: { workspace.detachPane(surface.id) },
                        onToggleMaximize: { workspace.toggleMaximize(surface.id) },
                        onClose: { workspace.closePane(surface.id) },
                        content: screen(controller, surface.rect.width)
                    )
                    .frame(width: surface.rect.width, height: surface.rect.height)
                    .padding(.leading, surface.rect.minX)
                    .padding(.top, surface.rect.minY)
                    .opacity(surface.isShown ? 1 : 0)
                    .allowsHitTesting(surface.isShown)
                    .accessibilityHidden(!surface.isShown)
                }
                ForEach(dividers) { divider in
                    PaneDividerHandle(
                        divider: divider,
                        onMove: { workspace.moveDivider(divider, to: $0) },
                        onEqualize: { workspace.equalize(divider) }
                    )
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
            .coordinateSpace(name: WorkspaceSpace.name)
            .overlay(alignment: .topLeading) {
                if let direction = workspace.dockPreview {
                    let zone = PaneDropZone.rect(for: direction, in: CGRect(origin: .zero, size: proxy.size))
                    RoundedRectangle(cornerRadius: PaneMetrics.surfaceRadius, style: .continuous)
                        .fill(Theme.accent.opacity(0.14))
                        .overlay(
                            RoundedRectangle(cornerRadius: PaneMetrics.surfaceRadius, style: .continuous)
                                .strokeBorder(Theme.accent, lineWidth: 1.5)
                        )
                        .frame(width: zone.width, height: zone.height)
                        .padding(.leading, zone.minX)
                        .padding(.top, zone.minY)
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }
            }
            .onAppear {
                workspace.paneArea = bounds.size
                workspace.paneFrame = proxy.frame(in: .named(RootSpace.name))
            }
            .onChange(of: bounds.size) { workspace.paneArea = $0 }
            .onChange(of: proxy.frame(in: .named(RootSpace.name))) { workspace.paneFrame = $0 }
        }
        .overlay(alignment: .bottom) {
            if let notice = workspace.notice {
                WorkspaceNotice(text: notice)
                    .padding(.bottom, 24)
                    .transition(.opacity.combined(with: .scale(scale: 0.97)))
            }
        }
    }
}

struct PaneSurface: Identifiable, Equatable {
    let id: UUID
    let rect: CGRect
    let isShown: Bool
    let isDimmed: Bool

    static func all(in layout: WorkspaceLayout, bounds: CGRect, inset: CGFloat) -> [PaneSurface] {
        layout.tabs.enumerated().flatMap { index, tab -> [PaneSurface] in
            let isActive = index == layout.activeIndex
            let isSplit = tab.layout.paneIds.count > 1
            return tab.layout.frames(in: bounds).map { frame in
                let isFocused = frame.id == tab.focusedPane
                let rect = tab.isMaximized && isFocused ? bounds : frame.rect
                return PaneSurface(
                    id: frame.id,
                    rect: rect.insetBy(dx: inset, dy: inset),
                    isShown: isActive && (!tab.isMaximized || isFocused),
                    isDimmed: isSplit && !tab.isMaximized && !isFocused
                )
            }
        }
    }
}

private struct PaneHost: View {
    let controller: OutlinerController
    let gate: KeyScopeGate
    let isShown: Bool
    let isDimmed: Bool
    let isSplit: Bool
    let isMaximized: Bool
    let onFocus: () -> Void
    let onDetach: () -> Void
    let onToggleMaximize: () -> Void
    let onClose: () -> Void
    let content: PaneScreen

    var body: some View {
        let surface = RoundedRectangle(cornerRadius: PaneMetrics.surfaceRadius, style: .continuous)
        content
            .environment(\.keyScopeGate, gate)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.canvas)
            .overlay {
                Theme.sidebar
                    .opacity(isDimmed ? PaneMetrics.unfocusedVeil : 0)
                    .allowsHitTesting(false)
                    .animation(Motion.fast, value: isDimmed)
            }
            .overlay(alignment: .topTrailing) {
                if isSplit {
                    PaneCornerActions(
                        isMaximized: isMaximized,
                        onDetach: onDetach,
                        onToggleMaximize: onToggleMaximize,
                        onClose: onClose
                    )
                }
            }
            .clipShape(surface)
            .overlay(surface.strokeBorder(Theme.divider, lineWidth: 1).allowsHitTesting(false))
            .background(surface.fill(Theme.canvas).shadow(color: Theme.shadow.opacity(0.35), radius: 3, y: 1))
            .simultaneousGesture(TapGesture().onEnded { onFocus() })
            .onReceive(controller.$focusedBlockId) { if isShown, $0 != nil { onFocus() } }
            .onReceive(controller.$selectedBlockIds) { if isShown, !$0.isEmpty { onFocus() } }
            .onReceive(controller.$statusMenu) { if isShown, $0 != nil { onFocus() } }
            .onReceive(controller.$tagPickerBlockId) { if isShown, $0 != nil { onFocus() } }
            .onReceive(controller.document.editingBegan) { if isShown { onFocus() } }
            .onReceive(controller.file.interactionBegan) { if isShown { onFocus() } }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(isShown ? "Pane: \(Workspace.title(for: controller))" : "")
    }
}

private struct PaneCornerActions: View {
    let isMaximized: Bool
    let onDetach: () -> Void
    let onToggleMaximize: () -> Void
    let onClose: () -> Void
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 4) {
            PaneCornerButton(
                label: "Move pane to new tab",
                action: onDetach
            ) {
                DetachPaneIcon()
            }
            PaneCornerButton(
                label: isMaximized ? "Restore split" : "Maximize pane",
                action: onToggleMaximize
            ) {
                PaneExpandIcon(expanded: isMaximized)
            }
            PaneCornerButton(
                label: "Close pane",
                action: onClose
            ) {
                CloseIcon()
            }
        }
        .padding(2)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Theme.canvas.opacity(0.88))
        )
        .padding(.top, 8)
        .padding(.trailing, 8)
        .opacity(isHovered ? 1 : 0)
        .allowsHitTesting(isHovered)
        .animation(Motion.hover, value: isHovered)
        .frame(
            width: PaneMetrics.cornerHoverWidth,
            height: PaneMetrics.cornerHoverHeight,
            alignment: .topTrailing
        )
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
    }
}

private struct PaneCornerButton<Icon: View>: View {
    let label: String
    let action: () -> Void
    @ViewBuilder let icon: () -> Icon
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            icon()
                .foregroundColor(isHovered ? Theme.textPrimary : Theme.textTertiary)
                .frame(width: PaneMetrics.cornerButton, height: PaneMetrics.cornerButton)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(isHovered ? Theme.hover : Color.clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .cursor(.pointingHand)
        .onHover { isHovered = $0 }
        .help(label)
        .accessibilityLabel(label)
    }
}

private struct PaneDividerHandle: View {
    let divider: PaneDivider
    let onMove: (CGFloat) -> Void
    let onEqualize: () -> Void
    @State private var isHovered = false
    @State private var isDragging = false

    private var isColumn: Bool {
        divider.axis == .columns
    }

    var body: some View {
        let length = isColumn ? divider.splitRect.height : divider.splitRect.width
        let active = isHovered || isDragging
        ZStack {
            Rectangle()
                .fill(active ? Theme.bullet : Color.clear)
                .frame(width: isColumn ? 2 : length - 24, height: isColumn ? length - 24 : 2)
                .clipShape(Capsule())
        }
        .frame(
            width: isColumn ? PaneMetrics.dividerGrip : length,
            height: isColumn ? length : PaneMetrics.dividerGrip
        )
        .contentShape(Rectangle())
        .cursor(isColumn ? .resizeLeftRight : .resizeUpDown)
        .onHover { isHovered = $0 }
        .gesture(
            DragGesture(minimumDistance: 1, coordinateSpace: .named(WorkspaceSpace.name))
                .onChanged { value in
                    isDragging = true
                    onMove(isColumn ? value.location.x : value.location.y)
                }
                .onEnded { _ in isDragging = false }
        )
        .onTapGesture(count: 2, perform: onEqualize)
        .animation(Motion.hover, value: active)
        .padding(.leading, isColumn ? divider.position - PaneMetrics.dividerGrip / 2 : divider.splitRect.minX)
        .padding(.top, isColumn ? divider.splitRect.minY : divider.position - PaneMetrics.dividerGrip / 2)
        .accessibilityHidden(true)
    }
}

struct OpenElsewhereButtons: View {
    let noun: String
    let open: ((OpenPlacement) -> Void)?

    var body: some View {
        if let open {
            Button("\(noun) in New Tab") { open(.newTab) }
            Button("\(noun) in Split Right") { open(.split(.right)) }
            Divider()
        }
    }
}

private struct WorkspaceNotice: View {
    let text: String

    var body: some View {
        Text(text)
            .font(Typography.ui(TypeScale.meta))
            .foregroundColor(Theme.textPrimary)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 8).fill(Theme.elevated))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.elevatedBorder, lineWidth: 1))
            .shadow(color: Theme.shadow, radius: 12, y: 4)
            .accessibilityAddTraits(.updatesFrequently)
    }
}

struct WorkspaceTabStrip: View {
    @ObservedObject var workspace: Workspace
    @ObservedObject var shortcuts: ShortcutStore
    var showsPageActions: Bool = false
    var isPageActionsOpen: Bool = false
    var onTogglePageActions: (() -> Void)? = nil
    let onNewTab: () -> Void
    let onSplit: (PaneDirection) -> Void
    @State private var tabFrames: [UUID: CGRect] = [:]
    @State private var draggedTab: UUID?
    @State private var lockedTabWidth: CGFloat?
    @State private var hoveredTab: UUID?
    @State private var unlockTask: DispatchWorkItem?
    @State private var lastTabCount = 0

    private func handleTabHover(_ tab: UUID, inside: Bool) {
        if inside {
            unlockTask?.cancel()
            unlockTask = nil
            hoveredTab = tab
        } else if hoveredTab == tab {
            hoveredTab = nil
            guard lockedTabWidth != nil else { return }
            let task = DispatchWorkItem {
                guard hoveredTab == nil else { return }
                withAnimation(Motion.morph) { lockedTabWidth = nil }
            }
            unlockTask = task
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: task)
        }
    }

    private func dragged(_ tab: UUID, to location: CGPoint) {
        draggedTab = tab
        let tabs = workspace.layout.tabs
        guard let source = tabs.firstIndex(where: { $0.id == tab }) else { return }
        if location.y >= workspace.paneFrame.minY {
            let zone = source == workspace.layout.activeIndex ? nil : PaneDropZone.direction(at: location, in: workspace.paneFrame)
            if workspace.dockPreview != zone {
                withAnimation(Motion.fast) { workspace.dockPreview = zone }
            }
            return
        }
        if workspace.dockPreview != nil {
            withAnimation(Motion.fast) { workspace.dockPreview = nil }
        }
        let target = tabs.firstIndex { other in
            guard other.id != tab, let frame = tabFrames[other.id] else { return false }
            return location.x >= frame.minX && location.x <= frame.maxX
        }
        guard let target, let frame = tabFrames[tabs[target].id] else { return }
        let crossed = target > source ? location.x > frame.midX : location.x < frame.midX
        if crossed {
            workspace.moveTab(from: source, to: target)
        }
    }

    private func dropped(_ tab: UUID) {
        draggedTab = nil
        guard let direction = workspace.dockPreview else { return }
        workspace.dockPreview = nil
        if let index = workspace.layout.tabs.firstIndex(where: { $0.id == tab }) {
            workspace.dock(tabAt: index, toward: direction)
        }
    }

    private func splitMenu(selecting index: Int?) -> some View {
        ForEach([PaneDirection.right, .left, .down, .up], id: \.self) { direction in
            Button("Split \(direction.label)") {
                if let index {
                    workspace.selectTab(at: index)
                }
                onSplit(direction)
            }
        }
    }

    private func showsLeadingDivider(at index: Int, in tabs: [WorkspaceTab]) -> Bool {
        guard index > 0 else { return false }
        let active = workspace.layout.activeIndex
        if index == active || index - 1 == active { return false }
        let current = tabs[index].id
        let previous = tabs[index - 1].id
        if current == hoveredTab || previous == hoveredTab { return false }
        if current == draggedTab || previous == draggedTab { return false }
        return true
    }

    private func tabItems(tabWidth: CGFloat) -> some View {
        let tabs = workspace.layout.tabs
        return ForEach(Array(tabs.enumerated()), id: \.element.id) { index, tab in
            let dividerVisible = showsLeadingDivider(at: index, in: tabs)
            WorkspaceTabItem(
                controller: workspace.titleController(for: tab),
                tab: tab,
                width: tabWidth,
                isActive: index == workspace.layout.activeIndex,
                canClose: tabs.count > 1,
                hint: index < 9 ? "⌘\(index + 1)" : nil,
                isDragged: draggedTab == tab.id,
                onHover: { handleTabHover(tab.id, inside: $0) },
                onSelect: { workspace.selectTab(at: index) },
                onClose: {
                    if tabs.count > 2 {
                        lockedTabWidth = tabWidth
                    } else {
                        lockedTabWidth = nil
                    }
                    workspace.closeTab(at: index)
                },
                onCloseOthers: {
                    lockedTabWidth = nil
                    workspace.closeOtherTabs(keeping: index)
                },
                onUnsplit: tab.layout.paneIds.count > 1 ? {
                    lockedTabWidth = nil
                    workspace.unsplitTab(at: index)
                } : nil,
                onDrag: { dragged(tab.id, to: $0) },
                onDrop: { dropped(tab.id) },
                splitMenu: splitMenu(selecting: index)
            )
            .overlay(alignment: .leading) {
                if index > 0 {
                    Rectangle()
                        .fill(Theme.elevatedBorder)
                        .frame(width: 1, height: 14)
                        .offset(x: -(PaneMetrics.tabSpacing / 2 + 0.5))
                        .opacity(dividerVisible ? 1 : 0)
                        .allowsHitTesting(false)
                        .animation(Motion.hover, value: dividerVisible)
                }
            }
            .background(GeometryReader { proxy in
                Color.clear.preference(key: TabFramesKey.self, value: [tab.id: proxy.frame(in: .named(RootSpace.name))])
            })
            .id(tab.id)
            .transition(.opacity.combined(with: .scale(scale: 0.9, anchor: .leading)))
        }
    }

    private func scrollingTabs(tabWidth: CGFloat) -> some View {
        let active = workspace.layout.activeTab.id
        return ScrollViewReader { reader in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: PaneMetrics.tabSpacing) { tabItems(tabWidth: tabWidth) }
            }
            .onAppear { reader.scrollTo(active, anchor: .center) }
            .onChange(of: active) { next in
                withAnimation(Motion.morph) { reader.scrollTo(next, anchor: .center) }
            }
        }
    }

    var body: some View {
        let chromeCount: CGFloat = 2
            + (workspace.layout.activeTab.isMaximized ? 1 : 0)
            + (showsPageActions && onTogglePageActions != nil ? 1 : 0)
        let reserved = chromeCount * (PaneMetrics.chromeButton + PaneMetrics.tabSpacing) + PaneMetrics.stripInset
        let tabCount = workspace.layout.tabs.count
        GeometryReader { proxy in
            let scrolls = TabStripLayout.scrolls(
                tabCount: tabCount,
                width: proxy.size.width,
                spacing: PaneMetrics.tabSpacing,
                reserved: reserved
            )
            let tabWidth = TabStripLayout.tabWidth(
                tabCount: tabCount,
                width: proxy.size.width,
                spacing: PaneMetrics.tabSpacing,
                reserved: reserved,
                lockedWidth: lockedTabWidth
            )
            strip(scrolls: scrolls, tabWidth: tabWidth)
                .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .onChange(of: tabCount) { count in
            if count > lastTabCount || count <= 1 {
                unlockTask?.cancel()
                unlockTask = nil
                lockedTabWidth = nil
            }
            lastTabCount = count
        }
        .onAppear { lastTabCount = tabCount }
    }

    private func strip(scrolls: Bool, tabWidth: CGFloat) -> some View {
        let tabs = workspace.layout.tabs
        return HStack(spacing: PaneMetrics.tabSpacing) {
            if scrolls {
                scrollingTabs(tabWidth: tabWidth)
            } else {
                tabItems(tabWidth: tabWidth)
            }
            ChromeIconButton(label: hint("New tab", .newTab), action: onNewTab) {
                PlusIcon()
            }
            Spacer(minLength: 0)
            let activeTab = workspace.layout.activeTab
            let isSplit = activeTab.layout.paneIds.count > 1
            if activeTab.isMaximized {
                ChromeIconButton(label: hint("Restore split", .maximizePane)) {
                    workspace.perform(.maximizePane)
                } icon: {
                    PaneExpandIcon(expanded: true)
                        .foregroundColor(Theme.accent)
                }
            }
            if showsPageActions, let onTogglePageActions {
                ChromeIconButton(
                    label: "Page actions",
                    isActive: isPageActionsOpen,
                    action: onTogglePageActions
                ) {
                    MoreIcon()
                }
            }
            ChromeIconButton(label: "\(hint("Split right", .splitRight)) · ⌥-click to split down") {
                let direction: PaneDirection = NSEvent.modifierFlags.contains(.option) ? .down : .right
                onSplit(direction)
            } icon: {
                SplitIcon()
            }
            .contextMenu {
                splitMenu(selecting: nil)
                if isSplit {
                    Divider()
                    Button(AppAction.movePaneToTab.title) { workspace.perform(.movePaneToTab) }
                    Button(AppAction.unsplitTab.title) { workspace.perform(.unsplitTab) }
                    Button(activeTab.isMaximized ? "Restore Split" : AppAction.maximizePane.title) {
                        workspace.perform(.maximizePane)
                    }
                    Button(AppAction.closePane.title) { workspace.perform(.closePane) }
                }
            }
        }
        .padding(.trailing, PaneMetrics.stripInset)
        .animation(Motion.morph, value: tabs.map(\.id))
        .onPreferenceChange(TabFramesKey.self) { tabFrames = $0 }
    }

    private func hint(_ label: String, _ action: AppAction) -> String {
        shortcuts.combo(for: action).map { "\(label) (\($0.displayString))" } ?? label
    }
}

private struct TabFramesKey: PreferenceKey {
    static let defaultValue: [UUID: CGRect] = [:]

    static func reduce(value: inout [UUID: CGRect], nextValue: () -> [UUID: CGRect]) {
        value.merge(nextValue()) { $1 }
    }
}

private extension PaneDirection {
    var label: String {
        switch self {
        case .left: return "Left"
        case .right: return "Right"
        case .up: return "Up"
        case .down: return "Down"
        }
    }
}

private struct WorkspaceTabItem<SplitMenu: View>: View {
    @ObservedObject var controller: OutlinerController
    @ObservedObject private var settings = AppSettings.shared
    let tab: WorkspaceTab
    let width: CGFloat
    let isActive: Bool
    let canClose: Bool
    let hint: String?
    let isDragged: Bool
    let onHover: (Bool) -> Void
    let onSelect: () -> Void
    let onClose: () -> Void
    let onCloseOthers: () -> Void
    let onUnsplit: (() -> Void)?
    let onDrag: (CGPoint) -> Void
    let onDrop: () -> Void
    let splitMenu: SplitMenu
    @State private var isHovered = false

    private func label(_ title: String) -> some View {
        Text(title)
            .font(Typography.ui(TypeScale.ui, isActive ? .medium : .regular))
            .foregroundColor(isActive ? Theme.textStrong : (isHovered ? Theme.textPrimary : Theme.textSecondary))
            .lineLimit(1)
            .truncationMode(.tail)
    }

    private var fill: Color {
        isActive ? Theme.selected : (isHovered ? Theme.hover : Color.clear)
    }

    var body: some View {
        let title = Workspace.title(for: controller, dateFormat: settings.dateFormat)
        let showClose = canClose && (isHovered || isActive)
        let inlineClose = canClose && width >= TabStripLayout.closeSlotThreshold
        HStack(spacing: 4) {
            if tab.layout.paneIds.count > 1 {
                PaneMapIcon(layout: tab.layout, focused: tab.focusedPane, isMaximized: tab.isMaximized)
                    .foregroundColor(isActive ? Theme.textSecondary : Theme.textTertiary)
            }
            label(title)
                .frame(maxWidth: .infinity, alignment: .leading)
            if inlineClose {
                TabCloseButton(title: title, action: onClose)
                    .opacity(showClose ? 1 : 0)
                    .allowsHitTesting(showClose)
            }
        }
        .padding(.leading, PaneMetrics.tabInset)
        .padding(.trailing, inlineClose ? PaneMetrics.tabCloseTrailing : PaneMetrics.tabInset)
        .frame(width: width, height: PaneMetrics.tabHeight)
        .background(RoundedRectangle(cornerRadius: 7).fill(fill))
        .overlay(
            RoundedRectangle(cornerRadius: 7)
                .strokeBorder(isActive ? Theme.elevatedBorder : Color.clear, lineWidth: 1)
                .allowsHitTesting(false)
        )
        .overlay(alignment: .trailing) {
            if canClose && !inlineClose {
                HStack(spacing: 0) {
                    LinearGradient(colors: [fill.opacity(0), fill], startPoint: .leading, endPoint: .trailing)
                        .frame(width: 12)
                    TabCloseButton(title: title, action: onClose)
                        .padding(.trailing, PaneMetrics.tabCloseTrailing)
                        .frame(maxHeight: .infinity)
                        .background(fill)
                }
                .clipShape(UnevenRoundedRectangle(bottomTrailingRadius: 7, topTrailingRadius: 7))
                .opacity(showClose ? 1 : 0)
                .allowsHitTesting(showClose)
            }
        }
        .opacity(isDragged ? 0.55 : 1)
        .overlay {
            TabDragSurface(
                closeExclusionWidth: showClose ? PaneMetrics.tabCloseSize + PaneMetrics.tabCloseTrailing : 0,
                toolTip: hint.map { "\(title) (\($0))" } ?? title,
                onHover: { inside in
                    isHovered = inside
                    onHover(inside)
                },
                onSelect: onSelect,
                onDrag: onDrag,
                onDrop: onDrop
            )
        }
        .contentShape(Rectangle())
        .animation(Motion.hover, value: isHovered)
        .animation(Motion.fast, value: isDragged)
        .help(hint.map { "\(title) (\($0))" } ?? title)
        .contextMenu {
            splitMenu
            if let onUnsplit {
                Divider()
                Button("Unsplit into Tabs", action: onUnsplit)
            }
            if canClose {
                Divider()
                Button("Close Tab", action: onClose)
                Button("Close Other Tabs", action: onCloseOthers)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Tab: \(title)")
        .accessibilityAddTraits(isActive ? [.isButton, .isSelected] : .isButton)
    }
}

private struct TabDragSurface: NSViewRepresentable {
    let closeExclusionWidth: CGFloat
    let toolTip: String
    let onHover: (Bool) -> Void
    let onSelect: () -> Void
    let onDrag: (CGPoint) -> Void
    let onDrop: () -> Void

    func makeNSView(context: Context) -> TabDragNSView {
        let view = TabDragNSView()
        update(view)
        return view
    }

    func updateNSView(_ nsView: TabDragNSView, context: Context) {
        update(nsView)
    }

    private func update(_ view: TabDragNSView) {
        view.closeExclusionWidth = closeExclusionWidth
        view.toolTip = toolTip
        view.onHover = onHover
        view.onSelect = onSelect
        view.onDrag = onDrag
        view.onDrop = onDrop
    }
}

private final class TabDragNSView: NSControl {
    var closeExclusionWidth: CGFloat = 0
    var onHover: (Bool) -> Void = { _ in }
    var onSelect: () -> Void = {}
    var onDrag: (CGPoint) -> Void = { _ in }
    var onDrop: () -> Void = {}

    private var dragOrigin: NSPoint?
    private var didDrag = false
    private var tracking: NSTrackingArea?

    override var mouseDownCanMoveWindow: Bool { false }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking {
            removeTrackingArea(tracking)
        }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        tracking = area
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func mouseEntered(with event: NSEvent) {
        onHover(true)
    }

    override func mouseExited(with event: NSEvent) {
        onHover(false)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        guard bounds.contains(local) else { return nil }
        if closeExclusionWidth > 0, local.x >= bounds.width - closeExclusionWidth {
            return nil
        }
        return self
    }

    override func mouseDown(with event: NSEvent) {
        dragOrigin = event.locationInWindow
        didDrag = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let origin = dragOrigin, let window else { return }
        let current = event.locationInWindow
        if !didDrag {
            guard hypot(current.x - origin.x, current.y - origin.y) >= 6 else { return }
            didDrag = true
        }
        onDrag(rootLocation(for: current, in: window))
    }

    override func mouseUp(with event: NSEvent) {
        guard dragOrigin != nil else { return }
        let wasDragging = didDrag
        dragOrigin = nil
        didDrag = false
        if wasDragging {
            onDrop()
        } else {
            onSelect()
        }
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil {
            onHover(false)
            if didDrag {
                dragOrigin = nil
                didDrag = false
                onDrop()
            }
        }
    }

    private func rootLocation(for windowPoint: NSPoint, in window: NSWindow) -> CGPoint {
        guard let contentView = window.contentView else { return .zero }
        let point = contentView.convert(windowPoint, from: nil)
        let y = contentView.isFlipped ? point.y : contentView.bounds.height - point.y
        return CGPoint(x: point.x, y: y)
    }
}

private struct TabCloseButton: View {
    let title: String
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            CloseIcon()
                .foregroundColor(isHovered ? Theme.textPrimary : Theme.textTertiary)
                .frame(width: PaneMetrics.tabCloseSize, height: PaneMetrics.tabCloseSize)
                .background(RoundedRectangle(cornerRadius: 5).fill(isHovered ? Theme.elevatedBorder : Color.clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(PressButtonStyle())
        .cursor(.pointingHand)
        .onHover { isHovered = $0 }
        .animation(Motion.hover, value: isHovered)
        .help("Close tab")
        .accessibilityLabel("Close tab \(title)")
    }
}

private struct ChromeIconButton<Icon: View>: View {
    let label: String
    var isActive: Bool = false
    let action: () -> Void
    @ViewBuilder let icon: () -> Icon
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            icon()
                .foregroundColor(isActive ? Theme.textStrong : (isHovered ? Theme.textPrimary : Theme.textTertiary))
                .frame(width: PaneMetrics.chromeButton, height: PaneMetrics.chromeButton)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(isActive ? Theme.selected : (isHovered ? Theme.hover : Color.clear))
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(PressButtonStyle())
        .cursor(.pointingHand)
        .animation(Motion.hover, value: isHovered)
        .animation(Motion.hover, value: isActive)
        .help(label)
        .accessibilityLabel(label)
        .onHover { isHovered = $0 }
    }
}
