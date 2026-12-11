import AppKit
import PithCore
import PithMacCore
import SwiftUI

private enum OutlinerSpace {
    static let name = "pithOutlinerViewport"
}

struct OutlinerView: View {
    @ObservedObject var controller: OutlinerController
    @ObservedObject var find: FindState
    @ObservedObject private var settings = AppSettings.shared
    let contentLeading: CGFloat
    let contentWidth: CGFloat
    @State private var renameDraft = ""
    @State private var rowRegistry = OutlinerRowRegistry()
    @State private var isTocPinnedOpen = false
    @State private var activeTocIndex = 0
    @State private var tocScrollRequest: (blockId: String, seq: UInt64)?
    @FocusState private var titleFieldFocused: Bool

    private var paneWidth: CGFloat {
        contentWidth + contentLeading * 2
    }

    private var tocHeadings: [TocHeading] {
        guard settings.showTableOfContents,
              controller.zoomedBlockId == nil,
              !controller.isJournalStream else {
            return []
        }
        if controller.isDocumentPage {
            guard let view = controller.document.view else { return [] }
            return PageTableOfContents.fromDocument(view: view)
        }
        return PageTableOfContents.fromOutline(rows: controller.rows)
    }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            VStack(spacing: 0) {
                ScrollViewReader { proxy in
                    ScrollView {
                        content
                            .frame(width: contentWidth, alignment: .leading)
                            .padding(.leading, contentLeading)
                            .padding(.top, EditorLayout.contentTop)
                            .padding(.bottom, 140)
                            .frame(maxWidth: .infinity, alignment: .topLeading)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                if controller.hasBlockSelection {
                                    controller.clearSelection()
                                } else if controller.focusedBlockId != nil {
                                    controller.blurFocus()
                                }
                            }
                    }
                    .coordinateSpace(name: OutlinerSpace.name)
                    .background(OutlinerContainerAnchor(registry: rowRegistry))
                    .overlay(alignment: .topLeading) {
                        BlockDragOverlay(
                            drag: controller.blockDrag,
                            contentLeading: contentLeading,
                            contentWidth: contentWidth
                        )
                    }
                    .onChange(of: controller.focusedBlockId) { newId in
                        guard let id = newId, !rowRegistry.reveal(id) else { return }
                        DispatchQueue.main.async {
                            guard controller.focusedBlockId == id, !rowRegistry.reveal(id) else { return }
                            proxy.scrollTo(id)
                        }
                    }
                    .onChange(of: controller.earlierRowsAnchor) { anchor in
                        if let anchor {
                            proxy.scrollTo(anchor.blockId, anchor: .top)
                        }
                    }
                    .onChange(of: find.revealRequest) { request in
                        guard let request, !rowRegistry.reveal(request.blockId) else { return }
                        DispatchQueue.main.async {
                            guard find.revealRequest == request, !rowRegistry.reveal(request.blockId) else { return }
                            proxy.scrollTo(request.blockId, anchor: .center)
                        }
                    }
                    .onChange(of: tocScrollRequest?.seq) { _ in
                        guard let request = tocScrollRequest else { return }
                        if !rowRegistry.reveal(request.blockId) {
                            proxy.scrollTo(request.blockId, anchor: .top)
                        }
                    }
                }
            }

            let headings = tocHeadings
            if MarkdownOutline.showsMinimap(paneWidth: paneWidth, headingCount: headings.count) {
                OutlineMinimap(
                    items: headings.map { OutlineMinimapItem(id: $0.id, level: $0.level, title: $0.title) },
                    activeIndex: min(activeTocIndex, max(headings.count - 1, 0)),
                    isPinnedOpen: $isTocPinnedOpen,
                    onSelect: { index in
                        guard headings.indices.contains(index) else { return }
                        activeTocIndex = index
                        isTocPinnedOpen = false
                        let heading = headings[index]
                        if let offset = heading.documentOffset {
                            controller.document.scroll(to: offset)
                        } else {
                            let nextSeq = (tocScrollRequest?.seq ?? 0) &+ 1
                            tocScrollRequest = (heading.blockId, nextSeq)
                        }
                    }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .padding(.leading, 14)
                .zIndex(4)
            }

            if find.isOpen {
                FindBar(controller: controller, find: find)
                    .padding(.top, 12)
                    .padding(.trailing, 24)
                    .transition(.opacity.combined(with: .move(edge: .top)))
                    .zIndex(5)
            }
        }
        .animation(Motion.fast, value: find.isOpen)
        .onChange(of: controller.focusedBlockId) { focusedId in
            let headings = tocHeadings
            if let focusedId, let idx = headings.firstIndex(where: { $0.blockId == focusedId }) {
                activeTocIndex = idx
            }
        }
        .onChange(of: controller.selectedPageId) { _ in
            activeTocIndex = 0
            isTocPinnedOpen = false
        }
        .keyScope(.screen) { handleKey($0) }
        .environment(\.openURL, OpenURLAction { url in
            if let action = BlockLinkURL.parse(url) {
                switch action {
                case let .page(pageId):
                    controller.openPage(id: pageId)
                case let .block(blockId):
                    controller.openBlock(id: blockId)
                case let .restore(pageId, title):
                    controller.requestRestorePage(id: pageId, title: title)
                }
                return .handled
            }
            if let pageId = InlineFormatter.pageId(from: url) {
                controller.openPage(id: pageId)
                return .handled
            }
            return .systemAction
        })
    }

    private func handleKey(_ stroke: KeyStroke) -> Bool {
        guard controller.hasBlockSelection else {
            guard controller.focusedBlockId == nil else { return false }
            switch (stroke.key, stroke.modifiers) {
            case (.down, []), (.returnKey, []):
                controller.ensureFirstBlockAndFocus()
                return true
            default:
                return false
            }
        }

        if let action = controller.shortcuts.action(matching: stroke, in: .selection) {
            switch action {
            case .cycleSelectedTasks:
                controller.cycleSelectedTasks()
            case .moveSelectionUp:
                controller.moveSelectedBlocks(up: true)
            case .moveSelectionDown:
                controller.moveSelectedBlocks(up: false)
            case .expandSelection:
                controller.expandSelection()
            default:
                return false
            }
            return true
        }

        switch (stroke.key, stroke.modifiers) {
        case (.escape, []):
            controller.clearSelection()
        case (.returnKey, []):
            controller.enterSelectedBlock()
        case (.backspace, []), (.forwardDelete, []):
            controller.deleteSelectedBlocks()
        case (.tab, []):
            controller.indentSelectedBlocks()
        case (.tab, .shift):
            controller.outdentSelectedBlocks()
        case (.up, []):
            controller.moveSelection(up: true)
        case (.down, []):
            controller.moveSelection(up: false)
        case (.right, []):
            controller.perform(.zoomIn)
        case (.left, []):
            controller.perform(.zoomOut)
        case (.up, .shift):
            controller.extendSelection(up: true)
        case (.down, .shift):
            controller.extendSelection(up: false)
        case (.character("c"), .command):
            copySelectedBlocks()
        case (.character("x"), .command):
            copySelectedBlocks()
            controller.deleteSelectedBlocks()
        default:
            return false
        }
        return true
    }

    private func copySelectedBlocks() {
        guard let markdown = controller.selectedBlocksMarkdown() else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(markdown, forType: .string)
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollActivityProbe(onScroll: { controller.noteScrolled() })
                .frame(width: 0, height: 0)
            if controller.zoomedBlockId != nil {
                ZoomTrailView(controller: controller)
                    .padding(.bottom, 18)
            } else {
                pageHeader
            }

            if controller.zoomedBlockId != nil {
                EmptyView()
            } else if let subtitle {
                Text(subtitle)
                    .font(Typography.ui(TypeScale.ui))
                    .foregroundColor(Theme.textTertiary)
                    .padding(.top, 6)
                    .padding(.bottom, 28)
            } else {
                Spacer().frame(height: 26)
            }

            if let error = controller.errorMessage {
                HStack(spacing: 8) {
                    Text(error)
                        .font(Typography.ui(TypeScale.meta))
                        .foregroundColor(Theme.danger)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button {
                        controller.errorMessage = nil
                    } label: {
                        ClearIcon()
                            .foregroundColor(Theme.danger)
                            .frame(width: 18, height: 18)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .cursor(.pointingHand)
                    .help("Dismiss error")
                    .accessibilityLabel("Dismiss error")
                }
                .padding(.bottom, 10)
            }

            if controller.isJournalStream {
                journalStream
            } else if controller.isDocumentPage {
                DocumentPage(controller: controller, session: controller.document, find: find, width: contentWidth)
                    .frame(width: contentWidth, alignment: .leading)
            } else if controller.rows.isEmpty {
                startWriting
            } else {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if controller.hasEarlierRows {
                        Button {
                            controller.loadEarlierRows()
                        } label: {
                            Text("Load earlier (\(controller.rowsAbove) above)")
                                .font(Typography.ui(TypeScale.meta, .medium))
                                .foregroundColor(Theme.textTertiary)
                                .padding(.vertical, 12)
                                .padding(.leading, 40)
                        }
                        .buttonStyle(.plain)
                        .onAppear { controller.autoLoad(.earlierRows) }
                    }
                    let bands = selectionBands
                    ForEach(controller.rows, id: \.id) { row in
                        outlineRow(row, bands: bands)
                    }
                    if controller.hasMoreRows {
                        Button {
                            controller.loadMoreRows()
                        } label: {
                            Text("Load more (\(controller.rowsBelow) remaining)")
                                .font(Typography.ui(TypeScale.meta, .medium))
                                .foregroundColor(Theme.textTertiary)
                                .padding(.vertical, 12)
                                .padding(.leading, 40)
                        }
                        .buttonStyle(.plain)
                        .onAppear { controller.autoLoad(.moreRows) }
                    }
                }
            }

            let showLinked = controller.currentPage?.showLinkedRefs ?? true
            if showLinked && !controller.linkedReferences.isEmpty {
                LinkedReferences(
                    groups: controller.linkedReferences,
                    totalCount: controller.linkedReferenceCount,
                    contentWidth: contentWidth,
                    accent: settings.accent,
                    showLinkBrackets: settings.showLinkBrackets,
                    taskMarkStyle: settings.taskMarkStyle,
                    dateFormat: settings.dateFormat,
                    controller: controller
                )
                .equatable()
                .padding(.top, 52)
            }

            if let pageId = controller.selectedPageId,
               controller.currentPage?.showUnlinkedRefs ?? true,
               !controller.isJournalStream,
               controller.zoomedBlockId == nil,
               controller.currentPage?.journalDay == nil {
                UnlinkedReferences(
                    controller: controller,
                    model: controller.unlinked,
                    pageId: pageId,
                    topPadding: (showLinked && !controller.linkedReferences.isEmpty) ? 24 : 52
                )
            }
        }
    }

    private var isRenaming: Bool {
        controller.isEditingTitle
    }

    private var startWriting: some View {
        Button {
            controller.ensureFirstBlockAndFocus()
        } label: {
            HStack(spacing: OutlineRow.textGap) {
                Circle().fill(Theme.bullet).frame(width: 5, height: 5).frame(width: OutlineRow.markerWidth)
                Text("Start writing…")
                    .font(Typography.ui(TypeScale.block))
                    .foregroundColor(Theme.textTertiary)
                Spacer()
            }
            .frame(height: 30)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)

    }

    private var selectionBands: [String: SelectionBandEdge] {
        guard !controller.selectedBlockIds.isEmpty else { return [:] }
        return SelectionBands.edges(rowIds: controller.rows.map(\.id), selected: controller.selectedBlockIds)
    }

    private var journalStream: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            let bands = selectionBands
            ForEach(Array(controller.journalSections.enumerated()), id: \.offset) { index, section in
                if index > 0 {
                    JournalHeading(title: settings.formatJournalTitle(section.title)) {
                        controller.openJournal(date: section.title)
                    }
                    .equatable()
                }
                if index == 0 && section.rowRange.isEmpty {
                    startWriting
                }
                ForEach(controller.rows[section.rowRange], id: \.id) { row in
                    outlineRow(row, bands: bands)
                }
            }
            if controller.hasOlderJournals {
                Text("Loading earlier days…")
                    .font(Typography.ui(TypeScale.meta))
                    .foregroundColor(Theme.textTertiary)
                    .padding(.top, 40)
                    .padding(.leading, 40)
                    .onAppear { controller.autoLoad(.olderJournals) }
                    .id(controller.journalStreamDays)
            }
        }
    }

    private func outlineRow(_ row: FfiFlatBlockRow, bands: [String: SelectionBandEdge]) -> some View {
        let isFocused = controller.focusedBlockId == row.id
        return OutlineRow(
            row: row,
            isFocused: isFocused,
            band: bands[row.id],
            cursorOffset: isFocused ? controller.requestedCursorOffset : nil,
            cursorSeq: isFocused ? controller.cursorRequestSeq : 0,
            completion: isFocused ? controller.completion : nil,
            findMatches: find.matches(in: row.id),
            activeFindOrdinal: find.activeOrdinal(in: row.id),
            accent: settings.accent,
            showLinkBrackets: settings.showLinkBrackets,
            taskMarkStyle: settings.taskMarkStyle,
            compactIndent: OutlineMetrics.isCompact(contentWidth: contentWidth),
            canToggleCollapse: controller.canToggleCollapse(row),
            contentLeading: contentLeading,
            contentWidth: contentWidth,
            isDragging: controller.blockDrag.isDragging,
            rowRegistry: rowRegistry,
            controller: controller
        )
        .equatable()
        .padding(.leading, -OutlineRow.disclosureWidth)
    }

    @ViewBuilder
    private var pageHeader: some View {
        HStack(alignment: .center, spacing: 10) {
            if isRenaming {
                TextField(controller.isNewUnsavedPage ? (controller.pageTitle ?? "Untitled") : "Page title", text: $renameDraft)
                    .textFieldStyle(.plain)
                    .focused($titleFieldFocused)
                    .onAppear {
                        renameDraft = controller.isNewUnsavedPage ? "" : (controller.pageTitle ?? "")
                        titleFieldFocused = true
                    }
                    .font(Typography.ui(28, .semibold))
                    .foregroundColor(Theme.textStrong)
                    .onSubmit {
                        controller.endTitleEdit()
                        controller.renameCurrentPage(to: renameDraft)
                    }
                    .onExitCommand { controller.endTitleEdit() }
            } else if controller.isJournalStream {
                JournalTitleButton(title: settings.formatJournalTitle(controller.pageTitle ?? controller.todayTitle)) {
                    controller.openJournal(date: controller.todayTitle)
                }
            } else {
                Text(controller.isShowingJournal ? settings.formatJournalTitle(controller.pageTitle ?? "") : (controller.pageTitle ?? ""))
                    .font(Typography.ui(28, .semibold))
                    .tracking(-0.4)
                    .foregroundColor(Theme.textStrong)
                    .accessibilityAddTraits(.isHeader)
                    .help(controller.isShowingJournal ? "" : "Double-click to rename")
                    .onTapGesture(count: 2) {
                        controller.beginTitleEdit()
                    }
            }

            Spacer(minLength: 0)
        }
    }

    private var subtitle: String? {
        var parts: [String] = []
        if controller.isShowingToday {
            parts.append("Today")
        }
        if controller.currentPage?.showLinkedRefs ?? true, controller.linkedReferenceCount > 0 {
            let count = controller.linkedReferenceCount
            parts.append(count == 1 ? "1 linked reference" : "\(count) linked references")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

private struct OutlineRow: View, Equatable {
    let row: FfiFlatBlockRow
    let isFocused: Bool
    let band: SelectionBandEdge?
    let cursorOffset: Int?
    let cursorSeq: UInt64
    let completion: CompletionState?
    let findMatches: [FfiPageMatch]
    let activeFindOrdinal: Int?
    let accent: AccentPalette
    let showLinkBrackets: Bool
    let taskMarkStyle: TaskMarkStyle
    let compactIndent: Bool
    let canToggleCollapse: Bool
    let contentLeading: CGFloat
    let contentWidth: CGFloat
    let isDragging: Bool
    let rowRegistry: OutlinerRowRegistry
    let controller: OutlinerController

    static func == (lhs: OutlineRow, rhs: OutlineRow) -> Bool {
        lhs.row == rhs.row
            && lhs.isFocused == rhs.isFocused
            && lhs.band == rhs.band
            && lhs.cursorOffset == rhs.cursorOffset
            && lhs.cursorSeq == rhs.cursorSeq
            && lhs.completion == rhs.completion
            && lhs.findMatches == rhs.findMatches
            && lhs.activeFindOrdinal == rhs.activeFindOrdinal
            && lhs.accent == rhs.accent
            && lhs.showLinkBrackets == rhs.showLinkBrackets
            && lhs.taskMarkStyle == rhs.taskMarkStyle
            && lhs.compactIndent == rhs.compactIndent
            && lhs.canToggleCollapse == rhs.canToggleCollapse
            && lhs.contentLeading == rhs.contentLeading
            && lhs.contentWidth == rhs.contentWidth
            && lhs.isDragging == rhs.isDragging
            && lhs.rowRegistry === rhs.rowRegistry
            && lhs.controller === rhs.controller
    }
    @State private var isHovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let indent = OutlineMetrics.indent
    static let compactIndentStep = OutlineMetrics.compactIndentStep
    static let disclosureWidth: CGFloat = 14
    static let markerWidth = OutlineMetrics.markerWidth
    static let textGap = OutlineMetrics.textGap
    static let gutter: CGFloat = disclosureWidth + markerWidth + textGap
    private static let guideX: CGFloat = 22.5
    private static let rowPadding: CGFloat = 2

    private var effectiveIndent: CGFloat {
        compactIndent ? Self.compactIndentStep : Self.indent
    }

    private var visualDepth: UInt32 {
        compactIndent ? min(row.depth, 5) : row.depth
    }

    var body: some View {
        let presentation = BlockPresentation.runs(row.display, showLinkBrackets: showLinkBrackets)

        HStack(alignment: .top, spacing: 0) {
            disclosure
                .frame(width: Self.disclosureWidth, height: markerHeight)
            marker(presentation.status)
                .frame(width: Self.markerWidth, height: markerHeight)
                .highPriorityGesture(blockDragGesture)
            blockBody(
                presentation: presentation,
                findMatches: findMatches,
                activeFindOrdinal: activeFindOrdinal
            )
            .padding(.leading, Self.textGap)
            if let rollup = row.taskRollup, !isFocused {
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
            if band != nil || hasGuides {
                ZStack(alignment: .topLeading) {
                    if let band {
                        SelectionBandShape(roundsTop: band.roundsTop, roundsBottom: band.roundsBottom)
                            .fill(Theme.selected)
                            .padding(.horizontal, -6)
                            .padding(.top, band.roundsTop ? 0 : -0.5)
                            .padding(.bottom, band.roundsBottom ? 0 : -0.5)
                    }
                    if hasGuides {
                        guides
                    }
                }
            }
            if isDragging {
                GeometryReader { proxy in
                    Color.clear
                        .onAppear {
                            rowRegistry.registerFrame(proxy.frame(in: .named(OutlinerSpace.name)), for: row.id)
                        }
                        .onChange(of: proxy.frame(in: .named(OutlinerSpace.name))) { rect in
                            rowRegistry.registerFrame(rect, for: row.id)
                        }
                }
            }
        }
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .contextMenu {
            Button("Zoom In") { controller.zoom(into: row.id) }
                .dynamicShortcut(.zoomIn, in: controller.shortcuts)
            OpenElsewhereButtons(noun: "Zoom", open: controller.openElsewhere.map { open in { open(.zoom(row.id), $0) } })
            if canToggleCollapse {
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

    private var markerHeight: CGFloat {
        guard !isFocused else { return BlockStyle.lineHeight }
        switch row.kind {
        case let .heading(level):
            return level == 1 ? 30 : (level == 2 ? 26 : BlockStyle.lineHeight)
        default:
            return BlockStyle.lineHeight
        }
    }

    private var topPadding: CGFloat {
        guard !isFocused else { return Self.rowPadding }
        switch row.kind {
        case let .heading(level):
            return level == 1 ? 12 : (level == 2 ? 8 : Self.rowPadding)
        default:
            return Self.rowPadding
        }
    }

    @ViewBuilder
    private func blockBody(
        presentation: (status: TaskStatus?, runs: [DisplayRun]),
        findMatches: [FfiPageMatch],
        activeFindOrdinal: Int?
    ) -> some View {
        if !isFocused, case .divider = row.kind {
            DividerBlockView {
                controller.focusBlock(row.id)
            }
        } else if !isFocused, case let .codeBlock(language, code) = row.kind {
            CodeBlockCard(language: language, code: code) {
                controller.focusBlock(row.id)
            }
        } else {
            VStack(alignment: .leading, spacing: 6) {
                if isFocused {
                    let editor = BlockTextView(
                        blockId: row.id,
                        isEditing: true,
                        accent: accent,
                        display: BlockStyle.display(
                            presentation.runs,
                            closed: presentation.status?.isClosed ?? false,
                            kind: row.kind,
                            findMatches: findMatches,
                            activeFindOrdinal: activeFindOrdinal
                        ),
                        runs: presentation.runs,
                        text: Binding(get: { controller.draftText }, set: { controller.draftText = $0 }),
                        requestedCursorOffset: cursorOffset,
                        cursorRequestSeq: cursorSeq,
                        onActivate: { controller.focusBlock(row.id, cursorOffset: $0) },
                        onActivateForMouse: { controller.focusBlock(row.id, cursorOffset: $0, preserveSelection: true) },
                        onCrossBlockDrag: { windowPoint, event in
                            rowRegistry.autoscroll(with: event)
                            if let targetId = rowRegistry.blockId(atWindowPoint: windowPoint, rows: controller.rows) {
                                controller.selectBlockRange(from: row.id, to: targetId)
                            }
                        },
                        onShiftClick: { controller.shiftClickBlock(row.id) },
                        onOpenPage: { controller.openPage(id: $0) },
                        onRestoreDeletedPage: { controller.requestRestorePage(id: $0, title: $1) },
                        onOpenBlockRef: { controller.openBlock(id: $0) },
                        onHoverPreview: { target in
                            switch target {
                            case let .page(pageId): return controller.previewPage(id: pageId)
                            case let .block(blockId): return controller.previewBlock(id: blockId)
                            }
                        },
                        onTextChange: { text, composing, caret in
                            controller.updateDraft(blockId: row.id, text: text, isComposing: composing, caret: caret)
                        },
                        onCaretChange: { caret in
                            controller.updateCaret(blockId: row.id, caret: caret)
                        },
                        onReturn: { controller.handleReturn(at: $0) },
                        onCycleTask: { controller.cycleTask(caret: $0) },
                        onBackspaceAtStart: { controller.handleBackspaceAtStart() },
                        onDeleteForwardAtEnd: { controller.handleDeleteForwardAtEnd() },
                        onTab: { controller.indentFocusedBlock() },
                        onShiftTab: { controller.outdentFocusedBlock() },
                        onMoveUp: { controller.moveFocusUp(column: $0) },
                        onMoveDown: { controller.moveFocusDown(column: $0) },
                        onMoveLeftAtStart: { controller.moveFocusToPreviousEnd() },
                        onMoveRightAtEnd: { controller.moveFocusToNextStart() },
                        onExtendSelectionUp: { controller.extendSelection(up: true) },
                        onExtendSelectionDown: { controller.extendSelection(up: false) },
                        onSelectAllBeyondText: { controller.expandSelection() },
                        onEscape: { controller.selectBlockFromFocus() },
                        completion: completion,
                        onCompletionMove: { controller.moveCompletion($0) },
                        onCompletionAccept: { controller.acceptCompletion(at: $0) },
                        onCompletionDismiss: { controller.dismissCompletion() },
                        onMoveBlock: { controller.moveFocusedBlock(up: $0, caret: $1) },
                        onToggleCollapse: { controller.toggleFocusedCollapse(caret: $0) },
                        onCopyMarkdown: {
                            guard let markdown = controller.focusedBlockMarkdown() else { return }
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(markdown, forType: .string)
                        },
                        onPaste: { controller.paste($0, selectionStart: $1, selectionEnd: $2) },
                        shortcuts: controller.shortcuts,
                        rowRegistry: rowRegistry
                    )
                    editor
                } else if !presentation.runs.isEmpty || row.props.isEmpty {
                    let available = max(120, contentWidth - CGFloat(visualDepth) * effectiveIndent - Self.markerWidth - Self.textGap)
                    let reader = BlockReadView(
                        runs: presentation.runs,
                        closed: presentation.status?.isClosed ?? false,
                        kind: row.kind,
                        findMatches: findMatches,
                        activeFindOrdinal: activeFindOrdinal,
                        accent: accent,
                        minHeight: markerHeight,
                        availableWidth: available,
                        onActivate: { controller.focusBlock(row.id, cursorOffset: $0) },
                        onShiftClick: { controller.shiftClickBlock(row.id) }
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

                if !isFocused, !row.props.isEmpty {
                    PropertyChipsRow(props: row.props) {
                        controller.focusBlock(row.id)
                    }
                }
            }
        }
    }

    private var hasGuides: Bool {
        row.depth > 0 || (row.hasChildren && !row.collapsed)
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
                    .padding(.top, Self.rowPadding + BlockStyle.lineHeight / 2 + 7)
                    .offset(x: CGFloat(visualDepth) * effectiveIndent + Self.guideX)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    @ViewBuilder
    private var disclosure: some View {
        if canToggleCollapse {
            Button {
                controller.toggleCollapse(row.id)
            } label: {
                ChevronIcon(expanded: !row.collapsed)
                    .foregroundColor(Theme.textTertiary)
                    .frame(width: 14, height: BlockStyle.lineHeight)
                    .contentShape(Rectangle())
                    .opacity(isHovered ? 1 : 0)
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

    private var blockDragGesture: some Gesture {
        DragGesture(minimumDistance: 5)
            .onChanged { _ in
                guard let window = NSApp.keyWindow else { return }
                let windowPoint = window.convertPoint(fromScreen: NSEvent.mouseLocation)
                guard let point = rowRegistry.containerPoint(fromWindowPoint: windowPoint) else { return }
                if !controller.blockDrag.isDragging {
                    let ids = controller.dragIds(startingAt: row.id)
                    let preview: String
                    if ids.count > 1 {
                        preview = "\(ids.count) blocks"
                    } else {
                        let firstLine = row.renderedContent
                            .split(separator: "\n", maxSplits: 1)
                            .first
                            .map(String.init) ?? ""
                        preview = firstLine.isEmpty ? "Empty block" : firstLine
                    }
                    controller.blockDrag.begin(ids: ids, previewTitle: preview, at: point)
                }
                if let event = NSApp.currentEvent {
                    rowRegistry.autoscroll(with: event)
                }
                let geometries = rowRegistry.geometries(for: controller.rows)
                let resolved = BlockDropResolver.resolve(
                    pointerY: point.y,
                    pointerX: point.x,
                    rows: geometries,
                    draggedIds: controller.blockDrag.draggedIds,
                    contentLeadingX: contentLeading,
                    indentStep: effectiveIndent,
                    compactIndent: compactIndent,
                    allRows: controller.rows.map(DropTreeRow.init),
                    zoomedRootId: controller.zoomedBlockId
                )
                controller.blockDrag.update(target: resolved, at: point)
            }
            .onEnded { _ in
                if let target = controller.blockDrag.dropTarget {
                    let ids = controller.dragIds(startingAt: row.id)
                    controller.dropBlocks(ids, targetId: target.targetId, placement: target.placement)
                }
                controller.blockDrag.reset()
            }
    }
}

struct StatusIcon: View {
    let status: TaskStatus
    var progress: Double = 0
    var style: TaskMarkStyle = .arc
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TaskMark(status: status, progress: progress, style: style)
            .foregroundColor(Self.color(status))
            .scaleEffect(!reduceMotion && status == .done ? 1.04 : 1.0)
            .animation(Motion.pop, value: status)
            .accessibilityLabel(label)
    }

    static func color(_ status: TaskStatus) -> Color {
        switch status {
        case .todo, .canceled: return Theme.textTertiary
        case .waiting: return Theme.textSecondary
        case .doing: return Theme.inProgress
        case .done: return Theme.done
        }
    }

    private var label: String {
        switch status {
        case .todo: return "To do"
        case .doing: return "In progress, \(Int((progress * 100).rounded())) percent"
        case .waiting: return "Waiting"
        case .done: return "Done"
        case .canceled: return "Canceled"
        }
    }
}

struct RollupChip: View {
    let rollup: FfiTaskRollup

    private var isComplete: Bool {
        rollup.total > 0 && rollup.done == rollup.total
    }

    var body: some View {
        HStack(spacing: 6) {
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.guide)
                Capsule()
                    .fill(isComplete ? Theme.done : Theme.inProgress)
                    .frame(width: 24 * CGFloat(rollup.done) / CGFloat(max(rollup.total, 1)))
            }
            .frame(width: 24, height: 3)
            Text("\(rollup.done)/\(rollup.total)")
                .font(Typography.ui(TypeScale.meta, .medium))
                .monospacedDigit()
                .foregroundColor(isComplete ? Theme.done : Theme.textTertiary)
        }
        .padding(.horizontal, 8)
        .frame(height: 20)
        .background(Capsule().fill(Theme.hover))
        .animation(Motion.morph, value: rollup.done)
        .accessibilityLabel("\(rollup.done) of \(rollup.total) subtasks done")
    }
}

private struct ZoomTrailView: View {
    @ObservedObject var controller: OutlinerController

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(ZoomTrail.items(controller.breadcrumb, maxVisible: 4).enumerated()), id: \.offset) { index, item in
                if index > 0 {
                    ChevronIcon(expanded: false)
                        .foregroundColor(Theme.bullet)
                        .frame(width: 14)
                        .accessibilityHidden(true)
                }
                switch item {
                case let .crumb(crumb):
                    TrailButton(label: crumb.label) { controller.zoomOut(to: crumb) }
                case let .hidden(crumbs):
                    Menu {
                        ForEach(Array(crumbs.enumerated()), id: \.offset) { _, crumb in
                            Button(crumb.label) { controller.zoomOut(to: crumb) }
                        }
                    } label: {
                        Text("…")
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .foregroundColor(Theme.textTertiary)
                    .accessibilityLabel("More parent blocks")
                }
            }
        }
        .font(Typography.ui(TypeScale.ui))
        .padding(.leading, -6)
    }
}

private struct TrailButton: View {
    let label: String
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Text(label)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: 180, alignment: .leading)
                .foregroundColor(isHovered ? Theme.textPrimary : Theme.textTertiary)
                .padding(.horizontal, 6)
                .frame(height: 24)
                .background(RoundedRectangle(cornerRadius: 5).fill(isHovered ? Theme.hover : Color.clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .cursor(.pointingHand)
        .animation(Motion.hover, value: isHovered)
        .onHover { isHovered = $0 }
    }
}

private struct JournalHeading: View, Equatable {
    let title: String
    let action: () -> Void
    @State private var isHovered = false

    static func == (lhs: JournalHeading, rhs: JournalHeading) -> Bool {
        lhs.title == rhs.title
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Rectangle()
                .fill(Theme.divider)
                .frame(height: 1)
                .padding(.bottom, 40)
            Button(action: action) {
                Text(title)
                    .font(Typography.ui(TypeScale.sectionTitle, .semibold))
                    .tracking(-0.3)
                    .foregroundColor(isHovered ? Theme.textStrong : Theme.textPrimary)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .cursor(.pointingHand)
            .onHover { isHovered = $0 }
            .help("Open \(title)")
            .accessibilityAddTraits(.isHeader)
            .padding(.bottom, 16)
        }
        .padding(.top, 40)
    }
}

private struct JournalTitleButton: View {
    let title: String
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(Typography.ui(28, .semibold))
                .tracking(-0.4)
                .foregroundColor(isHovered ? Theme.textPrimary : Theme.textStrong)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help("Open \(title)")
    }
}

struct SelectionBandShape: Shape {
    let roundsTop: Bool
    let roundsBottom: Bool
    var radius: CGFloat = 6

    func path(in rect: CGRect) -> Path {
        let top = roundsTop ? min(radius, rect.height / 2) : 0
        let bottom = roundsBottom ? min(radius, rect.height / 2) : 0
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + top, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - top, y: rect.minY))
        path.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.minY), tangent2End: CGPoint(x: rect.maxX, y: rect.minY + top), radius: top)
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - bottom))
        path.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.maxY), tangent2End: CGPoint(x: rect.maxX - bottom, y: rect.maxY), radius: bottom)
        path.addLine(to: CGPoint(x: rect.minX + bottom, y: rect.maxY))
        path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.maxY), tangent2End: CGPoint(x: rect.minX, y: rect.maxY - bottom), radius: bottom)
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + top))
        path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.minY), tangent2End: CGPoint(x: rect.minX + top, y: rect.minY), radius: top)
        path.closeSubpath()
        return path
    }
}

private struct BlockDragOverlay: View {
    @ObservedObject var drag: BlockDragState
    let contentLeading: CGFloat
    let contentWidth: CGFloat

    var body: some View {
        ZStack(alignment: .topLeading) {
            if drag.isDragging {
                if let target = drag.dropTarget {
                    let compact = OutlineMetrics.isCompact(contentWidth: contentWidth)
                    let indentStep = OutlineMetrics.indentStep(contentWidth: contentWidth)
                    let visualDepth = compact ? min(target.indicatorDepth, 5) : target.indicatorDepth
                    let x = contentLeading + CGFloat(visualDepth) * indentStep
                    let lineWidth = max(24, contentLeading + contentWidth - x)

                    HStack(spacing: 0) {
                        Circle()
                            .fill(Theme.accent)
                            .frame(width: 6, height: 6)
                        Rectangle()
                            .fill(Theme.accent)
                            .frame(width: max(18, lineWidth - 6), height: 2)
                    }
                    .padding(.leading, x - 3)
                    .padding(.top, max(0, target.indicatorY - 3))
                }

                Text(drag.previewTitle)
                    .font(Typography.ui(TypeScale.ui))
                    .foregroundColor(Theme.textPrimary)
                    .lineLimit(1)
                    .frame(maxWidth: 260, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 6)
                            .fill(Theme.elevated)
                            .overlay(
                                RoundedRectangle(cornerRadius: 6)
                                    .stroke(Theme.elevatedBorder, lineWidth: 1)
                            )
                    )
                    .padding(.leading, max(12, drag.pointerInContainer.x + 14))
                    .padding(.top, max(12, drag.pointerInContainer.y - 12))
            }
        }
        .allowsHitTesting(false)
    }
}
