import PithCore
import PithMacCore
import SwiftUI

struct Sidebar: View {
    @ObservedObject var controller: OutlinerController
    @ObservedObject var shortcuts: ShortcutStore
    @ObservedObject var sidebarStore: SidebarStore = .shared
    @ObservedObject var tags: TaskTagsModel
    @ObservedObject var sync: SyncStateModel
    @ObservedObject private var settings = AppSettings.shared
    @Binding var showSearch: Bool
    @Namespace private var selectionNamespace

    @State private var showAllFavorites = false
    @State private var showQuietTags = false
    @State private var isCreatingSection = false
    @State private var newSectionTitle = ""
    @State private var pendingPageForNewSection: String? = nil
    @State private var renamingSectionId: UUID? = nil
    @State private var renameDraft = ""
    @FocusState private var newSectionFocused: Bool
    @FocusState private var renameSectionFocused: Bool

    private var destination: SidebarDestination? {
        controller.sidebarDestination
    }

    private var visibleFavorites: [FfiPage] {
        let all = controller.favoritePages
        if showAllFavorites || sidebarStore.favoritesPreviewLimit <= 0 || all.count <= sidebarStore.favoritesPreviewLimit {
            return all
        }
        return Array(all.prefix(sidebarStore.favoritesPreviewLimit))
    }

    private var hiddenFavoritesCount: Int {
        max(0, controller.favoritePages.count - visibleFavorites.count)
    }

    var body: some View {
        let recentItems = sidebarStore.recentItems(in: controller.library)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                SearchFieldButton(shortcut: shortcuts.displayString(for: .openPalette)) {
                    withAnimation(Motion.pop) { showSearch = true }
                }
                NewPageIconButton {
                    controller.createNewBlankPage()
                }
            }
            .padding(.bottom, 12)

            VStack(spacing: 1) {
                SidebarNavItem(
                    title: "Journals",
                    shortcut: shortcuts.displayString(for: .openJournals),
                    isSelected: destination == .journals,
                    selectionNamespace: selectionNamespace
                ) {
                    TodayIcon()
                } action: {
                    controller.openTodayJournal()
                }
                .contextMenu {
                    OpenElsewhereButtons(noun: "Open", open: controller.openElsewhere.map { open in { open(.journals, $0) } })
                }
                SidebarNavItem(
                    title: "All pages",
                    shortcut: shortcuts.displayString(for: .openAllPages),
                    isSelected: destination == .allPages,
                    selectionNamespace: selectionNamespace
                ) {
                    PagesIcon()
                } action: {
                    controller.showAllPages()
                }
                .contextMenu {
                    OpenElsewhereButtons(noun: "Open", open: controller.openElsewhere.map { open in { open(.screen(.allPages), $0) } })
                }
                SidebarNavItem(
                    title: "Tasks",
                    shortcut: shortcuts.displayString(for: .openTasks),
                    count: tags.counts.open,
                    countIsActive: tags.counts.doing > 0,
                    isSelected: destination == .tasks,
                    selectionNamespace: selectionNamespace
                ) {
                    InProgressIcon()
                } action: {
                    controller.showTasks(.open)
                }
                .contextMenu {
                    OpenElsewhereButtons(noun: "Open", open: controller.openElsewhere.map { open in { open(.screen(.tasks(.open)), $0) } })
                }
            }
            .padding(.bottom, 8)

            SectionsDivider {
                beginNewSection()
            }

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    tagsSection
                    favoritesSection

                    ForEach(Array(sidebarStore.sections.enumerated()), id: \.element.id) { index, section in
                        customSection(section, index: index)
                    }

                    if isCreatingSection {
                        newSectionEditor
                    }

                    if sidebarStore.showRecent && !recentItems.isEmpty {
                        recentSection(recentItems)
                    }
                }
                .padding(.bottom, 12)
            }
            .frame(maxHeight: .infinity)
            .contextMenu {
                Button("New Section…") {
                    beginNewSection()
                }
            }

            Rectangle()
                .fill(Theme.divider)
                .frame(height: 1)
                .padding(.top, 4)
                .padding(.bottom, 8)

            VStack(spacing: 1) {
                if sync.phase != .disabled {
                    SidebarSyncStatusRow(phase: sync.phase, conflictCount: sync.conflicts.count) {
                        controller.showSettings()
                    }
                }
                SidebarNavItem(
                    title: "Shortcuts",
                    shortcut: shortcuts.displayString(for: .openShortcuts),
                    isSelected: destination == .shortcuts,
                    selectionNamespace: selectionNamespace
                ) {
                    KeyboardIcon()
                } action: {
                    controller.showShortcuts()
                }
                .contextMenu {
                    OpenElsewhereButtons(noun: "Open", open: controller.openElsewhere.map { open in { open(.screen(.shortcuts), $0) } })
                }
                SidebarNavItem(
                    title: "Settings",
                    shortcut: shortcuts.displayString(for: .openSettings),
                    isSelected: destination == .settings,
                    selectionNamespace: selectionNamespace
                ) {
                    SettingsIcon()
                } action: {
                    controller.showSettings()
                }
                .contextMenu {
                    OpenElsewhereButtons(noun: "Open", open: controller.openElsewhere.map { open in { open(.screen(.settings), $0) } })
                }
            }
            .padding(.bottom, 12)
        }
        .padding(.top, 12)
        .padding(.horizontal, SidebarMetrics.outerInset)
        .animation(Motion.morph, value: destination)
        .overlay {
            if Blueprint.isOn {
                let rail = SidebarMetrics.outerInset + SidebarMetrics.rowInset
                BlueprintGuides(xs: [
                    rail,
                    rail + SidebarMetrics.iconWidth / 2,
                    SidebarMetrics.outerInset + SidebarMetrics.textRail,
                ])
            }
        }
    }

    @ViewBuilder
    private var tagsSection: some View {
        let rows = TagSidebarRows(tags.tags)
        CollapsibleSectionHeader(
            title: "Tags",
            count: tags.tags.count,
            isCollapsed: sidebarStore.tagsCollapsed,
            onToggle: {
                withAnimation(Motion.fast) {
                    sidebarStore.tagsCollapsed.toggle()
                }
            },
            onAdd: {
                withAnimation(Motion.fast) { sidebarStore.tagsCollapsed = false }
                controller.beginAddingTag()
            },
            addHelp: "Add a tag to the sidebar"
        ) {
            HashIcon()
        }

        if !sidebarStore.tagsCollapsed {
            if controller.isAddingTag {
                TagAddField(
                    suggestions: { controller.tagSuggestions($0) },
                    onAdd: { controller.addTag(named: $0) },
                    onCancel: { controller.cancelAddingTag() }
                )
            }
            if tags.tags.isEmpty {
                if !controller.isAddingTag {
                    SidebarSubtleActionRow(title: "Add a tag", showPlus: true) {
                        controller.beginAddingTag()
                    }
                }
            } else {
                VStack(spacing: 1) {
                    ForEach(rows.active, id: \.page.id) { tag in
                        tagItem(tag)
                    }
                    if !rows.quiet.isEmpty {
                        if showQuietTags {
                            ForEach(rows.quiet, id: \.page.id) { tag in
                                tagItem(tag)
                            }
                        }
                        SidebarSubtleActionRow(
                            title: showQuietTags ? "Hide quiet tags" : "Quiet · \(rows.quiet.count)",
                            leadingInset: SidebarMetrics.nestedInset
                        ) {
                            withAnimation(Motion.fast) { showQuietTags.toggle() }
                        }
                    }
                }
                .animation(Motion.morph, value: rows.active.map(\.page.id))
                if !controller.isAddingTag {
                    SidebarSubtleActionRow(title: "Add tag", showPlus: true) {
                        controller.beginAddingTag()
                    }
                }
            }
        }
    }

    private func tagItem(_ tag: FfiTrackedTag) -> some View {
        SidebarTagItem(
            tag: tag,
            style: settings.taskMarkStyle,
            isSelected: destination == .tag(tag.page.id),
            selectionNamespace: selectionNamespace,
            onOpen: { controller.showTasks(.tag(tag.page.id)) },
            onOpenPage: { controller.selectPage(tag.page.id) },
            onSetDefault: { controller.setDefaultTag(tag.page.id) },
            onUntrack: { controller.setTagTracked(tag.page.id, false) }
        )
    }

    @ViewBuilder
    private var favoritesSection: some View {
        CollapsibleSectionHeader(
            title: "Favorites",
            count: controller.favoritePages.count,
            isCollapsed: sidebarStore.favoritesCollapsed,
            onToggle: {
                withAnimation(Motion.fast) {
                    sidebarStore.favoritesCollapsed.toggle()
                }
            }
        ) {
            StarIcon(filled: false)
        }

        if !sidebarStore.favoritesCollapsed {
            if controller.favoritePages.isEmpty {
                Text("Star a page to pin it here")
                    .font(Typography.ui(TypeScale.meta))
                    .foregroundColor(Theme.textTertiary)
                    .padding(.leading, SidebarMetrics.nestedInset)
                    .frame(height: 24)
            } else {
                pageList(visibleFavorites, section: nil)
                    .animation(Motion.morph, value: visibleFavorites.map(\.id))

                if hiddenFavoritesCount > 0 {
                    SidebarSubtleActionRow(title: "Show \(hiddenFavoritesCount) more", leadingInset: SidebarMetrics.nestedInset) {
                        withAnimation(Motion.fast) { showAllFavorites = true }
                    }
                } else if showAllFavorites && controller.favoritePages.count > sidebarStore.favoritesPreviewLimit {
                    SidebarSubtleActionRow(title: "Show less", leadingInset: SidebarMetrics.nestedInset) {
                        withAnimation(Motion.fast) { showAllFavorites = false }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func customSection(_ section: SidebarSection, index: Int) -> some View {
        let pages = sidebarStore.pages(for: section, in: controller.library)
        let otherSections = sidebarStore.sections.filter { $0.id != section.id }

        if renamingSectionId == section.id {
            SectionTitleField(placeholder: "Section name", text: $renameDraft, isFocused: $renameSectionFocused) {
                sidebarStore.renameSection(section.id, to: renameDraft)
                renamingSectionId = nil
            } onCancel: {
                renamingSectionId = nil
            }
        } else {
            CollapsibleSectionHeader(
                title: section.title,
                count: pages.count,
                isCollapsed: section.isCollapsed,
                onToggle: {
                    withAnimation(Motion.fast) {
                        sidebarStore.toggleCollapsed(section.id)
                    }
                }
            ) {
                PagesIcon()
            }
            .contextMenu {
                Button("Rename Section") {
                    renameDraft = section.title
                    renamingSectionId = section.id
                }
                if index > 0 {
                    Button("Move Up") {
                        withAnimation(Motion.morph) { sidebarStore.moveSection(section.id, up: true) }
                    }
                }
                if index + 1 < sidebarStore.sections.count {
                    Button("Move Down") {
                        withAnimation(Motion.morph) { sidebarStore.moveSection(section.id, up: false) }
                    }
                }
                if !otherSections.isEmpty {
                    Menu("Merge into") {
                        ForEach(otherSections) { target in
                            Button(target.title) {
                                withAnimation(Motion.morph) {
                                    sidebarStore.mergeSection(section.id, into: target.id)
                                }
                            }
                        }
                    }
                }
                Divider()
                Button("Delete Section", role: .destructive) {
                    withAnimation(Motion.fast) { sidebarStore.deleteSection(section.id) }
                }
            }
        }

        if !section.isCollapsed {
            if pages.isEmpty {
                Text("Right-click a page to add")
                    .font(Typography.ui(TypeScale.meta))
                    .foregroundColor(Theme.textTertiary)
                    .padding(.leading, SidebarMetrics.nestedInset)
                    .frame(height: 24)
            } else {
                pageList(pages, section: section)
            }
        }
    }

    @ViewBuilder
    private func recentSection(_ recentItems: [RecentItem]) -> some View {
        CollapsibleSectionHeader(
            title: "Recent",
            count: recentItems.count,
            isCollapsed: sidebarStore.recentCollapsed,
            onToggle: {
                withAnimation(Motion.fast) {
                    sidebarStore.recentCollapsed.toggle()
                }
            }
        ) {
            ClockIcon()
        }
        .contextMenu {
            Button("Hide Recent Section") {
                withAnimation(Motion.fast) { sidebarStore.showRecent = false }
            }
        }

        if !sidebarStore.recentCollapsed {
            VStack(spacing: 1) {
                ForEach(recentItems) { item in
                    switch item {
                    case let .page(page):
                        pageItem(page, section: nil)
                    case let .file(file):
                        SidebarRecentFileItem(
                            file: file,
                            isSelected: destination == .file(file.path),
                            selectionNamespace: selectionNamespace,
                            onOpen: { controller.openFile(path: file.path) },
                            onOpenElsewhere: controller.openElsewhere.map { open in { open(.screen(.file(file.path)), $0) } },
                            onReveal: { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: file.path)]) },
                            onCopyPath: {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(file.path, forType: .string)
                            },
                            onRemove: {
                                withAnimation(Motion.fast) {
                                    sidebarStore.removeRecentFile(file.path)
                                }
                            }
                        )
                    }
                }
            }
        }
    }

    private var newSectionEditor: some View {
        SectionTitleField(placeholder: "New section", text: $newSectionTitle, isFocused: $newSectionFocused) {
            commitNewSection()
        } onCancel: {
            cancelNewSection()
        }
        .transition(.opacity)
    }

    private func beginNewSection(initialPageId: String? = nil) {
        pendingPageForNewSection = initialPageId
        newSectionTitle = ""
        withAnimation(Motion.fast) {
            isCreatingSection = true
        }
    }

    private func commitNewSection() {
        let pageId = pendingPageForNewSection
        if sidebarStore.createSection(title: newSectionTitle, initialPageId: pageId) != nil {
            newSectionTitle = ""
            pendingPageForNewSection = nil
            isCreatingSection = false
        } else {
            cancelNewSection()
        }
    }

    private func cancelNewSection() {
        newSectionTitle = ""
        pendingPageForNewSection = nil
        isCreatingSection = false
    }

    private func pageList(_ pages: [FfiPage], section: SidebarSection?) -> some View {
        VStack(spacing: 1) {
            ForEach(pages, id: \.id) { page in
                pageItem(page, section: section)
            }
        }
    }

    private func pageItem(_ page: FfiPage, section: SidebarSection?) -> some View {
        SidebarPageItem(
            page: page,
            dateFormat: settings.dateFormat,
            section: section,
            allSections: sidebarStore.sections,
            sidebarStore: sidebarStore,
            isSelected: destination == .page(page.id),
            selectionNamespace: selectionNamespace,
            onOpen: { controller.selectPage(page.id) },
            onOpenElsewhere: controller.openElsewhere.map { open in { open(.page(page.id), $0) } },
            onToggleFavorite: { controller.toggleFavorite(page.id) },
            onTrackTag: page.journalDay == nil ? { controller.setTagTracked(page.id, true) } : nil,
            onNewSectionWithPage: {
                beginNewSection(initialPageId: page.id)
            },
            onDelete: page.journalDay == nil ? { controller.requestDelete(page.id) } : nil
        )
    }
}

enum SidebarMetrics {
    static let outerInset: CGFloat = 10
    static let rowInset: CGFloat = 10
    static let iconWidth: CGFloat = 15
    static let iconGap: CGFloat = 9
    static let textRail: CGFloat = rowInset + iconWidth + iconGap
    static let nestedInset: CGFloat = textRail
    static let rowHeight: CGFloat = 28
}

private struct SidebarSyncStatusRow: View {
    let phase: SyncPhase
    let conflictCount: Int
    let action: () -> Void
    @State private var isHovered = false

    private var tint: Color {
        switch phase {
        case .diverged, .needsUpdate, .refused:
            return Theme.danger
        case .pending:
            return Theme.accent
        case .synced, .syncing, .offline, .disabled:
            return Theme.textTertiary
        }
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: SidebarMetrics.iconGap) {
                SyncIcon()
                    .foregroundColor(tint)
                    .frame(width: SidebarMetrics.iconWidth, alignment: .center)
                Text(phase.sidebarLabel)
                    .font(Typography.ui(TypeScale.meta, phase.isWarning ? .medium : .regular))
                    .foregroundColor(phase.isWarning ? Theme.danger : (isHovered ? Theme.textPrimary : Theme.textTertiary))
                    .lineLimit(1)
                Spacer(minLength: 4)
                if conflictCount > 0 {
                    Text("\(conflictCount)")
                        .font(Typography.ui(TypeScale.label, .medium))
                        .foregroundColor(Theme.accent)
                        .padding(.horizontal, 5)
                        .frame(height: 16)
                        .background(Capsule().fill(Theme.canvas))
                        .overlay(Capsule().stroke(Theme.divider, lineWidth: 1))
                }
            }
            .padding(.horizontal, SidebarMetrics.rowInset)
            .frame(height: SidebarMetrics.rowHeight)
            .background {
                if isHovered {
                    RoundedRectangle(cornerRadius: 6).fill(Theme.hover)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .cursor(.pointingHand)
        .onHover { isHovered = $0 }
        .accessibilityLabel("Sync status: \(phase.sidebarLabel)")
    }
}

private struct SearchFieldButton: View {
    let shortcut: String?
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: SidebarMetrics.iconGap) {
                SearchIcon(size: 13)
                    .foregroundColor(Theme.textTertiary)
                    .frame(width: SidebarMetrics.iconWidth)
                Text("Search")
                    .font(Typography.ui(TypeScale.ui))
                    .foregroundColor(Theme.textTertiary)
                Spacer(minLength: 0)
                if let shortcut {
                    Text(shortcut)
                        .font(Typography.ui(TypeScale.label))
                        .foregroundColor(Theme.textTertiary)
                }
            }
            .padding(.horizontal, SidebarMetrics.rowInset)
            .frame(height: 30)
            .background(
                RoundedRectangle(cornerRadius: 7)
                    .fill(isHovered ? Theme.hover : Theme.canvas)
            )
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(Theme.divider, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressButtonStyle(scale: 0.98))
        .cursor(.pointingHand)
        .animation(Motion.hover, value: isHovered)
        .onHover { isHovered = $0 }
        .help(shortcut.map { "Search or create page (\($0))" } ?? "Search or create page")
        .accessibilityLabel("Search")
    }
}

private struct NewPageIconButton: View {
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            PlusIcon()
                .foregroundColor(isHovered ? Theme.textPrimary : Theme.textTertiary)
                .frame(width: 30, height: 30)
                .background(
                    RoundedRectangle(cornerRadius: 7)
                        .fill(isHovered ? Theme.hover : Theme.canvas)
                )
                .overlay(RoundedRectangle(cornerRadius: 7).stroke(Theme.divider, lineWidth: 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(PressButtonStyle(scale: 0.96))
        .cursor(.pointingHand)
        .animation(Motion.hover, value: isHovered)
        .onHover { isHovered = $0 }
        .help("New page")
        .accessibilityLabel("New page")
    }
}

private struct SectionsDivider: View {
    let onNewSection: () -> Void
    @State private var isHovered = false
    @State private var isButtonHovered = false

    var body: some View {
        HStack(spacing: 6) {
            Rectangle()
                .fill(Theme.divider)
                .frame(height: 1)
            Button(action: onNewSection) {
                PlusIcon()
                    .foregroundColor(isButtonHovered ? Theme.textPrimary : Theme.textTertiary)
                    .frame(width: 18, height: 18)
                    .background(
                        RoundedRectangle(cornerRadius: 4)
                            .fill(isButtonHovered ? Theme.hover : Color.clear)
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .cursor(.pointingHand)
            .opacity(isHovered ? 1 : 0)
            .onHover { isButtonHovered = $0 }
            .help("New section")
            .accessibilityLabel("New section")
        }
        .frame(height: 14)
        .contentShape(Rectangle())
        .animation(Motion.hover, value: isHovered)
        .animation(Motion.hover, value: isButtonHovered)
        .onHover { isHovered = $0 }
    }
}

private struct TagAddField: View {
    let suggestions: (String) -> [FfiTagSuggestion]
    let onAdd: (String) -> Void
    let onCancel: () -> Void
    @State private var draft = TagNameDraft()
    @State private var listed: [FfiTagSuggestion] = []
    @FocusState private var focused: Bool

    private var titles: [String] {
        listed.map(\.page.title)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: SidebarMetrics.iconGap) {
                HashIcon()
                    .foregroundColor(Theme.textTertiary)
                    .frame(width: SidebarMetrics.iconWidth)
                TextField("Tag name", text: $draft.text)
                    .textFieldStyle(.plain)
                    .font(Typography.ui(TypeScale.ui))
                    .foregroundColor(Theme.textPrimary)
                    .accessibilityLabel("Tag name")
                    .focused($focused)
                    .onAppear {
                        listed = suggestions("")
                        DispatchQueue.main.async { focused = true }
                    }
                    .onChange(of: draft.text) { text in
                        listed = suggestions(text)
                        draft.highlighted = nil
                    }
                    .onSubmit(commit)
                    .onExitCommand(perform: onCancel)
            }
            .padding(.horizontal, SidebarMetrics.rowInset)
            .frame(height: SidebarMetrics.rowHeight)
            .background(RoundedRectangle(cornerRadius: 6).fill(Theme.hover))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.divider, lineWidth: 1))

            ForEach(Array(listed.enumerated()), id: \.element.page.id) { index, suggestion in
                Button {
                    onAdd(suggestion.page.title)
                } label: {
                    HStack(spacing: 6) {
                        Text("#" + suggestion.page.title)
                            .font(Typography.ui(TypeScale.meta))
                            .foregroundColor(draft.highlighted == index ? Theme.textStrong : Theme.textSecondary)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                        Text("\(suggestion.uses)")
                            .font(Typography.ui(TypeScale.label))
                            .monospacedDigit()
                            .foregroundColor(Theme.textTertiary)
                    }
                    .padding(.leading, SidebarMetrics.nestedInset)
                    .padding(.trailing, SidebarMetrics.rowInset)
                    .frame(height: 24)
                    .background(RoundedRectangle(cornerRadius: 6).fill(draft.highlighted == index ? Theme.hover : Color.clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .cursor(.pointingHand)
                .onHover { if $0 { draft.highlighted = index } }
                .accessibilityLabel("#\(suggestion.page.title), \(suggestion.uses) uses")
                .accessibilityAddTraits(draft.highlighted == index ? .isSelected : [])
            }
            Text("↵ add · esc cancel")
                .font(Typography.ui(TypeScale.label))
                .foregroundColor(Theme.textTertiary)
                .padding(.leading, SidebarMetrics.nestedInset)
                .frame(height: 22)
        }
        .padding(.vertical, 2)
        .keyScope(.overlay, whileEditingText: true) { stroke in
            switch (stroke.key, stroke.modifiers) {
            case (.down, []): draft.move(1, count: listed.count)
            case (.up, []): draft.move(-1, count: listed.count)
            default: return false
            }
            return true
        }
    }

    private func commit() {
        guard let name = draft.choice(from: titles) else {
            onCancel()
            return
        }
        onAdd(name)
    }
}

private struct SectionTitleField: View {
    let placeholder: String
    @Binding var text: String
    var isFocused: FocusState<Bool>.Binding
    let onCommit: () -> Void
    let onCancel: () -> Void
    @State private var didCancel = false

    var body: some View {
        HStack(spacing: SidebarMetrics.iconGap) {
            Color.clear.frame(width: SidebarMetrics.iconWidth, height: 1)
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .font(Typography.ui(TypeScale.label, .medium))
                .tracking(0.3)
                .foregroundColor(Theme.textPrimary)
                .accessibilityLabel(placeholder)
                .focused(isFocused)
                .onAppear {
                    didCancel = false
                    DispatchQueue.main.async { isFocused.wrappedValue = true }
                }
                .onSubmit {
                    if !didCancel { onCommit() }
                }
                .onExitCommand {
                    didCancel = true
                    onCancel()
                }
                .onChange(of: isFocused.wrappedValue) { focused in
                    if !focused && !didCancel { onCommit() }
                }
        }
        .padding(.horizontal, SidebarMetrics.rowInset)
        .padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 6).fill(Theme.hover))
        .padding(.top, 11)
    }
}

private struct CollapsibleSectionHeader<Icon: View>: View {
    let title: String
    let count: Int
    let isCollapsed: Bool
    let onToggle: () -> Void
    var onAdd: (() -> Void)? = nil
    var addHelp = ""
    @ViewBuilder let icon: () -> Icon
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 0) {
            Button(action: onToggle) {
                HStack(spacing: SidebarMetrics.iconGap) {
                    ZStack {
                        if isHovered || isCollapsed {
                            ChevronIcon(expanded: !isCollapsed)
                                .foregroundColor(isHovered ? Theme.textSecondary : Theme.textTertiary)
                        } else {
                            icon()
                                .scaleEffect(0.86)
                                .foregroundColor(Theme.textTertiary)
                        }
                    }
                    .frame(width: SidebarMetrics.iconWidth)

                    HStack(spacing: 5) {
                        Text(title)
                            .font(Typography.ui(TypeScale.label, .medium))
                            .tracking(0.3)
                            .foregroundColor(isHovered ? Theme.textSecondary : Theme.textTertiary)
                            .lineLimit(1)
                        if count > 0 {
                            Text("\(count)")
                                .font(Typography.ui(TypeScale.label))
                                .foregroundColor(Theme.textTertiary)
                                .monospacedDigit()
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .cursor(.pointingHand)
            .accessibilityAddTraits(.isHeader)
            .accessibilityValue(isCollapsed ? "Collapsed" : "Expanded")

            if let onAdd {
                Button(action: onAdd) {
                    PlusIcon()
                        .foregroundColor(Theme.textSecondary)
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressButtonStyle(scale: 0.9))
                .cursor(.pointingHand)
                .help(addHelp)
                .accessibilityLabel(addHelp.isEmpty ? "Add to \(title)" : addHelp)
                .opacity(isHovered ? 1 : 0)
            }
        }
        .padding(.horizontal, SidebarMetrics.rowInset)
        .padding(.top, 16)
        .padding(.bottom, 5)
        .animation(Motion.hover, value: isHovered)
        .onHover { isHovered = $0 }
    }
}

private struct SidebarSubtleActionRow: View {
    let title: String
    var showPlus: Bool = false
    var leadingInset: CGFloat = SidebarMetrics.rowInset
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: SidebarMetrics.iconGap) {
                if showPlus {
                    PlusIcon()
                        .foregroundColor(isHovered ? Theme.textSecondary : Theme.textTertiary)
                        .frame(width: SidebarMetrics.iconWidth)
                }
                Text(title)
                    .font(Typography.ui(TypeScale.meta))
                    .foregroundColor(isHovered ? Theme.textSecondary : Theme.textTertiary)
                Spacer(minLength: 0)
            }
            .padding(.leading, leadingInset)
            .padding(.trailing, SidebarMetrics.rowInset)
            .frame(height: 26)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(isHovered ? Theme.hover : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .cursor(.pointingHand)
        .animation(Motion.hover, value: isHovered)
        .onHover { isHovered = $0 }
    }
}

private struct SidebarNavItem<Icon: View>: View {
    let title: String
    var shortcut: String? = nil
    var count: UInt32 = 0
    var countIsActive = true
    let isSelected: Bool
    let selectionNamespace: Namespace.ID
    @ViewBuilder let icon: () -> Icon
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: SidebarMetrics.iconGap) {
                icon()
                    .foregroundColor(isSelected ? Theme.textStrong : Theme.textTertiary)
                    .frame(width: SidebarMetrics.iconWidth)
                Text(title)
                    .font(Typography.ui(TypeScale.ui, .medium))
                    .foregroundColor(isSelected || isHovered ? Theme.textStrong : Theme.textSecondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                if let shortcut, isHovered {
                    Text(shortcut)
                        .font(Typography.ui(TypeScale.label))
                        .foregroundColor(Theme.textTertiary)
                        .transition(.opacity)
                } else if count > 0 {
                    SidebarCount(value: count, highlighted: countIsActive)
                }
            }
            .padding(.horizontal, SidebarMetrics.rowInset)
            .frame(height: SidebarMetrics.rowHeight)
            .background(RowBackground(isSelected: isSelected, isHovered: isHovered, namespace: selectionNamespace))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .cursor(.pointingHand)
        .animation(Motion.hover, value: isHovered)
        .onHover { isHovered = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct SidebarPageItem: View {
    let page: FfiPage
    let dateFormat: JournalDateFormat
    let section: SidebarSection?
    let allSections: [SidebarSection]
    let sidebarStore: SidebarStore
    let isSelected: Bool
    let selectionNamespace: Namespace.ID
    let onOpen: () -> Void
    var onOpenElsewhere: ((OpenPlacement) -> Void)? = nil
    let onToggleFavorite: () -> Void
    let onTrackTag: (() -> Void)?
    let onNewSectionWithPage: () -> Void
    let onDelete: (() -> Void)?
    @State private var isHovered = false

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 0) {
                Text(PageDirectory.displayTitle(page, format: dateFormat))
                    .font(Typography.ui(TypeScale.ui, isSelected ? .medium : .regular))
                    .foregroundColor(isSelected || isHovered ? Theme.textStrong : Theme.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
            }
            .padding(.leading, SidebarMetrics.nestedInset)
            .padding(.trailing, SidebarMetrics.rowInset)
            .frame(height: SidebarMetrics.rowHeight)
            .background(RowBackground(isSelected: isSelected, isHovered: isHovered, namespace: selectionNamespace))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .cursor(.pointingHand)
        .animation(Motion.hover, value: isHovered)
        .onHover { isHovered = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .contextMenu {
            OpenElsewhereButtons(noun: "Open", open: onOpenElsewhere)
            Button(page.favorite ? "Remove from Favorites" : "Add to Favorites", action: onToggleFavorite)
            if let onTrackTag {
                Button("Track as Tag", action: onTrackTag)
            }
            if let section {
                Button("Remove from “\(section.title)”") {
                    withAnimation(Motion.fast) {
                        sidebarStore.removePage(page.id, from: section.id)
                    }
                }
            }
            Menu("Add to Section") {
                ForEach(allSections) { target in
                    let alreadyIn = sidebarStore.sectionContains(target.id, pageId: page.id)
                    Button(alreadyIn ? "✓ \(target.title)" : target.title) {
                        if alreadyIn {
                            sidebarStore.removePage(page.id, from: target.id)
                        } else {
                            sidebarStore.addPage(page.id, to: target.id)
                        }
                    }
                }
                if !allSections.isEmpty {
                    Divider()
                }
                Button("New Section…", action: onNewSectionWithPage)
            }
            if let onDelete {
                Divider()
                Button("Delete Page", role: .destructive, action: onDelete)
            }
        }
    }
}

private struct SidebarRecentFileItem: View {
    let file: RecentFile
    let isSelected: Bool
    let selectionNamespace: Namespace.ID
    let onOpen: () -> Void
    var onOpenElsewhere: ((OpenPlacement) -> Void)? = nil
    let onReveal: () -> Void
    let onCopyPath: () -> Void
    let onRemove: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 6) {
                Text(file.name)
                    .font(Typography.ui(TypeScale.ui, isSelected ? .medium : .regular))
                    .foregroundColor(isSelected || isHovered ? Theme.textStrong : Theme.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 4)
                Text("File")
                    .font(Typography.ui(TypeScale.label))
                    .foregroundColor(Theme.textTertiary)
                    .fixedSize()
            }
            .padding(.leading, SidebarMetrics.nestedInset)
            .padding(.trailing, SidebarMetrics.rowInset)
            .frame(height: SidebarMetrics.rowHeight)
            .background(RowBackground(isSelected: isSelected, isHovered: isHovered, namespace: selectionNamespace))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .cursor(.pointingHand)
        .help(file.abbreviatedPath)
        .animation(Motion.hover, value: isHovered)
        .onHover { isHovered = $0 }
        .accessibilityLabel("\(file.name), local file")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .contextMenu {
            OpenElsewhereButtons(noun: "Open", open: onOpenElsewhere)
            Button("Reveal in Finder", action: onReveal)
            Button("Copy Path", action: onCopyPath)
            Divider()
            Button("Remove from Recent", action: onRemove)
        }
    }
}

private struct SidebarCount: View {
    let value: UInt32
    let highlighted: Bool

    var body: some View {
        Text("\(value)")
            .font(Typography.ui(TypeScale.label, .medium))
            .monospacedDigit()
            .foregroundColor(highlighted ? Theme.inProgress : Theme.textTertiary)
    }
}

private struct SidebarTagItem: View {
    let tag: FfiTrackedTag
    let style: TaskMarkStyle
    let isSelected: Bool
    let selectionNamespace: Namespace.ID
    let onOpen: () -> Void
    let onOpenPage: () -> Void
    let onSetDefault: () -> Void
    let onUntrack: () -> Void
    @State private var isHovered = false

    private var open: UInt32 {
        tag.counts.open
    }

    private var status: TaskStatus {
        if open == 0 && tag.counts.done > 0 { return .done }
        return tag.counts.doing > 0 ? .doing : .todo
    }

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: SidebarMetrics.iconGap) {
                TaskMark(status: status, progress: max(TaskProgress.fraction(tag.counts), 0.001), style: style)
                    .foregroundColor(tag.counts.doing > 0 ? Theme.inProgress : (status == .done ? Theme.done : Theme.textTertiary))
                    .frame(width: SidebarMetrics.iconWidth)
                Text(tag.page.title)
                    .font(Typography.ui(TypeScale.ui, isSelected ? .medium : .regular))
                    .foregroundColor(isSelected || isHovered ? Theme.textStrong : Theme.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                if tag.page.defaultTag {
                    Text("default")
                        .font(Typography.ui(TypeScale.label))
                        .foregroundColor(Theme.textTertiary)
                        .padding(.horizontal, 4)
                        .overlay(RoundedRectangle(cornerRadius: 4).stroke(Theme.divider, lineWidth: 1))
                }
                Spacer(minLength: 0)
                if open > 0 {
                    SidebarCount(value: open, highlighted: tag.counts.doing > 0)
                }
            }
            .padding(.horizontal, SidebarMetrics.rowInset)
            .frame(height: SidebarMetrics.rowHeight)
            .background(RowBackground(isSelected: isSelected, isHovered: isHovered, namespace: selectionNamespace))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .cursor(.pointingHand)
        .animation(Motion.hover, value: isHovered)
        .onHover { isHovered = $0 }
        .accessibilityLabel("\(tag.page.title)\(tag.page.defaultTag ? ", default" : ""), \(open) open, \(tag.counts.doing) in progress")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .contextMenu {
            Button("Open Tag Page", action: onOpenPage)
            if !tag.page.defaultTag {
                Button("Set as Default Tag", action: onSetDefault)
            }
            Divider()
            Button("Untrack Tag", action: onUntrack)
        }
    }
}

private struct RowBackground: View {
    let isSelected: Bool
    let isHovered: Bool
    let namespace: Namespace.ID

    var body: some View {
        ZStack {
            if isHovered && !isSelected {
                RoundedRectangle(cornerRadius: 6)
                    .fill(Theme.hover)
                    .transition(.opacity)
            }
            if isSelected {
                RoundedRectangle(cornerRadius: 6)
                    .fill(Theme.selected)
                    .matchedGeometryEffect(id: "sidebarActive", in: namespace)
            }
        }
    }
}

struct SidebarToggleButton: View {
    let label: String
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            SidebarToggleIcon()
                .foregroundColor(isHovered ? Theme.textPrimary : Theme.textTertiary)
                .frame(width: 28, height: 28)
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

struct ThemeToggleButton: View {
    @Binding var mode: ThemeMode
    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    var body: some View {
        Button {
            withAnimation(Motion.morph) {
                mode = ThemeMode.toggled(currentlyDark: colorScheme == .dark)
            }
        } label: {
            ZStack {
                if colorScheme == .dark {
                    SunIcon()
                        .transition(.scale(scale: 0.6).combined(with: .opacity))
                } else {
                    MoonIcon()
                        .transition(.scale(scale: 0.6).combined(with: .opacity))
                }
            }
            .rotationEffect(.degrees(colorScheme == .dark ? 0 : -20))
            .foregroundColor(isHovered ? Theme.textPrimary : Theme.textTertiary)
            .frame(width: 28, height: 28)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(isHovered ? Theme.hover : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(PressButtonStyle())
        .cursor(.pointingHand)
        .animation(Motion.hover, value: isHovered)
        .animation(Motion.morph, value: colorScheme)
        .help(colorScheme == .dark ? "Switch to light (⇧⌘L)" : "Switch to dark (⇧⌘L)")
        .accessibilityLabel(colorScheme == .dark ? "Switch to light appearance" : "Switch to dark appearance")
        .onHover { isHovered = $0 }
    }
}
