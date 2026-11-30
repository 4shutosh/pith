import PithCore
import PithMacCore
import SwiftUI

struct TasksView: View {
    let controller: OutlinerController
    @ObservedObject var tasks: TasksModel
    @ObservedObject var tags: TaskTagsModel
    @ObservedObject private var settings = AppSettings.shared
    let contentLeading: CGFloat
    let contentWidth: CGFloat

    @State private var highlightedId: String?
    @State private var pointer = PointerMemory()
    @FocusState private var filterFocused: Bool
    @Namespace private var chipNamespace

    private var scope: TaskScope? {
        tasks.scope
    }

    private var tag: FfiTrackedTag? {
        scope?.tagId.flatMap { tags.tag($0) }
    }

    private var layout: TaskScreenLayout {
        TaskScreenLayout(width: contentWidth)
    }

    private var title: String {
        switch scope {
        case .open, nil: return "Tasks"
        case let .tag(id): return "#" + (tag?.page.title ?? controller.library[id]?.title ?? "")
        }
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                HStack(spacing: 0) {
                    VStack(alignment: .leading, spacing: 0) {
                        ScreenHeader(title: title) {
                            Text(subtitle)
                        } trailing: {
                            if let tag {
                                SecondaryButton(title: "Open page") {
                                    controller.selectPage(tag.page.id)
                                }
                            }
                        }
                        if let tag {
                            TaskProgressBar(counts: tag.counts)
                                .padding(.top, 16)
                        }
                        toolbar
                            .padding(.top, 20)
                        content
                    }
                    .frame(width: contentWidth, alignment: .leading)
                    .padding(.leading, contentLeading)
                    .padding(.top, EditorLayout.contentTop)
                    .padding(.bottom, 100)
                    Spacer(minLength: 0)
                }
            }
            .onChange(of: highlightedId) { id in
                if let id {
                    withAnimation(Motion.fast) { proxy.scrollTo(id) }
                }
            }
        }
        .keyScope(.screen, whileEditingText: true) { handleKey($0) }
        .overlay {
            if Blueprint.isOn {
                BlueprintGuides(xs: [
                    contentLeading,
                    contentLeading + TaskRowMetrics.iconWidth / 2,
                    contentLeading + TaskRowMetrics.textLeading,
                    contentLeading + contentWidth,
                ])
            }
        }
    }

    private var toolbar: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                SearchField(
                    placeholder: "Filter tasks…",
                    text: $tasks.query.text,
                    isFocused: $filterFocused,
                    shortcutHint: "/"
                )
                .frame(maxWidth: layout.filterWidth)
                Spacer(minLength: 0)
                SortPicker(sort: $tasks.query.sort, compact: layout.compactSort)
            }
            if scope == .open, tasks.chips.count > 2 {
                ChipRow {
                    ForEach(tasks.chips, id: \.filter) { chip in
                        FilterChip(
                            title: chipTitle(chip.filter),
                            count: chip.count,
                            isSelected: tasks.query.tag == chip.filter,
                            namespace: chipNamespace,
                            selectionId: "taskTagFilter"
                        ) {
                            withAnimation(Motion.morph) { tasks.query.tag = chip.filter }
                        }
                    }
                }
            }
        }
    }

    private func chipTitle(_ filter: TaskTagFilter) -> String {
        switch filter {
        case .all: return "All"
        case let .tag(id): return "#" + (tags.tag(id)?.page.title ?? "")
        case .untagged: return "No tag"
        }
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

    @ViewBuilder
    private var content: some View {
        if tasks.isLoaded && tasks.groups.isEmpty {
            Text(tasks.query.isFiltering ? "No tasks match." : emptyMessage)
                .font(Typography.ui(TypeScale.listRow))
                .foregroundColor(Theme.textTertiary)
                .padding(.top, 28)
        } else {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(tasks.groups, id: \.section) { group in
                    sectionHeader(group)
                    let shown = scope.map { TaskBoard.shown(group, in: $0, expanded: tasks.expanded) } ?? group.items
                    ForEach(shown, id: \.row.id) { item in
                        TaskListRow(
                            item: item,
                            tagTitles: TaskBoard.sideTagIds(item, in: scope).compactMap { tags.tag($0)?.page.title },
                            style: settings.taskMarkStyle,
                            showLinkBrackets: settings.showLinkBrackets,
                            dateFormat: settings.dateFormat,
                            metaInline: layout.metaInline,
                            metaMaxWidth: layout.metaMaxWidth,
                            isHighlighted: highlightedId == item.row.id,
                            keyboardActive: highlightedId != nil,
                            hasTags: !tags.tags.isEmpty,
                            onToggleDone: { controller.toggleListedTaskDone(item) },
                            onOpen: { controller.openBlock(id: item.row.id) },
                            onSetState: { controller.setTaskState(item.row.id, $0) },
                            onOpenStatusMenu: { anchor in
                                controller.openStatusMenu(StatusMenuRequest(blockId: item.row.id, current: TaskStatus(item.state), anchor: anchor))
                            },
                            onEditTags: { controller.openTagPicker(for: item.row.id) },
                            onHover: { [pointer] inside in
                                if inside { pointer.id = item.row.id }
                            }
                        )
                        .equatable()
                        .id(item.row.id)
                    }
                    if let scope, TaskBoard.capped(group.section, in: scope), group.items.count > TaskBoard.shownByDefault {
                        showAllButton(group)
                    }
                }
            }
        }
    }

    private func showAllButton(_ group: TaskBoardGroup) -> some View {
        let isExpanded = tasks.expanded.contains(group.section)
        return Button {
            withAnimation(Motion.fast) {
                if isExpanded {
                    tasks.expanded.remove(group.section)
                } else {
                    tasks.expanded.insert(group.section)
                }
            }
        } label: {
            Text(isExpanded ? "Show fewer" : "Show all \(group.items.count) \(Self.label(group.section).lowercased())")
                .font(Typography.ui(TypeScale.meta))
                .foregroundColor(Theme.textTertiary)
                .padding(.leading, TaskRowMetrics.textLeading)
                .frame(height: 28)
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

    private func sectionHeader(_ group: TaskBoardGroup) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            SectionLabel(title: Self.label(group.section).uppercased())
            Text("\(group.items.count)")
                .font(Typography.ui(TypeScale.label))
                .monospacedDigit()
                .foregroundColor(Theme.textTertiary)
            Spacer(minLength: 0)
        }
        .padding(.top, 28)
        .padding(.bottom, 6)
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
        let list = tasks.visibleItems
        guard !list.isEmpty else { return false }
        let anchor = highlightedId ?? pointer.id
        let index = anchor.flatMap { id in list.firstIndex { $0.row.id == id } }
        switch (stroke.key, stroke.modifiers) {
        case (.up, []):
            highlightedId = list[max(0, (index ?? list.count) - 1)].row.id
        case (.down, []):
            highlightedId = list[min(list.count - 1, (index ?? -1) + 1)].row.id
        case (.escape, []) where highlightedId != nil:
            highlightedId = nil
        case (.returnKey, []):
            guard let index else { return false }
            controller.openBlock(id: list[index].row.id)
        case (.returnKey, .command):
            guard let index else { return false }
            controller.cycleListedTask(list[index])
        case (.character("d"), []):
            guard let index else { return false }
            controller.toggleListedTaskDone(list[index])
        default:
            return false
        }
        return true
    }
}

private final class PointerMemory {
    var id: String?
}

enum TaskRowMetrics {
    static let iconWidth: CGFloat = TaskMark.size
    static let iconGap: CGFloat = 10
    static let textLeading: CGFloat = iconWidth + iconGap
}

struct TaskProgressBar: View {
    let counts: FfiTaskCounts

    var body: some View {
        GeometryReader { proxy in
            let total = CGFloat(counts.todo + counts.doing + counts.waiting + counts.done)
            let gap: CGFloat = total > 0 ? 2 : 0
            HStack(spacing: gap) {
                if counts.done > 0 {
                    Capsule().fill(Theme.done)
                        .frame(width: segment(counts.done, of: total, in: proxy.size.width, gap: gap))
                }
                if counts.doing > 0 {
                    Capsule().fill(Theme.inProgress)
                        .frame(width: segment(counts.doing, of: total, in: proxy.size.width, gap: gap))
                }
                Capsule().fill(Theme.guide)
            }
        }
        .frame(height: 6)
        .animation(Motion.morph, value: counts)
        .accessibilityLabel("\(counts.done) done, \(counts.doing) in progress")
    }

    private func segment(_ value: UInt32, of total: CGFloat, in width: CGFloat, gap: CGFloat) -> CGFloat {
        guard total > 0 else { return 0 }
        return max(4, (width - gap * 2) * CGFloat(value) / total)
    }
}

private struct TaskListRow: View, Equatable {
    let item: FfiTaskItem
    let tagTitles: [String]
    let style: TaskMarkStyle
    let showLinkBrackets: Bool
    let dateFormat: JournalDateFormat
    let metaInline: Bool
    let metaMaxWidth: CGFloat
    let isHighlighted: Bool
    let keyboardActive: Bool
    let hasTags: Bool
    let onToggleDone: () -> Void
    let onOpen: () -> Void
    let onSetState: (FfiTaskState) -> Void
    let onOpenStatusMenu: (CGRect) -> Void
    let onEditTags: () -> Void
    let onHover: (Bool) -> Void
    @State private var isHovered = false

    static func == (lhs: TaskListRow, rhs: TaskListRow) -> Bool {
        lhs.item == rhs.item && lhs.tagTitles == rhs.tagTitles && lhs.style == rhs.style
            && lhs.showLinkBrackets == rhs.showLinkBrackets && lhs.metaInline == rhs.metaInline
            && lhs.metaMaxWidth == rhs.metaMaxWidth && lhs.dateFormat == rhs.dateFormat
            && lhs.isHighlighted == rhs.isHighlighted && lhs.keyboardActive == rhs.keyboardActive
            && lhs.hasTags == rhs.hasTags
    }

    private var status: TaskStatus {
        TaskStatus(item.state)
    }

    private var text: String {
        BlockPresentation.runs(item.row.display, showLinkBrackets: showLinkBrackets).runs.map(\.display).joined()
    }

    private var crumb: String {
        TaskBoard.crumbLine(item, format: dateFormat)
    }

    private var filled: Bool {
        isHighlighted || (isHovered && !keyboardActive)
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: TaskRowMetrics.iconGap) {
            TaskStatusButton(
                status: status,
                progress: TaskProgress.fraction(status, rollup: item.row.taskRollup),
                style: style,
                height: TaskRowMetrics.iconWidth,
                onOpenMenu: onOpenStatusMenu,
                onToggleDone: onToggleDone
            )
            .frame(width: TaskRowMetrics.iconWidth)
            .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + Typography.capCenter(TypeScale.block) }

            Button(action: onOpen) {
                Group {
                    if metaInline {
                        HStack(alignment: .firstTextBaseline, spacing: 16) {
                            title
                            Spacer(minLength: 0)
                            meta
                                .frame(maxWidth: metaMaxWidth, alignment: .trailing)
                                .layoutPriority(1)
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 2) {
                            title
                            meta
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .cursor(.pointingHand)

            if let rollup = item.row.taskRollup {
                RollupChip(rollup: rollup)
                    .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + Typography.capCenter(TypeScale.block) }
            }
        }
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(filled ? Theme.hover : Color.clear)
                .padding(.horizontal, -8)
        )
        .onHover { inside in
            isHovered = inside
            onHover(inside)
        }
        .contextMenu {
            Button("Open in Page", action: onOpen)
            Button(status == .done ? "Mark as To Do" : "Mark as Done", action: onToggleDone)
            if item.state != .waiting {
                Button("Mark as Waiting") { onSetState(.waiting) }
            }
            if item.state == .canceled || item.state == .waiting {
                Button("Mark as To Do") { onSetState(.todo) }
            }
            if item.state != .canceled {
                Button("Cancel Task") { onSetState(.canceled) }
            }
            if hasTags {
                Divider()
                Button("Tags…", action: onEditTags)
            }
        }
    }

    private var title: some View {
        Text(text)
            .font(Typography.ui(TypeScale.block))
            .foregroundColor(status.isClosed ? Theme.textTertiary : Theme.textPrimary)
            .strikethrough(status.isClosed, color: Theme.bullet)
            .lineLimit(2)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var meta: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            ForEach(tagTitles, id: \.self) { title in
                Text("#" + title)
                    .foregroundColor(Theme.tag)
                    .lineLimit(1)
            }
            Text(crumb)
                .foregroundColor(Theme.textTertiary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .font(Typography.ui(TypeScale.meta))
    }
}

struct TagPicker: View {
    let tags: [FfiTrackedTag]
    let current: FfiTaskTags?
    let onToggle: (String) -> Void
    let onDismiss: () -> Void

    @State private var highlighted = 0
    @State private var keyboardTarget: Int?

    private func mark(_ tag: FfiTrackedTag) -> TagPickerMark {
        current.map { TagPickerMark(tag.page.id, in: $0) } ?? .none
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Task tags")
                .font(Typography.ui(TypeScale.label, .medium))
                .tracking(0.3)
                .foregroundColor(Theme.textTertiary)
                .padding(.horizontal, 12)
                .padding(.top, 12)
                .padding(.bottom, 8)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(tags.enumerated()), id: \.element.page.id) { index, tag in
                            let mark = mark(tag)
                            Button {
                                onToggle(tag.page.id)
                            } label: {
                                HStack(spacing: 10) {
                                    ZStack {
                                        RoundedRectangle(cornerRadius: 4)
                                            .strokeBorder(mark.isOn ? Color.clear : Theme.bullet, lineWidth: 1.2)
                                            .background(
                                                RoundedRectangle(cornerRadius: 4)
                                                    .fill(mark == .own ? Theme.tag : mark.isOn ? Theme.guide : Color.clear)
                                            )
                                        if mark.isOn {
                                            CheckIcon()
                                                .foregroundColor(mark == .own ? Theme.canvas : Theme.textSecondary)
                                        }
                                    }
                                    .frame(width: 16, height: 16)
                                    Text("#" + tag.page.title)
                                        .font(Typography.ui(TypeScale.listRow))
                                        .foregroundColor(
                                            !mark.canToggle ? Theme.textSecondary
                                                : index == highlighted ? Theme.textStrong : Theme.textPrimary
                                        )
                                    Spacer(minLength: 0)
                                    if let note = note(mark) {
                                        Text(note)
                                            .font(Typography.ui(TypeScale.meta))
                                            .foregroundColor(Theme.textTertiary)
                                    }
                                }
                                .padding(.horizontal, 12)
                                .frame(height: 32)
                                .background(
                                    RoundedRectangle(cornerRadius: 6)
                                        .fill(index == highlighted ? Theme.hover : Color.clear)
                                )
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .disabled(!mark.canToggle)
                            .cursor(mark.canToggle ? .pointingHand : .arrow)
                            .onHover { if $0 { highlighted = index } }
                            .help(mark == .inherited ? "Comes from a parent block or the page" : "")
                            .accessibilityAddTraits(mark.isOn ? .isSelected : [])
                            .id(index)
                        }
                    }
                }
                .frame(maxHeight: 280)
                .onChange(of: keyboardTarget) { target in
                    guard let target else { return }
                    proxy.scrollTo(target)
                }
            }
            HStack(spacing: 12) {
                KeyHint(keys: "↵", label: "Add / remove")
                KeyHint(keys: "esc", label: "Done")
            }
            .padding(12)
        }
        .padding(.horizontal, 4)
        .frame(maxWidth: 320)
        .background(Theme.elevated)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.elevatedBorder, lineWidth: 1))
        .shadow(color: Theme.shadow, radius: 28, y: 12)
        .keyScope(.overlay, whileEditingText: true) { handleKey($0) }
    }

    private func note(_ mark: TagPickerMark) -> String? {
        switch mark {
        case .inherited: return "inherited"
        case .fallback: return "default"
        case .own, .none: return nil
        }
    }

    private func handleKey(_ stroke: KeyStroke) -> Bool {
        switch (stroke.key, stroke.modifiers) {
        case (.up, []):
            highlighted = max(0, highlighted - 1)
            keyboardTarget = highlighted
        case (.down, []):
            highlighted = min(tags.count - 1, highlighted + 1)
            keyboardTarget = highlighted
        case (.returnKey, []), (.character(" "), []):
            if tags.indices.contains(highlighted), mark(tags[highlighted]).canToggle {
                onToggle(tags[highlighted].page.id)
            }
        case (.escape, []):
            onDismiss()
        default:
            return true
        }
        return true
    }
}
