import AppKit
import PithCore
import PithMacCore
import SwiftUI

struct LinkedReferences: View, Equatable {
    let groups: [FfiLinkedReferenceGroup]
    let totalCount: Int
    let contentWidth: CGFloat
    let accent: AccentPalette
    let showLinkBrackets: Bool
    let taskMarkStyle: TaskMarkStyle
    let dateFormat: JournalDateFormat
    let controller: OutlinerController
    @AppStorage("pith.linkedReferencesCollapsed", store: AppDefaults.store) private var isCollapsed = false

    static func == (lhs: LinkedReferences, rhs: LinkedReferences) -> Bool {
        lhs.groups == rhs.groups
            && lhs.totalCount == rhs.totalCount
            && lhs.contentWidth == rhs.contentWidth
            && lhs.accent == rhs.accent
            && lhs.showLinkBrackets == rhs.showLinkBrackets
            && lhs.taskMarkStyle == rhs.taskMarkStyle
            && lhs.dateFormat == rhs.dateFormat
            && lhs.controller === rhs.controller
    }

    var body: some View {
        let compactIndent = OutlineMetrics.isCompact(contentWidth: contentWidth)
        let entries = isCollapsed ? [] : BacklinkGroups.flatten(groups)

        VStack(alignment: .leading, spacing: 0) {
            Rectangle().fill(Theme.divider).frame(height: 1)
            SectionToggle(count: totalCount, isCollapsed: $isCollapsed)
                .padding(.top, 16)
            if !isCollapsed {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(entries) { entry in
                        switch entry {
                        case let .pageHeader(pageId, title, isJournal, isFirst):
                            SourcePageLabel(
                                title: isJournal ? dateFormat.format(title) : title,
                                isFirst: isFirst
                            ) {
                                controller.openPage(id: pageId)
                            }
                            .equatable()
                        case let .ancestors(_, _, crumbs, topGap):
                            AncestorBreadcrumbRow(crumbs: crumbs, topGap: topGap) { blockId in
                                controller.zoom(into: blockId)
                            }
                            .equatable()
                        case let .block(row, _, _, _, topGap):
                            LinkedReferenceBlockRow(
                                row: row,
                                topGap: topGap,
                                accent: accent,
                                showLinkBrackets: showLinkBrackets,
                                taskMarkStyle: taskMarkStyle,
                                compactIndent: compactIndent,
                                contentWidth: contentWidth,
                                controller: controller
                            )
                            .equatable()
                            .padding(.leading, -LinkedReferenceBlockRow.disclosureWidth)
                        }
                    }
                }
                .padding(.top, 12)
            }
        }
    }
}

private struct SectionToggle: View {
    let count: Int
    @Binding var isCollapsed: Bool
    @State private var isHovered = false

    var body: some View {
        Button {
            isCollapsed.toggle()
        } label: {
            HStack(spacing: 6) {
                Text("Linked references")
                    .font(Typography.ui(TypeScale.meta, .medium))
                    .foregroundColor(isHovered ? Theme.textSecondary : Theme.textTertiary)
                Text("\(count)")
                    .font(Typography.ui(TypeScale.meta))
                    .foregroundColor(Theme.textTertiary)
                ChevronIcon(expanded: !isCollapsed)
                    .foregroundColor(Theme.textTertiary)
                    .opacity(isHovered || isCollapsed ? 1 : 0)
            }
            .frame(height: 20)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .cursor(.pointingHand)
        .animation(Motion.hover, value: isHovered)
        .onHover { isHovered = $0 }
        .help(isCollapsed ? "Show linked references" : "Hide linked references")
    }
}

private struct SourcePageLabel: View, Equatable {
    let title: String
    var isFirst: Bool = true
    let action: () -> Void
    @State private var isHovered = false

    static func == (lhs: SourcePageLabel, rhs: SourcePageLabel) -> Bool {
        lhs.title == rhs.title && lhs.isFirst == rhs.isFirst
    }

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(Typography.ui(TypeScale.listRow, .semibold))
                .foregroundColor(isHovered ? Theme.textStrong : Theme.textPrimary)
                .underline(isHovered, color: Theme.textTertiary)
                .frame(height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .cursor(.pointingHand)
        .animation(Motion.hover, value: isHovered)
        .onHover { isHovered = $0 }
        .padding(.top, isFirst ? 0 : 16)
        .padding(.bottom, 4)
        .help("Open \(title)")
    }
}

private struct AncestorBreadcrumbRow: View, Equatable {
    let crumbs: [FfiCrumb]
    let topGap: Bool
    let onSelect: (String) -> Void

    static func == (lhs: AncestorBreadcrumbRow, rhs: AncestorBreadcrumbRow) -> Bool {
        lhs.crumbs == rhs.crumbs && lhs.topGap == rhs.topGap
    }

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(crumbs.enumerated()), id: \.offset) { index, crumb in
                if index > 0 {
                    ChevronIcon(expanded: false)
                        .foregroundColor(Theme.bullet)
                        .frame(width: 10, height: 10)
                        .accessibilityHidden(true)
                }
                if let blockId = crumb.blockId {
                    BreadcrumbLink(label: crumb.label) {
                        onSelect(blockId)
                    }
                } else {
                    Text(crumb.label)
                        .font(Typography.ui(TypeScale.meta))
                        .foregroundColor(Theme.textTertiary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.top, topGap ? 8 : 2)
        .padding(.bottom, 2)
    }
}

private struct BreadcrumbLink: View {
    let label: String
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Text(label)
                .font(Typography.ui(TypeScale.meta))
                .foregroundColor(isHovered ? Theme.textPrimary : Theme.textTertiary)
                .lineLimit(1)
                .truncationMode(.tail)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .cursor(.pointingHand)
        .animation(Motion.hover, value: isHovered)
        .onHover { isHovered = $0 }
    }
}

private struct LinkedReferenceBlockRow: View, Equatable {
    let row: FfiFlatBlockRow
    let topGap: Bool
    let accent: AccentPalette
    let showLinkBrackets: Bool
    let taskMarkStyle: TaskMarkStyle
    let compactIndent: Bool
    let contentWidth: CGFloat
    let controller: OutlinerController

    @State private var isHovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let disclosureWidth: CGFloat = 14
    private static let guideX: CGFloat = 22.5
    private static let rowPadding: CGFloat = 2

    static func == (lhs: LinkedReferenceBlockRow, rhs: LinkedReferenceBlockRow) -> Bool {
        lhs.row == rhs.row
            && lhs.topGap == rhs.topGap
            && lhs.accent == rhs.accent
            && lhs.showLinkBrackets == rhs.showLinkBrackets
            && lhs.taskMarkStyle == rhs.taskMarkStyle
            && lhs.compactIndent == rhs.compactIndent
            && lhs.contentWidth == rhs.contentWidth
            && lhs.controller === rhs.controller
    }

    private var effectiveIndent: CGFloat {
        compactIndent ? OutlineMetrics.compactIndentStep : OutlineMetrics.indent
    }

    private var visualDepth: UInt32 {
        compactIndent ? min(row.depth, 5) : row.depth
    }

    private var markerHeight: CGFloat {
        switch row.kind {
        case let .heading(level):
            return level == 1 ? 30 : (level == 2 ? 26 : BlockStyle.lineHeight)
        default:
            return BlockStyle.lineHeight
        }
    }

    private var topPadding: CGFloat {
        let base: CGFloat
        switch row.kind {
        case let .heading(level):
            base = level == 1 ? 12 : (level == 2 ? 8 : Self.rowPadding)
        default:
            base = Self.rowPadding
        }
        return topGap ? base + 8 : base
    }

    private var hasGuides: Bool {
        row.depth > 0 || (row.hasChildren && !row.collapsed)
    }

    var body: some View {
        let presentation = BlockPresentation.runs(row.display, showLinkBrackets: showLinkBrackets)

        HStack(alignment: .top, spacing: 0) {
            disclosure
                .frame(width: Self.disclosureWidth, height: markerHeight)
            marker(presentation.status)
                .frame(width: OutlineMetrics.markerWidth, height: markerHeight)
            blockBody(presentation: presentation)
                .padding(.leading, OutlineMetrics.textGap)
            if let rollup = row.taskRollup {
                Button {
                    controller.zoom(into: row.id)
                } label: {
                    RollupChip(rollup: rollup)
                        .frame(height: markerHeight)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .cursor(.pointingHand)
                .help("Open subtasks")
                .accessibilityLabel("Zoom into subtasks, \(rollup.done) of \(rollup.total) done")
                .padding(.leading, 8)
            }
        }
        .padding(.leading, CGFloat(visualDepth) * effectiveIndent)
        .padding(.top, topPadding)
        .padding(.bottom, Self.rowPadding)
        .background {
            if hasGuides {
                guides
            }
        }
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .contextMenu {
            Button("Open on Source Page") { controller.openBlock(id: row.id) }
            Button("Zoom In") { controller.zoom(into: row.id) }
            OpenElsewhereButtons(noun: "Zoom", open: controller.openElsewhere.map { open in { open(.zoom(row.id), $0) } })
            if row.hasChildren {
                Button(row.collapsed ? "Expand Children" : "Collapse Children") {
                    controller.toggleCollapse(row.id)
                }
            }
            Divider()
            if presentation.status != nil {
                Button("Toggle Done") { controller.toggleTaskDone(row.id) }
                Button("Task Tags…") { controller.openTagPicker(for: row.id) }
            }
            Button("Copy Block Reference") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString("((\(row.id)))", forType: .string)
            }
            Button("Copy Text") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(presentation.runs.map(\.source).joined(), forType: .string)
            }
        }
    }

    @ViewBuilder
    private func blockBody(presentation: (status: TaskStatus?, runs: [DisplayRun])) -> some View {
        if case .divider = row.kind {
            DividerBlockView {
                controller.openBlock(id: row.id)
            }
        } else if case let .codeBlock(language, code) = row.kind {
            CodeBlockCard(language: language, code: code) {
                controller.openBlock(id: row.id)
            }
        } else {
            VStack(alignment: .leading, spacing: 6) {
                if !presentation.runs.isEmpty || row.props.isEmpty {
                    let available = max(
                        120,
                        contentWidth - CGFloat(visualDepth) * effectiveIndent - OutlineMetrics.markerWidth - OutlineMetrics.textGap
                    )
                    let reader = BlockReadView(
                        runs: presentation.runs,
                        closed: presentation.status?.isClosed ?? false,
                        kind: row.kind,
                        findMatches: [],
                        activeFindOrdinal: nil,
                        accent: accent,
                        minHeight: markerHeight,
                        availableWidth: available,
                        onActivate: { _ in controller.openBlock(id: row.id) },
                        onShiftClick: { controller.openBlock(id: row.id) }
                    )
                    .equatable()

                    if case .quote = row.kind {
                        HStack(alignment: .top, spacing: 10) {
                            RoundedRectangle(cornerRadius: 1)
                                .fill(Theme.bullet)
                                .frame(width: 2)
                                .padding(.vertical, 3)
                            reader
                        }
                    } else {
                        reader
                    }
                }

                if !row.props.isEmpty {
                    PropertyChipsRow(props: row.props) {
                        controller.openBlock(id: row.id)
                    }
                }
            }
        }
    }

    private var guides: some View {
        ZStack(alignment: .topLeading) {
            ForEach(0..<Int(row.depth), id: \.self) { level in
                Rectangle()
                    .fill(Theme.guide)
                    .frame(width: 1)
                    .frame(maxHeight: .infinity)
                    .offset(x: CGFloat(level) * effectiveIndent + Self.guideX)
            }
            if row.hasChildren && !row.collapsed {
                Rectangle()
                    .fill(Theme.guide)
                    .frame(width: 1)
                    .frame(maxHeight: .infinity)
                    .padding(.top, topPadding + BlockStyle.lineHeight / 2 + 7)
                    .offset(x: CGFloat(visualDepth) * effectiveIndent + Self.guideX)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    @ViewBuilder
    private var disclosure: some View {
        if row.hasChildren {
            Button {
                controller.toggleCollapse(row.id)
            } label: {
                ChevronIcon(expanded: !row.collapsed)
                    .foregroundColor(Theme.textTertiary)
                    .frame(width: 14, height: BlockStyle.lineHeight)
                    .contentShape(Rectangle())
                    .opacity(isHovered || row.collapsed ? 1 : 0)
                    .animation(Motion.fast, value: isHovered)
            }
            .buttonStyle(.plain)
            .cursor(.pointingHand)
            .accessibilityLabel(row.collapsed ? "Expand" : "Collapse")
        } else {
            Color.clear
        }
    }

    @ViewBuilder
    private func marker(_ status: TaskStatus?) -> some View {
        if let status {
            TaskStatusButton(
                status: status,
                progress: TaskProgress.fraction(status, rollup: row.taskRollup),
                style: taskMarkStyle,
                height: BlockStyle.lineHeight,
                onOpenMenu: { controller.openStatusMenu(StatusMenuRequest(blockId: row.id, current: status, anchor: $0)) },
                onToggleDone: { controller.toggleTaskDone(row.id) },
                onZoomIn: { controller.zoom(into: row.id) }
            )
        } else {
            Button {
                controller.zoomFromBullet(row.id)
            } label: {
                ZStack {
                    Circle()
                        .fill(Theme.bullet.opacity(row.hasChildren && row.collapsed ? 0.35 : (isHovered ? 0.18 : 0)))
                        .frame(width: 14, height: 14)
                        .scaleEffect(reduceMotion || (row.hasChildren && row.collapsed) || isHovered ? 1 : 0.4)
                    BulletMark(shape: .disc, color: isHovered ? Theme.textSecondary : Theme.bullet)
                }
                .animation(Motion.morph, value: row.collapsed)
                .animation(Motion.hover, value: isHovered)
                .frame(width: OutlineMetrics.markerWidth, height: BlockStyle.lineHeight)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressButtonStyle(scale: 0.90))
            .cursor(.pointingHand)
            .accessibilityLabel(row.hasChildren && row.collapsed ? "Zoom into collapsed block" : "Zoom into block")
        }
    }
}

struct UnlinkedReferences: View {
    let controller: OutlinerController
    @ObservedObject var model: UnlinkedReferencesModel
    @ObservedObject private var settings = AppSettings.shared
    let pageId: String
    let topPadding: CGFloat
    @State private var isExpanded = false

    private var refs: [FfiUnlinkedRef] {
        model.refs(for: pageId)
    }

    var body: some View {
        if !refs.isEmpty {
            section
                .padding(.top, topPadding)
        }
    }

    private var section: some View {
        VStack(alignment: .leading, spacing: 0) {
            Rectangle().fill(Theme.divider).frame(height: 1)
            UnlinkedSectionToggle(
                count: refs.count,
                isExpanded: $isExpanded
            ) {
                isExpanded.toggle()
            }
            .padding(.top, 16)

            if isExpanded {
                LazyVStack(alignment: .leading, spacing: 16) {
                    ForEach(BacklinkGroups.groupUnlinked(refs), id: \.pageId) { group in
                        let title = controller.library[group.pageId]?.journalDay != nil
                            ? settings.dateFormat.format(group.pageTitle)
                            : group.pageTitle
                        VStack(alignment: .leading, spacing: 2) {
                            SourcePageLabel(title: title) {
                                controller.openPage(id: group.pageId)
                            }
                            .equatable()
                            ForEach(group.refs, id: \.blockId) { ref in
                                UnlinkedReferenceRow(
                                    ref: ref,
                                    onOpen: {
                                        controller.openBlock(id: ref.blockId)
                                    },
                                    onLink: {
                                        controller.linkUnlinkedReference(blockId: ref.blockId)
                                    }
                                )
                            }
                        }
                    }
                }
                .padding(.top, 12)
            }
        }
        .onChange(of: pageId) { _ in
            isExpanded = false
        }
    }
}

private struct UnlinkedSectionToggle: View {
    let count: Int
    @Binding var isExpanded: Bool
    let action: () -> Void
    @State private var isHovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text("Unlinked references")
                    .font(Typography.ui(TypeScale.meta, .medium))
                    .foregroundColor(isHovered ? Theme.textSecondary : Theme.textTertiary)
                Text("\(count)")
                    .font(Typography.ui(TypeScale.meta))
                    .foregroundColor(Theme.textTertiary)
                    .contentTransition(reduceMotion ? .identity : .numericText())
                ChevronIcon(expanded: isExpanded)
                    .foregroundColor(Theme.textTertiary)
            }
            .frame(height: 20)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .cursor(.pointingHand)
        .animation(Motion.hover, value: isHovered)
        .onHover { isHovered = $0 }
        .help(isExpanded ? "Hide unlinked references" : "Show unlinked references")
    }
}

private struct UnlinkedReferenceRow: View {
    let ref: FfiUnlinkedRef
    let onOpen: () -> Void
    let onLink: () -> Void
    @State private var isHovered = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Button(action: onOpen) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Circle()
                        .fill(Theme.bullet)
                        .frame(width: 4, height: 4)
                        .frame(width: 10)
                        .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
                    Text(InlineFormatter.format(ref.spans))
                        .font(Typography.ui(TypeScale.listRow))
                        .foregroundColor(Theme.textBody)
                        .lineSpacing(3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .cursor(.pointingHand)

            Button(action: onLink) {
                Text("Link")
                    .font(Typography.ui(TypeScale.label, .medium))
                    .foregroundColor(Theme.link)
                    .padding(.horizontal, 8)
                    .frame(height: 22)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Theme.elevated))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.elevatedBorder, lineWidth: 1))
            }
            .buttonStyle(PressButtonStyle(scale: 0.96))
            .cursor(.pointingHand)
            .opacity(isHovered ? 1 : 0)
            .animation(Motion.fast, value: isHovered)
            .help("Convert mention into a [[page link]]")
        }
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(isHovered ? Theme.hover : Color.clear)
                .padding(.horizontal, -8)
        )
        .onHover { isHovered = $0 }
    }
}
