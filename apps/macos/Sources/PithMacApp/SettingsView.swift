import AppKit
import PithCore
import PithMacCore
import SwiftUI

struct SettingsView: View {
    @ObservedObject var controller: OutlinerController
    @ObservedObject var sync: SyncStateModel
    @ObservedObject var settings: AppSettings
    @ObservedObject var sidebarStore: SidebarStore = .shared
    let bootstrap: AppBootstrap?
    @Binding var themeMode: ThemeMode
    let todayTitle: String
    let contentLeading: CGFloat
    let contentWidth: CGFloat
    @Namespace private var themeNamespace
    @Namespace private var surfaceNamespace
    @Namespace private var taskMarkNamespace
    @Namespace private var dateNamespace
    @Namespace private var accentNamespace
    @Namespace private var recentLimitNamespace
    @Namespace private var favLimitNamespace


    private var hasNonDefaultSettings: Bool {
        themeMode != .system
            || settings.accent != .amber
            || settings.surface != .warm
            || settings.taskMarkStyle != .arc
            || settings.dateFormat != .iso
            || !settings.showLinkBrackets
            || !sidebarStore.showRecent
            || sidebarStore.recentLimit != 8
            || sidebarStore.favoritesPreviewLimit != 8
    }

    var body: some View {
        ScrollView {
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 24) {
                    header
                    if let bootstrap {
                        TreesSettingsCard(
                            bootstrap: bootstrap,
                            treeStore: bootstrap.treeStore,
                            isNarrow: isNarrow
                        )
                    }
                    appearanceCard
                    sidebarCard
                    datesCard
                    editorCard
                    ImportExportSettingsCard(
                        controller: controller,
                        transfer: controller.transfer,
                        isNarrow: isNarrow
                    )
                    SyncSettingsCard(sync: sync, flow: sync.setup, isNarrow: isNarrow)
                    if !sync.conflicts.isEmpty {
                        conflictsCard
                    }
                }
                .frame(width: contentWidth, alignment: .leading)
                .padding(.leading, contentLeading)
                .padding(.top, EditorLayout.contentTop)
                .padding(.bottom, 120)
                Spacer(minLength: 0)
            }
        }
    }

    private var isNarrow: Bool {
        contentWidth < 520
    }

    private var header: some View {
        ScreenHeader(title: "Settings") {
            Text("Trees, appearance, date format, and editor preferences")
        } trailing: {
            if hasNonDefaultSettings {
                SecondaryButton(title: "Reset defaults") {
                    withAnimation(Motion.fast) {
                        themeMode = .system
                        settings.resetToDefaults()
                        sidebarStore.resetPreferences()
                    }
                }
                .transition(.opacity)
            }
        }
    }

    private var appearanceCard: some View {
        Card(title: "Appearance", contentPadding: 16) {
            VStack(alignment: .leading, spacing: 16) {
                SettingRow(stacked: isNarrow) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Theme")
                            .font(Typography.ui(TypeScale.listRow, .medium))
                            .foregroundColor(Theme.textPrimary)
                        Text("Match macOS or lock to light or dark")
                            .font(Typography.ui(TypeScale.meta))
                            .foregroundColor(Theme.textTertiary)
                    }
                } control: {
                    SegmentedGroup {
                        ForEach(ThemeMode.allCases, id: \.self) { mode in
                            SegmentedPill(
                                title: mode.label,
                                isSelected: themeMode == mode,
                                namespace: themeNamespace,
                                id: "themeMode"
                            ) {
                                withAnimation(Motion.morph) { themeMode = mode }
                            }
                        }
                    }
                                }

                Rectangle().fill(Theme.divider).frame(height: 1)

                SettingRow(stacked: isNarrow) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Surface")
                            .font(Typography.ui(TypeScale.listRow, .medium))
                            .foregroundColor(Theme.textPrimary)
                        Text("Warm editorial paper & charcoal, or true black & white")
                            .font(Typography.ui(TypeScale.meta))
                            .foregroundColor(Theme.textTertiary)
                    }
                } control: {
                    SegmentedGroup {
                        ForEach(SurfaceStyle.allCases) { style in
                            SegmentedPill(
                                title: style.label,
                                isSelected: settings.surface == style,
                                namespace: surfaceNamespace,
                                id: "surfaceStyle"
                            ) {
                                withAnimation(Motion.morph) { settings.surface = style }
                            }
                        }
                    }
                                }

                Rectangle().fill(Theme.divider).frame(height: 1)

                SettingRow(stacked: isNarrow) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Task progress")
                            .font(Typography.ui(TypeScale.listRow, .medium))
                            .foregroundColor(Theme.textPrimary)
                        Text("How in-progress tasks show the share of their subtasks done")
                            .font(Typography.ui(TypeScale.meta))
                            .foregroundColor(Theme.textTertiary)
                    }
                } control: {
                    HStack(spacing: 12) {
                        HStack(spacing: 6) {
                            ForEach([0.25, 0.5, 0.75], id: \.self) { progress in
                                StatusIcon(status: .doing, progress: progress, style: settings.taskMarkStyle)
                            }
                            StatusIcon(status: .done, style: settings.taskMarkStyle)
                        }
                        .accessibilityHidden(true)
                        SegmentedGroup {
                            ForEach(TaskMarkStyle.allCases) { style in
                                SegmentedPill(
                                    title: style.label,
                                    isSelected: settings.taskMarkStyle == style,
                                    namespace: taskMarkNamespace,
                                    id: "taskMarkStyle"
                                ) {
                                    withAnimation(Motion.morph) { settings.taskMarkStyle = style }
                                }
                            }
                        }
                    }
                }

                Rectangle().fill(Theme.divider).frame(height: 1)

                VStack(alignment: .leading, spacing: 12) {
                    SettingRow(stacked: isNarrow) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text("Accent")
                                    .font(Typography.ui(TypeScale.listRow, .medium))
                                    .foregroundColor(Theme.textPrimary)
                                Text(settings.accent.label)
                                    .font(Typography.ui(TypeScale.meta))
                                    .foregroundColor(Theme.textTertiary)
                            }
                            Text("Links, active highlights, and caret")
                                .font(Typography.ui(TypeScale.meta))
                                .foregroundColor(Theme.textTertiary)
                        }
                    } control: {
                        HStack(spacing: 4) {
                            ForEach(AccentPalette.allCases) { palette in
                                AccentDotButton(
                                    palette: palette,
                                    isSelected: settings.accent == palette,
                                    namespace: accentNamespace
                                ) {
                                    withAnimation(Motion.morph) {
                                        settings.accent = palette
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, 6)
                        .frame(height: 32)
                        .background(Capsule().fill(Theme.canvas))
                        .overlay(Capsule().stroke(Theme.divider, lineWidth: 1))
                                        }

                    AccentLivePreview(
                        palette: settings.accent,
                        showBrackets: settings.showLinkBrackets
                    )
                    .accessibilityHidden(true)
                }
            }
        }
    }

    private var sidebarCard: some View {
        Card(title: "Sidebar", contentPadding: 16) {
            VStack(alignment: .leading, spacing: 14) {
                SettingRow(stacked: isNarrow) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Show Recent section")
                            .font(Typography.ui(TypeScale.listRow, .medium))
                            .foregroundColor(Theme.textPrimary)
                        Text("Automatically lists recently updated pages not already in Favorites or a section")
                            .font(Typography.ui(TypeScale.meta))
                            .foregroundColor(Theme.textTertiary)
                    }
                } control: {
                    Toggle("Show Recent section", isOn: $sidebarStore.showRecent)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .tint(Theme.accent)
                        .cursor(.pointingHand)
                }

                if sidebarStore.showRecent {
                    Rectangle().fill(Theme.divider).frame(height: 1)

                    SettingRow(stacked: isNarrow) {
                        Text("Recent pages limit")
                            .font(Typography.ui(TypeScale.listRow, .medium))
                            .foregroundColor(Theme.textPrimary)
                    } control: {
                        SegmentedGroup {
                            ForEach([5, 8, 12], id: \.self) { count in
                                SegmentedPill(
                                    title: "\(count)",
                                    isSelected: sidebarStore.recentLimit == count,
                                    namespace: recentLimitNamespace,
                                    id: "recentLimit"
                                ) {
                                    withAnimation(Motion.morph) { sidebarStore.recentLimit = count }
                                }
                            }
                        }
                                        }
                }

                Rectangle().fill(Theme.divider).frame(height: 1)

                SettingRow(stacked: isNarrow) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Favorites visible before “Show more”")
                            .font(Typography.ui(TypeScale.listRow, .medium))
                            .foregroundColor(Theme.textPrimary)
                        Text("Keeps custom sections and Recent visible when you star many pages")
                            .font(Typography.ui(TypeScale.meta))
                            .foregroundColor(Theme.textTertiary)
                    }
                } control: {
                    SegmentedGroup {
                        ForEach([(6, "6"), (8, "8"), (12, "12"), (0, "All")], id: \.0) { value, label in
                            SegmentedPill(
                                title: label,
                                isSelected: sidebarStore.favoritesPreviewLimit == value,
                                namespace: favLimitNamespace,
                                id: "favLimit"
                            ) {
                                withAnimation(Motion.morph) { sidebarStore.favoritesPreviewLimit = value }
                            }
                        }
                    }
                                }
            }
        }
    }

    private var datesCard: some View {
        Card(title: "Dates & Journals", contentPadding: 16) {
            VStack(alignment: .leading, spacing: 14) {
                SettingRow(stacked: isNarrow) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Journal date format")
                            .font(Typography.ui(TypeScale.listRow, .medium))
                            .foregroundColor(Theme.textPrimary)
                        Text("Display format for daily notes; stored canonically as YYYY-MM-DD")
                            .font(Typography.ui(TypeScale.meta))
                            .foregroundColor(Theme.textTertiary)
                    }
                } control: {
                    SegmentedGroup {
                        ForEach(JournalDateFormat.allCases) { format in
                            SegmentedPill(
                                title: format.label,
                                isSelected: settings.dateFormat == format,
                                namespace: dateNamespace,
                                id: "dateFormat"
                            ) {
                                withAnimation(Motion.morph) { settings.dateFormat = format }
                            }
                        }
                    }
                                }

                HStack(spacing: 8) {
                    Text("Preview")
                        .font(Typography.ui(TypeScale.label, .medium))
                        .foregroundColor(Theme.textTertiary)
                    Text(settings.formatJournalTitle(todayTitle))
                        .font(Typography.ui(TypeScale.ui, .semibold))
                        .foregroundColor(Theme.textStrong)
                }
                .padding(.horizontal, 10)
                .frame(height: 30)
                .background(RoundedRectangle(cornerRadius: 6).fill(Theme.canvas))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.divider, lineWidth: 1))
            }
        }
    }

    private var editorCard: some View {
        Card(title: "Editor", contentPadding: 16) {
            SettingRow(stacked: isNarrow) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Show [[ ]] brackets around page links")
                        .font(Typography.ui(TypeScale.listRow, .medium))
                        .foregroundColor(Theme.textPrimary)
                    HStack(spacing: 6) {
                        Text("Outside editing:")
                            .foregroundColor(Theme.textTertiary)
                        if settings.showLinkBrackets {
                            HStack(spacing: 0) {
                                Text("[[").foregroundColor(Theme.bullet)
                                Text("Roadmap").foregroundColor(Theme.link)
                                Text("]]").foregroundColor(Theme.bullet)
                            }
                        } else {
                            Text("Roadmap").foregroundColor(Theme.link)
                        }
                    }
                    .font(Typography.ui(TypeScale.meta))
                }
            } control: {
                Toggle("Show [[ ]] brackets around page links", isOn: $settings.showLinkBrackets)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .tint(Theme.accent)
                    .cursor(.pointingHand)
            }
        }
    }

    private var conflictsCard: some View {
        Card(title: "Sync conflicts", count: sync.conflicts.count, contentPadding: 12) {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(sync.conflicts, id: \.seq) { conflict in
                    SyncConflictRow(conflict: conflict) {
                        controller.openBlock(id: conflict.targetBlockId)
                    }
                }
            }
        }
    }
}

private struct SyncConflictRow: View {
    let conflict: FfiSyncConflict
    let action: () -> Void
    @State private var isHovered = false

    private var kindLabel: String {
        switch conflict.kind {
        case "edit_edit": return "Conflict copy"
        case "rehomed": return "Re-homed"
        case "edit_delete": return "Restored"
        case "into_deleted": return "Restored parent"
        case "delete_edit": return "Kept remote edit"
        case "move_cycle": return "Move dropped"
        case "title_taken": return "Title adjusted"
        default: return conflict.kind
        }
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Text(kindLabel)
                    .font(Typography.ui(TypeScale.meta, .medium))
                    .foregroundColor(Theme.accent)
                    .fixedSize()
                Text(conflict.preview.isEmpty ? conflict.targetBlockId : conflict.preview)
                    .font(Typography.ui(TypeScale.listRow))
                    .foregroundColor(Theme.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 8)
                Text("Jump")
                    .font(Typography.ui(TypeScale.meta))
                    .foregroundColor(isHovered ? Theme.textStrong : Theme.textTertiary)
            }
            .padding(.horizontal, 10)
            .frame(height: 34)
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
    }
}

private struct AccentDotButton: View {
    let palette: AccentPalette
    let isSelected: Bool
    let namespace: Namespace.ID
    let action: () -> Void
    @State private var isHovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var swatch: Color {
        Theme.accent(for: palette)
    }

    var body: some View {
        Button(action: action) {
            ZStack {
                if isSelected {
                    Circle()
                        .stroke(swatch, lineWidth: 1.5)
                        .frame(width: 22, height: 22)
                        .matchedGeometryEffect(id: "accentDotRing", in: namespace)
                }
                if palette == .monochrome {
                    ZStack {
                        Circle().fill(Theme.textStrong)
                        Circle()
                            .trim(from: 0, to: 0.5)
                            .fill(Theme.canvas)
                            .rotationEffect(.degrees(-45))
                        Circle().stroke(Theme.elevatedBorder, lineWidth: 1)
                    }
                    .frame(width: 14, height: 14)
                    .scaleEffect(isHovered && !reduceMotion ? 1.14 : 1)
                } else {
                    Circle()
                        .fill(swatch)
                        .frame(width: 14, height: 14)
                        .scaleEffect(isHovered && !reduceMotion ? 1.14 : 1)
                }
            }
            .frame(width: 26, height: 26)
            .contentShape(Circle())
        }
        .buttonStyle(PressButtonStyle(scale: 0.90))
        .cursor(.pointingHand)
        .animation(Motion.hover, value: isHovered)
        .onHover { isHovered = $0 }
        .help(palette.label)
        .accessibilityLabel(palette.label)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct AccentLivePreview: View {
    let palette: AccentPalette
    let showBrackets: Bool

    private var accentColor: Color { Theme.accent(for: palette) }
    private var linkColor: Color { Theme.link(for: palette) }

    var body: some View {
        HStack(spacing: 8) {
            TaskMark(status: .doing)
                .foregroundColor(accentColor)

            HStack(spacing: 0) {
                Text("Review ")
                    .foregroundColor(Theme.textSecondary)
                if showBrackets {
                    Text("[[")
                        .foregroundColor(Theme.bullet)
                }
                Text("Roadmap")
                    .foregroundColor(linkColor)
                if showBrackets {
                    Text("]]")
                        .foregroundColor(Theme.bullet)
                }
                Text(" and ")
                    .foregroundColor(Theme.textSecondary)
                Text("ship v1")
                    .foregroundColor(Theme.textStrong)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(RoundedRectangle(cornerRadius: 4).fill(accentColor.opacity(0.22)))
            }
            .font(Typography.ui(TypeScale.ui))

            RoundedRectangle(cornerRadius: 1)
                .fill(accentColor)
                .frame(width: 1.5, height: 14)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .frame(height: 32)
        .background(RoundedRectangle(cornerRadius: 6).fill(Theme.canvas))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.divider, lineWidth: 1))
        .animation(Motion.fast, value: palette)
    }
}

private struct TreesSettingsCard: View {
    @ObservedObject var bootstrap: AppBootstrap
    @ObservedObject var treeStore: TreeStore
    let isNarrow: Bool
    @State private var renamingTreeId: UUID? = nil
    @State private var renameDraft: String = ""
    @FocusState private var renameFocused: Bool

    var body: some View {
        Card(title: "Trees", count: treeStore.trees.count, contentPadding: 16) {
            VStack(alignment: .leading, spacing: 14) {
                SettingRow(stacked: isNarrow) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Document databases")
                            .font(Typography.ui(TypeScale.listRow, .medium))
                            .foregroundColor(Theme.textPrimary)
                        Text("Each tree is a separate SQLite database for your pages, journals, and tasks")
                            .font(Typography.ui(TypeScale.meta))
                            .foregroundColor(Theme.textTertiary)
                    }
                } control: {
                    HStack(spacing: 8) {
                        SecondaryButton(title: "New tree…") {
                            TreeFilePanels.pickNewTree { name, path in
                                bootstrap.createTree(name: name, path: path)
                            }
                        }
                        SecondaryButton(title: "Open file…") {
                            TreeFilePanels.pickExistingTree { path in
                                bootstrap.openExistingTree(path: path)
                            }
                        }
                    }
                }

                Rectangle().fill(Theme.divider).frame(height: 1)

                VStack(alignment: .leading, spacing: 4) {
                    ForEach(treeStore.trees) { tree in
                        if renamingTreeId == tree.id {
                            renameRow(tree)
                        } else {
                            TreeRow(
                                tree: tree,
                                isActive: bootstrap.activeTreeId == tree.id,
                                canRemove: treeStore.canRemove(tree.id),
                                onSelect: { bootstrap.switchTree(tree.id) },
                                onRename: {
                                    renameDraft = tree.name
                                    renamingTreeId = tree.id
                                    renameFocused = true
                                },
                                onReveal: {
                                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: tree.path)])
                                },
                                onRemove: {
                                    bootstrap.removeTree(tree.id)
                                }
                            )
                        }
                    }
                }

                if let error = bootstrap.switchError {
                    Text(error)
                        .font(Typography.ui(TypeScale.meta))
                        .foregroundColor(Theme.danger)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func renameRow(_ tree: TreeEntry) -> some View {
        HStack(spacing: 8) {
            TextField("Tree name", text: $renameDraft)
                .textFieldStyle(.plain)
                .font(Typography.ui(TypeScale.ui))
                .foregroundColor(Theme.textStrong)
                .focused($renameFocused)
                .onSubmit { commitRename(tree.id) }
                .onExitCommand { renamingTreeId = nil }
                .padding(.horizontal, 10)
                .frame(height: 30)
                .background(RoundedRectangle(cornerRadius: 7).fill(Theme.elevated))
                .overlay(RoundedRectangle(cornerRadius: 7).stroke(Theme.accent.opacity(0.6), lineWidth: 1))
                .cursor(.iBeam)
            SecondaryButton(title: "Save") { commitRename(tree.id) }
            SecondaryButton(title: "Cancel") { renamingTreeId = nil }
        }
        .padding(.vertical, 4)
    }

    private func commitRename(_ id: UUID) {
        treeStore.rename(id, to: renameDraft)
        renamingTreeId = nil
    }
}

private struct TreeRow: View {
    let tree: TreeEntry
    let isActive: Bool
    let canRemove: Bool
    let onSelect: () -> Void
    let onRename: () -> Void
    let onReveal: () -> Void
    let onRemove: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button {
            if !isActive {
                onSelect()
            }
        } label: {
            HStack(spacing: 10) {
                TreeIcon()
                    .foregroundColor(isActive ? Theme.accent : (isHovered ? Theme.textPrimary : Theme.textTertiary))
                    .frame(width: 16, alignment: .center)
                VStack(alignment: .leading, spacing: 2) {
                    Text(tree.name)
                        .font(Typography.ui(TypeScale.listRow, isActive ? .semibold : .regular))
                        .foregroundColor(isActive ? Theme.textStrong : Theme.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Text(TreeStore.displayPath(tree.path))
                        .font(Typography.ui(TypeScale.meta))
                        .foregroundColor(Theme.textTertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 8)
                if isActive {
                    Text("Active")
                        .font(Typography.ui(TypeScale.meta, .medium))
                        .foregroundColor(Theme.accent)
                        .fixedSize()
                } else {
                    Text("Switch")
                        .font(Typography.ui(TypeScale.meta))
                        .foregroundColor(isHovered ? Theme.textStrong : Theme.textTertiary)
                        .fixedSize()
                }
            }
            .padding(.vertical, 8)
            .background {
                if isActive {
                    RoundedRectangle(cornerRadius: 6)
                        .fill(Theme.selected)
                        .padding(.horizontal, -8)
                } else if isHovered {
                    RoundedRectangle(cornerRadius: 6)
                        .fill(Theme.hover)
                        .padding(.horizontal, -8)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .cursor(isActive ? .arrow : .pointingHand)
        .animation(Motion.hover, value: isHovered)
        .onHover { isHovered = $0 }
        .contextMenu {
            if !isActive {
                Button("Switch to Tree", action: onSelect)
            }
            Button("Rename…", action: onRename)
            Button("Reveal in Finder", action: onReveal)
            if canRemove {
                Divider()
                Button("Remove from List", role: .destructive, action: onRemove)
            }
        }
        .accessibilityLabel("\(tree.name), \(TreeStore.displayPath(tree.path))\(isActive ? ", active" : "")")
    }
}

private struct ImportExportSettingsCard: View {
    let controller: OutlinerController
    @ObservedObject var transfer: TransferState
    let isNarrow: Bool
    @State private var opensMarkdown = MarkdownAssociation.isDefault
    @State private var viewerStatus: String? = MarkdownAssociation.isDefault ? MarkdownAssociation.Outcome.alreadyDefault.message : nil

    private func refreshViewerState() {
        let isDefault = MarkdownAssociation.isDefault
        if isDefault != opensMarkdown {
            opensMarkdown = isDefault
            viewerStatus = isDefault ? MarkdownAssociation.Outcome.alreadyDefault.message : nil
        }
    }

    var body: some View {
        Card(title: "Import & Export", contentPadding: 16) {
            VStack(alignment: .leading, spacing: 14) {
                SettingRow(stacked: isNarrow) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Logseq DB graph")
                            .font(Typography.ui(TypeScale.listRow, .medium))
                            .foregroundColor(Theme.textPrimary)
                        Text("Import pages, journals, blocks, tags, and favorites from a Logseq .sqlite export into the active tree")
                            .font(Typography.ui(TypeScale.meta))
                            .foregroundColor(Theme.textTertiary)
                    }
                } control: {
                    SecondaryButton(title: "Import Logseq…") {
                        TransferFilePanels.pickLogseqExport { path in
                            controller.startLogseqImport(sourcePath: path)
                        }
                    }
                    .disabled(transfer.isRunning)
                }

                Rectangle().fill(Theme.divider).frame(height: 1)

                SettingRow(stacked: isNarrow) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Markdown files")
                            .font(Typography.ui(TypeScale.listRow, .medium))
                            .foregroundColor(Theme.textPrimary)
                        Text("Import a Markdown file or folder as document pages")
                            .font(Typography.ui(TypeScale.meta))
                            .foregroundColor(Theme.textTertiary)
                    }
                } control: {
                    SecondaryButton(title: "Import Markdown…") {
                        TransferFilePanels.pickMarkdownSource { path in
                            controller.startMarkdownImport(sourcePath: path)
                        }
                    }
                    .disabled(transfer.isRunning)
                }

                Rectangle().fill(Theme.divider).frame(height: 1)

                SettingRow(stacked: isNarrow) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Default Markdown viewer")
                            .font(Typography.ui(TypeScale.listRow, .medium))
                            .foregroundColor(Theme.textPrimary)
                        Text(viewerStatus ?? "Open .md files from Finder and other apps in Pith, read-only and outside the tree")
                            .font(Typography.ui(TypeScale.meta))
                            .foregroundColor(Theme.textTertiary)
                    }
                } control: {
                    SecondaryButton(title: "Make Default") {
                        MarkdownAssociation.claim { outcome in
                            viewerStatus = outcome.message
                            opensMarkdown = MarkdownAssociation.isDefault
                        }
                    }
                    .disabled(opensMarkdown)
                }
                .onAppear(perform: refreshViewerState)
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                    refreshViewerState()
                }

                Rectangle().fill(Theme.divider).frame(height: 1)

                SettingRow(stacked: isNarrow) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Export as Markdown")
                            .font(Typography.ui(TypeScale.listRow, .medium))
                            .foregroundColor(Theme.textPrimary)
                        Text("Write a one-way Markdown mirror of the active tree to a folder")
                            .font(Typography.ui(TypeScale.meta))
                            .foregroundColor(Theme.textTertiary)
                    }
                } control: {
                    SecondaryButton(title: "Export…") {
                        TransferFilePanels.pickExportDirectory { path in
                            controller.startMarkdownExport(outDir: path)
                        }
                    }
                    .disabled(transfer.isRunning)
                }
            }
        }
    }
}
