import AppKit
import PithMacCore
import SwiftUI

enum PaneMetrics {
    static let dividerGrip: CGFloat = 9
    static let tabHeight: CGFloat = 28
    static let tabMinimumWidth = TabStripLayout.minimumTabWidth
    static let tabTitleMaximumWidth: CGFloat = 148
    static let tabInset: CGFloat = 12
    static let tabSpacing: CGFloat = 4
    static let tabCloseSize: CGFloat = 18
    static let stripInset: CGFloat = 8
    static let chromeButton: CGFloat = 28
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
                    PaneHost(
                        controller: controller,
                        gate: workspace.gate(for: surface.id),
                        isShown: surface.isShown,
                        isDimmed: surface.isDimmed,
                        onFocus: { if surface.isShown { workspace.focus(surface.id) } },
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
    let onFocus: () -> Void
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
            .clipShape(surface)
            .overlay(surface.strokeBorder(Theme.divider, lineWidth: 1).allowsHitTesting(false))
            .background(surface.fill(Theme.canvas).shadow(color: Theme.shadow.opacity(0.35), radius: 3, y: 1))
            .simultaneousGesture(TapGesture().onEnded { onFocus() })
            .onReceive(controller.$focusedBlockId) { if isShown, $0 != nil { onFocus() } }
            .onReceive(controller.$selectedBlockIds) { if isShown, !$0.isEmpty { onFocus() } }
            .onReceive(controller.$statusMenu) { if isShown, $0 != nil { onFocus() } }
            .onReceive(controller.$tagPickerBlockId) { if isShown, $0 != nil { onFocus() } }
            .onReceive(controller.document.editingBegan) { if isShown { onFocus() } }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(isShown ? "Pane: \(Workspace.title(for: controller))" : "")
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
    let onNewTab: () -> Void
    let onSplit: (PaneDirection) -> Void
    @State private var tabFrames: [UUID: CGRect] = [:]
    @State private var draggedTab: UUID?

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

    private var tabItems: some View {
        let tabs = workspace.layout.tabs
        return ForEach(Array(tabs.enumerated()), id: \.element.id) { index, tab in
            WorkspaceTabItem(
                controller: workspace.titleController(for: tab),
                tab: tab,
                isActive: index == workspace.layout.activeIndex,
                canClose: tabs.count > 1,
                hint: index < 9 ? "⌘\(index + 1)" : nil,
                isDragged: draggedTab == tab.id,
                onSelect: { workspace.selectTab(at: index) },
                onClose: { workspace.closeTab(at: index) },
                onCloseOthers: { workspace.closeOtherTabs(keeping: index) },
                onDrag: { dragged(tab.id, to: $0) },
                onDrop: { dropped(tab.id) },
                splitMenu: splitMenu(selecting: index)
            )
            .background(GeometryReader { proxy in
                Color.clear.preference(key: TabFramesKey.self, value: [tab.id: proxy.frame(in: .named(RootSpace.name))])
            })
            .id(tab.id)
            .transition(.opacity.combined(with: .scale(scale: 0.9, anchor: .leading)))
        }
    }

    private var scrollingTabs: some View {
        let active = workspace.layout.activeTab.id
        return ScrollViewReader { reader in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: PaneMetrics.tabSpacing) { tabItems }
            }
            .onAppear { reader.scrollTo(active, anchor: .center) }
            .onChange(of: active) { next in
                withAnimation(Motion.morph) { reader.scrollTo(next, anchor: .center) }
            }
        }
    }

    var body: some View {
        GeometryReader { proxy in
            strip(scrolls: TabStripLayout.scrolls(
                tabCount: workspace.layout.tabs.count,
                width: proxy.size.width,
                spacing: PaneMetrics.tabSpacing,
                reserved: 2 * (PaneMetrics.chromeButton + PaneMetrics.tabSpacing) + PaneMetrics.stripInset
            ))
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
    }

    private func strip(scrolls: Bool) -> some View {
        let tabs = workspace.layout.tabs
        return HStack(spacing: PaneMetrics.tabSpacing) {
            if scrolls {
                scrollingTabs
            } else {
                tabItems
            }
            ChromeIconButton(label: hint("New tab", .newTab), action: onNewTab) {
                PlusIcon()
            }
            Spacer(minLength: 0)
            ChromeIconButton(label: hint("Split right", .splitRight)) {
                onSplit(.right)
            } icon: {
                SplitIcon()
            }
            .contextMenu {
                splitMenu(selecting: nil)
                Divider()
                Button(AppAction.maximizePane.title) { workspace.perform(.maximizePane) }
                Button(AppAction.closePane.title) { workspace.perform(.closePane) }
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
    let tab: WorkspaceTab
    let isActive: Bool
    let canClose: Bool
    let hint: String?
    let isDragged: Bool
    let onSelect: () -> Void
    let onClose: () -> Void
    let onCloseOthers: () -> Void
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
        let title = Workspace.title(for: controller)
        HStack(spacing: 6) {
            if tab.layout.paneIds.count > 1 {
                PaneMapIcon(layout: tab.layout, focused: tab.focusedPane, isMaximized: tab.isMaximized)
                    .foregroundColor(isActive ? Theme.textSecondary : Theme.textTertiary)
            }
            ViewThatFits(in: .horizontal) {
                label(title)
                    .frame(maxWidth: PaneMetrics.tabTitleMaximumWidth)
                    .fixedSize(horizontal: true, vertical: false)
                label(title)
            }
        }
        .padding(.leading, PaneMetrics.tabInset)
        .padding(.trailing, PaneMetrics.tabInset)
        .frame(minWidth: PaneMetrics.tabMinimumWidth)
        .frame(height: PaneMetrics.tabHeight)
        .layoutPriority(isActive ? 1 : 0)
        .background(RoundedRectangle(cornerRadius: 7).fill(fill))
        .overlay(alignment: .trailing) {
            if canClose {
                HStack(spacing: 0) {
                    LinearGradient(colors: [fill.opacity(0), fill], startPoint: .leading, endPoint: .trailing)
                        .frame(width: 12)
                    TabCloseButton(title: title, action: onClose)
                        .padding(.trailing, 5)
                        .frame(maxHeight: .infinity)
                        .background(fill)
                }
                .clipShape(UnevenRoundedRectangle(bottomTrailingRadius: 7, topTrailingRadius: 7))
                .opacity(isHovered ? 1 : 0)
                .allowsHitTesting(isHovered)
            }
        }
        .opacity(isDragged ? 0.55 : 1)
        .contentShape(Rectangle())
        .onTapGesture(perform: onSelect)
        .gesture(
            DragGesture(minimumDistance: 8, coordinateSpace: .named(RootSpace.name))
                .onChanged { onDrag($0.location) }
                .onEnded { _ in onDrop() }
        )
        .cursor(.pointingHand)
        .onHover { isHovered = $0 }
        .animation(Motion.hover, value: isHovered)
        .animation(Motion.fast, value: isDragged)
        .help(hint.map { "\(title) (\($0))" } ?? title)
        .contextMenu {
            splitMenu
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
    let action: () -> Void
    @ViewBuilder let icon: () -> Icon
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            icon()
                .foregroundColor(isHovered ? Theme.textPrimary : Theme.textTertiary)
                .frame(width: PaneMetrics.chromeButton, height: PaneMetrics.chromeButton)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(isHovered ? Theme.hover : Color.clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(PressButtonStyle())
        .cursor(.pointingHand)
        .animation(Motion.hover, value: isHovered)
        .help(label)
        .accessibilityLabel(label)
        .onHover { isHovered = $0 }
    }
}
