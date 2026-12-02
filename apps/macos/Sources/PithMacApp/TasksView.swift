import PithCore
import PithMacCore
import SwiftUI

final class PointerMemory {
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
                    Capsule().fill(Theme.inProgress.opacity(0.5))
                        .frame(width: segment(counts.doing, of: total, in: proxy.size.width, gap: gap))
                }
                Capsule().fill(Theme.guide)
            }
        }
        .frame(height: 3)
        .animation(Motion.morph, value: counts)
        .accessibilityLabel("\(counts.done) done, \(counts.doing) in progress")
    }

    private func segment(_ value: UInt32, of total: CGFloat, in width: CGFloat, gap: CGFloat) -> CGFloat {
        guard total > 0 else { return 0 }
        return max(4, (width - gap * 2) * CGFloat(value) / total)
    }
}

struct TaskListRow: View, Equatable {
    let item: FfiTaskItem
    let tagTitles: [String]
    var scopeTagId: String? = nil
    let style: TaskMarkStyle
    let showLinkBrackets: Bool
    let dateFormat: JournalDateFormat
    let metaInline: Bool
    let metaMaxWidth: CGFloat
    let isHighlighted: Bool
    let keyboardActive: Bool
    let hasTags: Bool
    var showCrumb = true
    let onToggleDone: () -> Void
    let onOpen: () -> Void
    let onSetState: (FfiTaskState) -> Void
    let onOpenStatusMenu: (CGRect) -> Void
    let onEditTags: () -> Void
    let onHover: (Bool) -> Void
    @State private var isHovered = false

    static func == (lhs: TaskListRow, rhs: TaskListRow) -> Bool {
        lhs.item == rhs.item && lhs.tagTitles == rhs.tagTitles && lhs.scopeTagId == rhs.scopeTagId && lhs.style == rhs.style
            && lhs.showLinkBrackets == rhs.showLinkBrackets && lhs.metaInline == rhs.metaInline
            && lhs.metaMaxWidth == rhs.metaMaxWidth && lhs.dateFormat == rhs.dateFormat
            && lhs.isHighlighted == rhs.isHighlighted && lhs.keyboardActive == rhs.keyboardActive
            && lhs.hasTags == rhs.hasTags && lhs.showCrumb == rhs.showCrumb
    }

    private var status: TaskStatus {
        TaskStatus(item.state)
    }

    private var text: AttributedString {
        let closed = status.isClosed
        return BlockPresentation.runs(item.row.display, showLinkBrackets: showLinkBrackets).runs.reduce(into: AttributedString()) { text, run in
            var piece = AttributedString(run.display)
            if case let .tag(pageId, _) = run.style, !closed {
                piece.foregroundColor = pageId != nil && pageId == scopeTagId ? Theme.textTertiary : Theme.tag
            }
            text += piece
        }
    }

    private var crumb: String {
        TaskBoard.crumbLine(item, format: dateFormat)
    }

    private var hasMeta: Bool {
        showCrumb || !tagTitles.isEmpty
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
                    if !hasMeta {
                        title
                    } else if metaInline {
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
            TaskMenuItems(state: item.state, hasTags: hasTags, onOpen: onOpen, onToggleDone: onToggleDone, onSetState: onSetState, onEditTags: onEditTags)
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
            if showCrumb {
                Text(crumb)
                    .foregroundColor(Theme.textTertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .font(Typography.ui(TypeScale.meta))
    }
}

struct TaskMenuItems: View {
    let state: FfiTaskState
    let hasTags: Bool
    let onOpen: () -> Void
    let onToggleDone: () -> Void
    let onSetState: (FfiTaskState) -> Void
    let onEditTags: () -> Void

    var body: some View {
        Button("Open in Page", action: onOpen)
        Button(state == .done ? "Mark as To Do" : "Mark as Done", action: onToggleDone)
        if state != .waiting {
            Button("Mark as Waiting") { onSetState(.waiting) }
        }
        if state == .canceled || state == .waiting {
            Button("Mark as To Do") { onSetState(.todo) }
        }
        if state != .canceled {
            Button("Cancel Task") { onSetState(.canceled) }
        }
        if hasTags {
            Divider()
            Button("Tags…", action: onEditTags)
        }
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
