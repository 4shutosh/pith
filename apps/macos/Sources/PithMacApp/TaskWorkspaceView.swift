import PithCore
import PithMacCore
import SwiftUI

enum TaskWorkspaceMetrics {
    static let rowHeight: CGFloat = 28
    static let labelHeight: CGFloat = 24
    static let headerGap: CGFloat = 4
    static let outlineIndent: CGFloat = 24
    static let rowBleed: CGFloat = 8
    static let scrollBottom: CGFloat = 40
    static let groupGap: CGFloat = 24
    static let progressMeterWidth: CGFloat = 56
}

struct TaskWorkspaceView: View {
    let controller: OutlinerController
    @ObservedObject var tasks: TasksModel
    @ObservedObject var tags: TaskTagsModel
    @ObservedObject private var settings = AppSettings.shared
    let contentLeading: CGFloat
    let contentWidth: CGFloat

    @State private var highlightedId: String?
    @State private var keyRegion = TaskKeyRegion.tasks
    @State private var pagesExpanded = false
    @State private var pointer = PointerMemory()
    @FocusState private var filterFocused: Bool
    @Namespace private var scopeNamespace

    private var scope: TaskScope? {
        tasks.scope
    }

    private var tag: FfiTrackedTag? {
        scope?.tagId.flatMap { tags.tag($0) }
    }

    private var hasTagsSection: Bool {
        scope == .open && (!tags.tags.isEmpty || untaggedCount > 0)
    }

    private var hasPagesRail: Bool {
        tasks.pages.count > 1 || hasTagsSection
    }

    private var untaggedCount: Int {
        tasks.chips.first(where: { $0.filter == .untagged })?.count ?? 0
    }

    private var layout: TaskWorkspaceLayout {
        TaskWorkspaceLayout(width: contentWidth, hasPagesRail: hasPagesRail)
    }

    private var shownPages: [TaskPageEntry] {
        TaskScopeColumn.shownPages(tasks.pages, expanded: pagesExpanded)
    }

    private var title: String {
        switch scope {
        case .open, nil: return "Tasks"
        case let .tag(id): return "#" + (tag?.page.title ?? controller.library[id]?.title ?? "")
        }
    }

    private var keyGrid: [[String]] {
        [tasks.outline.flatMap { $0.rows.map(\.item.row.id) }]
    }

    private var visibleItems: [FfiTaskItem] {
        tasks.outline.flatMap { $0.rows.map(\.item) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let tag {
                HStack(alignment: .center) {
                    tagBreadcrumb
                    Spacer(minLength: 12)
                    QuietButton(title: "Open page") {
                        controller.selectPage(tag.page.id)
                    }
                    .padding(.trailing, -10)
                }
                .frame(height: 20)
                .padding(.bottom, 6)
                ScreenHeader(title: title) {
                    HStack(alignment: .center, spacing: 10) {
                        Text(subtitle)
                        TaskProgressBar(counts: tag.counts)
                            .frame(width: TaskWorkspaceMetrics.progressMeterWidth)
                    }
                } trailing: {
                    EmptyView()
                }
            } else {
                ScreenTitle(title: title)
            }
            toolbar
                .padding(.top, 24)
            HStack(alignment: .top, spacing: TaskWorkspaceLayout.gap) {
                if layout.showsPagesRail {
                    pagesColumn
                        .frame(width: TaskWorkspaceLayout.pagesWidth, alignment: .topLeading)
                }
                content
                    .frame(width: layout.mainWidth, alignment: .topLeading)
            }
            .padding(.top, 20)
        }
        .frame(width: contentWidth, alignment: .topLeading)
        .padding(.leading, contentLeading)
        .padding(.top, EditorLayout.contentTop)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .keyScope(.screen, whileEditingText: true) { handleKey($0) }
        .overlay {
            if Blueprint.isOn {
                BlueprintGuides(xs: blueprintEdges)
            }
        }
    }

    private var tagBreadcrumb: some View {
        Button {
            controller.showTasks(.open)
        } label: {
            Text("← Tasks")
                .font(Typography.ui(TypeScale.meta))
                .foregroundColor(Theme.textTertiary)
        }
        .buttonStyle(.plain)
        .cursor(.pointingHand)
        .help("Back to all tasks")
    }

    private func scrolling<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        ScrollView {
            content()
                .padding(.horizontal, TaskWorkspaceMetrics.rowBleed)
                .padding(.bottom, TaskWorkspaceMetrics.scrollBottom)
        }
        .padding(.horizontal, -TaskWorkspaceMetrics.rowBleed)
    }

    private func taskScroll<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        let rows = content()
        return ScrollViewReader { proxy in
            scrolling { rows }
                .onChange(of: highlightedId) { id in
                    if let id {
                        withAnimation(Motion.fast) { proxy.scrollTo(id) }
                    }
                }
        }
    }

    private var blueprintEdges: [CGFloat] {
        var xs = [contentLeading, contentLeading + contentWidth]
        if layout.showsPagesRail {
            let mainLeading = contentLeading + TaskWorkspaceLayout.pagesWidth + TaskWorkspaceLayout.gap
            xs += [mainLeading - TaskWorkspaceLayout.gap, mainLeading]
        }
        return xs
    }

    private var subtitle: String {
        switch scope {
        case .open, nil:
            let counts = tags.counts
            var parts = ["\(counts.open) open"]
            if counts.doing > 0 { parts.append("\(counts.doing) in progress") }
            if counts.waiting > 0 { parts.append("\(counts.waiting) waiting") }
            return parts.joined(separator: " · ")
        case .tag:
            guard let counts = tag?.counts else { return "" }
            let total = counts.todo + counts.doing + counts.waiting + counts.done
            var parts = ["\(counts.done) of \(total) done"]
            if counts.doing > 0 { parts.append("\(counts.doing) in progress") }
            if counts.waiting > 0 { parts.append("\(counts.waiting) waiting") }
            if tag?.page.defaultTag == true { parts.append("default tag") }
            return parts.joined(separator: " · ")
        }
    }

    private var toolbar: some View {
        let screen = TaskScreenLayout(width: contentWidth)
        return VStack(alignment: .leading, spacing: 12) {
            if hasPagesRail, !layout.showsPagesRail {
                HStack(spacing: 8) {
                    if tasks.pages.count > 1 {
                        pageMenu
                    }
                    if hasTagsSection {
                        tagMenu
                    }
                    Spacer(minLength: 0)
                }
            }
            HStack(spacing: 8) {
                SearchField(
                    placeholder: "Filter tasks…",
                    text: $tasks.query.text,
                    isFocused: $filterFocused,
                    shortcutHint: "/"
                )
                .frame(maxWidth: screen.filterWidth)
                Spacer(minLength: 0)
                statusFilter
            }
        }
    }

    private var statusFilter: some View {
        HStack(spacing: 4) {
            ForEach(TaskBoard.statusFilters(for: scope), id: \.self) { section in
                TaskStatusFilterButton(
                    status: Self.status(section),
                    title: Self.label(section),
                    count: tasks.statusCounts[section, default: 0],
                    style: settings.taskMarkStyle,
                    isSelected: tasks.query.status == section
                ) {
                    setStatusFilter(tasks.query.status == section ? nil : section)
                }
            }
        }
        .animation(Motion.morph, value: tasks.query.status)
    }

    private func setStatusFilter(_ section: TaskBoardSection?) {
        withAnimation(Motion.morph) { tasks.query.status = section }
        highlightedId = nil
    }

    private static func status(_ section: TaskBoardSection) -> TaskStatus {
        switch section {
        case .inProgress: return .doing
        case .toDo: return .todo
        case .waiting: return .waiting
        case .done: return .done
        }
    }

    private func pageTitle(_ entry: TaskPageEntry) -> String {
        entry.filter == .journals ? "Journals" : entry.title
    }

    private var pageTotal: Int {
        tasks.pages.reduce(0) { $0 + $1.count }
    }

    private func select(_ row: TaskScopeRow) {
        withAnimation(Motion.morph) { tasks.select(row) }
        highlightedId = nil
    }

    private var pageMenu: some View {
        Menu {
            Button("All pages  \(pageTotal)") { selectPage(.all) }
            Divider()
            ForEach(tasks.pages, id: \.filter) { entry in
                Button("\(pageTitle(entry))  \(entry.count)") { selectPage(entry.filter) }
            }
        } label: {
            Text(tasks.query.tag == .untagged ? "No tag" : tasks.pages.first { $0.filter == tasks.query.page }.map(pageTitle) ?? "All pages")
        }
        .fixedSize()
        .cursor(.pointingHand)
        .help("Choose a page")
    }

    private var tagMenu: some View {
        Menu {
            ForEach(tags.tags, id: \.page.id) { tracked in
                Button("#\(tracked.page.title)  \(tracked.counts.open)") {
                    controller.showTasks(.tag(tracked.page.id))
                }
            }
            if untaggedCount > 0 {
                if !tags.tags.isEmpty {
                    Divider()
                }
                Button("No tag  \(untaggedCount)") {
                    select(.tag(tasks.query.tag == .untagged ? .all : .untagged))
                }
            }
        } label: {
            Text(tasks.query.tag == .untagged ? "No tag" : "Tags")
        }
        .fixedSize()
        .cursor(.pointingHand)
        .help("Jump to a tag")
    }

    private func selectPage(_ page: TaskPageFilter) {
        withAnimation(Motion.morph) {
            if tasks.query.tag != .all {
                tasks.select(.tag(.all))
            }
            tasks.select(.page(page))
        }
        highlightedId = nil
    }

    private func columnLabel(_ title: String, count: Int? = nil) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            SectionLabel(title: title.uppercased())
            if let count {
                Text("\(count)")
                    .font(Typography.ui(TypeScale.label))
                    .monospacedDigit()
                    .foregroundColor(Theme.textTertiary)
            }
            Spacer(minLength: 0)
        }
        .frame(height: TaskWorkspaceMetrics.labelHeight)
    }

    private var pagesColumn: some View {
        scrolling {
            VStack(alignment: .leading, spacing: 0) {
                if tasks.pages.count > 1 {
                    columnLabel("Pages")
                        .padding(.bottom, TaskWorkspaceMetrics.headerGap)
                    VStack(alignment: .leading, spacing: 1) {
                        TaskScopeItem(
                            title: "All pages",
                            count: pageTotal,
                            isSelected: tasks.query.tag == .all && tasks.query.page == .all,
                            hasKeys: keyRegion == .pages,
                            namespace: scopeNamespace
                        ) {
                            selectPage(.all)
                        }
                        ForEach(shownPages, id: \.filter) { entry in
                            TaskScopeItem(
                                title: pageTitle(entry),
                                count: entry.count,
                                isSelected: tasks.query.tag == .all && tasks.query.page == entry.filter,
                                hasKeys: keyRegion == .pages,
                                namespace: scopeNamespace
                            ) {
                                selectPage(entry.filter)
                            }
                        }
                        if tasks.pages.count > TaskScopeColumn.pagesShown {
                            quietButton(pagesExpanded ? "Show fewer" : "Show all \(tasks.pages.count)") {
                                pagesExpanded.toggle()
                            }
                        }
                    }
                }
                if hasTagsSection {
                    columnLabel("Tags")
                        .padding(.top, tasks.pages.count > 1 ? 20 : 0)
                        .padding(.bottom, TaskWorkspaceMetrics.headerGap)
                    VStack(alignment: .leading, spacing: 1) {
                        ForEach(tags.tags, id: \.page.id) { tracked in
                            TaskScopeItem(
                                title: "#" + tracked.page.title,
                                count: Int(tracked.counts.open),
                                isSelected: false,
                                hasKeys: false,
                                isTag: true,
                                namespace: scopeNamespace
                            ) {
                                controller.showTasks(.tag(tracked.page.id))
                            }
                        }
                        if untaggedCount > 0 {
                            TaskScopeItem(
                                title: "No tag",
                                count: untaggedCount,
                                isSelected: tasks.query.tag == .untagged,
                                hasKeys: false,
                                namespace: scopeNamespace
                            ) {
                                select(.tag(tasks.query.tag == .untagged ? .all : .untagged))
                            }
                        }
                    }
                }
            }
        }
    }

    private func quietButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(Motion.fast) { action() }
        } label: {
            Text(title)
                .font(Typography.ui(TypeScale.meta))
                .foregroundColor(Theme.textTertiary)
                .frame(height: TaskWorkspaceMetrics.rowHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .cursor(.pointingHand)
    }

    private var emptyMessage: String {
        switch scope {
        case .open, nil: return "Nothing open. Start a block with TODO to add a task."
        case .tag: return "No tasks here yet. Tag a task, or write one on the tag's page."
        }
    }

    @ViewBuilder
    private var content: some View {
        if tasks.isLoaded && tasks.outline.isEmpty {
            Text(tasks.query.isFiltering ? "No tasks match." : emptyMessage)
                .font(Typography.ui(TypeScale.listRow))
                .foregroundColor(Theme.textTertiary)
                .frame(height: TaskWorkspaceMetrics.rowHeight)
        } else {
            outline
        }
    }

    private func sideTags(_ item: FfiTaskItem) -> [String] {
        TaskBoard.sideTagIds(item, in: scope)
            .compactMap { tags.tag($0)?.page.title }
    }

    private func openStatusMenu(_ item: FfiTaskItem, _ anchor: CGRect) {
        controller.openStatusMenu(StatusMenuRequest(blockId: item.row.id, current: TaskStatus(item.state), anchor: anchor))
    }

    private var outline: some View {
        taskScroll {
            outlineRows
        }
    }

    private var outlineRows: some View {
        LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
            ForEach(tasks.outline, id: \.pageId) { group in
                Section {
                    outlineGroupRows(group)
                    Color.clear.frame(height: TaskWorkspaceMetrics.groupGap)
                } header: {
                    outlineHeader(group)
                        .padding(.bottom, TaskWorkspaceMetrics.headerGap)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Theme.canvas.padding(.horizontal, -TaskWorkspaceMetrics.rowBleed))
                }
            }
        }
    }

    private func outlineGroupRows(_ group: TaskOutlineGroup) -> some View {
        ForEach(group.rows, id: \.item.row.id) { row in
            let item = row.item
            TaskListRow(
                item: item,
                tagTitles: sideTags(item),
                scopeTagId: scope?.tagId,
                style: settings.taskMarkStyle,
                showLinkBrackets: settings.showLinkBrackets,
                dateFormat: settings.dateFormat,
                metaInline: true,
                metaMaxWidth: (layout.mainWidth * 0.4).rounded(.down),
                isHighlighted: highlightedId == item.row.id,
                keyboardActive: highlightedId != nil,
                hasTags: !tags.tags.isEmpty,
                showCrumb: false,
                onToggleDone: { controller.toggleListedTaskDone(item) },
                onOpen: { controller.openBlock(id: item.row.id) },
                onSetState: { controller.setTaskState(item.row.id, $0) },
                onOpenStatusMenu: { openStatusMenu(item, $0) },
                onEditTags: { controller.openTagPicker(for: item.row.id) },
                onHover: { [pointer] inside in
                    if inside { pointer.id = item.row.id }
                }
            )
            .equatable()
            .padding(.leading, CGFloat(row.depth) * TaskWorkspaceMetrics.outlineIndent)
            .id(item.row.id)
        }
    }

    private func outlineHeader(_ group: TaskOutlineGroup) -> some View {
        Button {
            controller.selectPage(group.pageId)
        } label: {
            columnLabel(
                group.rows.first.map { TaskBoard.pageTitle($0.item, format: settings.dateFormat) } ?? "",
                count: group.rows.count
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .cursor(.pointingHand)
        .help("Open page")
    }

    private static func label(_ section: TaskBoardSection) -> String {
        switch section {
        case .inProgress: return "In progress"
        case .toDo: return "To do"
        case .waiting: return "Waiting"
        case .done: return "Done"
        }
    }

    private func handleKey(_ stroke: KeyStroke) -> Bool {
        if stroke.isEditingText {
            guard filterFocused, case .escape = stroke.key else { return false }
            if tasks.query.text.isEmpty {
                filterFocused = false
            } else {
                tasks.query.text = ""
            }
            return true
        }
        if case .character("/") = stroke.key, stroke.modifiers.isEmpty {
            filterFocused = true
            return true
        }
        if keyRegion != .tasks, layout.showsPagesRail {
            return handleScopeKey(stroke)
        }
        let grid = keyGrid
        let anchor = highlightedId ?? pointer.id
        let item = anchor.flatMap { id in visibleItems.first { $0.row.id == id } }
        switch (stroke.key, stroke.modifiers) {
        case (.up, []):
            highlightedId = TaskBoard.step(from: anchor, .up, in: grid) ?? highlightedId
        case (.down, []):
            highlightedId = TaskBoard.step(from: anchor, .down, in: grid) ?? highlightedId
        case (.left, []):
            guard layout.showsPagesRail else { return false }
            highlightedId = nil
            keyRegion = .pages
        case let (.character(key), []) where highlightedId != nil && key != "0" && TaskStatusOption.option(forKey: key) != nil:
            guard let item, let state = TaskStatusOption.option(forKey: key)?.state else { return false }
            withAnimation(Motion.morph) { controller.setTaskState(item.row.id, state) }
        case (.escape, []) where highlightedId != nil:
            highlightedId = nil
        case (.escape, []) where tasks.query.status != nil:
            setStatusFilter(nil)
        case (.character("f"), []):
            setStatusFilter(TaskBoard.statusFilter(after: tasks.query.status, for: scope))
        case (.returnKey, []):
            guard let item else { return false }
            controller.openBlock(id: item.row.id)
        case (.returnKey, .command):
            guard let item else { return false }
            controller.cycleListedTask(item)
        case (.character("d"), []):
            guard let item else { return false }
            controller.toggleListedTaskDone(item)
        default:
            return false
        }
        return true
    }

    private func stepScope(_ delta: Int) {
        if let page = TaskScopeColumn.step(from: tasks.query.page, by: delta, in: TaskScopeColumn.pageRows(shownPages)) {
            select(.page(page))
        }
    }

    private func handleScopeKey(_ stroke: KeyStroke) -> Bool {
        switch (stroke.key, stroke.modifiers) {
        case (.up, []):
            stepScope(-1)
        case (.down, []):
            stepScope(1)
        case (.right, []), (.returnKey, []):
            keyRegion = .tasks
            highlightedId = TaskBoard.step(from: nil, .down, in: keyGrid)
        case (.escape, []):
            keyRegion = .tasks
        default:
            return false
        }
        return true
    }
}

private struct TaskStatusFilterButton: View {
    let status: TaskStatus
    let title: String
    let count: Int
    let style: TaskMarkStyle
    let isSelected: Bool
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                StatusIcon(status: status, progress: TaskProgress.fraction(status, rollup: nil), style: style)
                    .frame(width: TaskRowMetrics.iconWidth, height: TaskRowMetrics.iconWidth)
                    .opacity(isSelected || isHovered ? 1 : 0.7)
                if isSelected {
                    HStack(spacing: 6) {
                        Text(title)
                            .font(Typography.ui(TypeScale.meta, .medium))
                            .foregroundColor(Theme.textStrong)
                            .lineLimit(1)
                        Text("\(count)")
                            .font(Typography.ui(TypeScale.label))
                            .monospacedDigit()
                            .foregroundColor(Theme.textSecondary)
                        ClearIcon()
                            .foregroundColor(Theme.textTertiary)
                    }
                    .fixedSize()
                    .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
            .padding(.horizontal, isSelected ? 10 : 7)
            .frame(minWidth: TaskWorkspaceMetrics.rowHeight, minHeight: TaskWorkspaceMetrics.rowHeight)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(isSelected ? Theme.selected : isHovered ? Theme.hover : Color.clear)
            )
            .clipped()
            .contentShape(Rectangle())
        }
        .buttonStyle(PressButtonStyle(scale: 0.94))
        .cursor(.pointingHand)
        .animation(Motion.morph, value: isSelected)
        .animation(Motion.hover, value: isHovered)
        .onHover { isHovered = $0 }
        .help(isSelected ? "Clear \(title.lowercased()) filter (esc)" : "Show only \(title.lowercased()) (\(count))")
        .accessibilityLabel("\(title), \(count)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct TaskScopeItem: View {
    let title: String
    let count: Int
    let isSelected: Bool
    let hasKeys: Bool
    var isTag = false
    let namespace: Namespace.ID
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text(title)
                    .font(Typography.ui(TypeScale.ui, isSelected ? .medium : .regular))
                    .foregroundColor(isSelected ? Theme.textStrong : isTag ? Theme.tag : Theme.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
                Text("\(count)")
                    .font(Typography.ui(TypeScale.label))
                    .monospacedDigit()
                    .foregroundColor(Theme.textTertiary)
            }
            .padding(.leading, 8)
            .frame(height: TaskWorkspaceMetrics.rowHeight)
            .overlay(alignment: .leading) {
                if isSelected {
                    Capsule()
                        .fill(Theme.accent)
                        .frame(width: 2, height: 14)
                        .matchedGeometryEffect(id: "taskScopeIndicator", in: namespace)
                }
            }
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(isHovered ? Theme.hover : Color.clear)
                    .padding(.horizontal, -TaskWorkspaceMetrics.rowBleed)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .stroke(isSelected && hasKeys ? Theme.accent.opacity(0.6) : Color.clear, lineWidth: 1)
                    .padding(.horizontal, -TaskWorkspaceMetrics.rowBleed)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .cursor(.pointingHand)
        .onHover { isHovered = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
