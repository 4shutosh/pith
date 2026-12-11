import PithMacCore
import SwiftUI

struct PageActionsMenu: View {
    @ObservedObject var controller: OutlinerController
    @ObservedObject var unlinked: UnlinkedReferencesModel
    @ObservedObject var shortcuts: ShortcutStore
    @ObservedObject private var settings = AppSettings.shared
    let isSplit: Bool
    let pageTitle: String
    let onPerform: (AppAction) -> Void
    let onDismiss: () -> Void
    @State private var highlighted: AppAction?

    static let width: CGFloat = 272

    private var sections: [PageActionMenuSection] {
        PageActionMenuBuilder.sections(controller: controller, showTableOfContents: settings.showTableOfContents)
    }

    var body: some View {
        let currentSections = sections
        VStack(alignment: .leading, spacing: 1) {
            if isSplit {
                HStack(spacing: 8) {
                    Text("Focused pane")
                        .font(Typography.ui(TypeScale.label, .medium))
                        .foregroundColor(Theme.textTertiary)
                    Spacer(minLength: 0)
                    Text(pageTitle)
                        .font(Typography.ui(TypeScale.label, .semibold))
                        .foregroundColor(Theme.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .padding(.horizontal, 9)
                .padding(.top, 5)
                .padding(.bottom, 6)
                divider
            }

            if controller.listScreen?.filePath != nil {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Read-only local file")
                        .font(Typography.ui(TypeScale.label, .medium))
                        .foregroundColor(Theme.textTertiary)
                    Text(controller.file.displayPath)
                        .font(Typography.ui(TypeScale.meta))
                        .foregroundColor(Theme.textSecondary)
                        .lineLimit(2)
                        .truncationMode(.middle)
                }
                .padding(.horizontal, 9)
                .padding(.top, 5)
                .padding(.bottom, 6)
                divider
            }

            ForEach(Array(currentSections.enumerated()), id: \.element.id) { index, section in
                if index > 0 {
                    divider
                }
                ForEach(section.items) { item in
                    row(item)
                }
            }
        }
        .padding(5)
        .frame(width: Self.width, alignment: .topLeading)
        .background(Theme.elevated)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.elevatedBorder, lineWidth: 1))
        .shadow(color: Theme.shadow, radius: 18, y: 8)
        .keyScope(.overlay, whileEditingText: true) { handleKey($0, sections: currentSections) }
    }

    private var divider: some View {
        Rectangle()
            .fill(Theme.divider)
            .frame(height: 1)
            .padding(.vertical, 4)
            .padding(.horizontal, 4)
    }

    private func row(_ item: PageActionMenuItem) -> some View {
        let isFocused = highlighted == item.action && item.isEnabled
        let foreground: Color = {
            if item.isDestructive { return Theme.danger }
            return isFocused ? Theme.textStrong : Theme.textPrimary
        }()
        let iconColor: Color = {
            if item.isDestructive { return Theme.danger }
            if case .star(true) = item.icon { return Theme.accent }
            return isFocused ? Theme.textPrimary : Theme.textSecondary
        }()

        return Button {
            trigger(item)
        } label: {
            HStack(spacing: 9) {
                iconView(item.icon)
                    .foregroundColor(iconColor)
                    .frame(width: 15, height: 15)
                Text(item.title)
                    .font(Typography.ui(TypeScale.ui))
                    .foregroundColor(foreground)
                    .lineLimit(1)
                Spacer(minLength: 8)
                trailing(item)
            }
            .padding(.horizontal, 9)
            .frame(height: 30)
            .background(RoundedRectangle(cornerRadius: 6).fill(isFocused ? Theme.rowSelected : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .cursor(item.isEnabled ? .pointingHand : .arrow)
        .opacity(item.isEnabled ? 1 : 0.4)
        .allowsHitTesting(item.isEnabled)
        .onHover { inside in
            if inside, item.isEnabled {
                highlighted = item.action
            } else if !inside, highlighted == item.action {
                highlighted = nil
            }
        }
    }

    @ViewBuilder
    private func trailing(_ item: PageActionMenuItem) -> some View {
        HStack(spacing: 6) {
            if let count = item.badgeCount {
                Text("\(count)")
                    .font(Typography.ui(TypeScale.label))
                    .monospacedDigit()
                    .foregroundColor(Theme.textTertiary)
            }
            if let combo = shortcuts.combo(for: item.action) {
                Text(combo.displayString)
                    .font(Typography.ui(TypeScale.label))
                    .foregroundColor(Theme.textTertiary)
            }
            if item.isChecked {
                CheckIcon()
                    .foregroundColor(Theme.accent)
            }
        }
    }

    @ViewBuilder
    private func iconView(_ icon: PageActionIcon) -> some View {
        switch icon {
        case let .star(filled): StarIcon(filled: filled)
        case .document: PageIcon()
        case .outline: OutlineBulletsIcon()
        case .tag: HashIcon()
        case .linkedRefs: LinkIcon()
        case .unlinkedRefs: UnlinkedIcon()
        case .tableOfContents: TocIcon()
        case .collapseAll: FoldAllIcon()
        case .search: SearchIcon()
        case .rename: RenameIcon()
        case .copyLink: CopyIcon()
        case .export: ExportIcon()
        case .delete: TrashIcon()
        }
    }

    private func trigger(_ item: PageActionMenuItem) {
        guard item.isEnabled else { return }
        onPerform(item.action)
        if !item.keepsMenuOpen {
            onDismiss()
        }
    }

    private func handleKey(_ stroke: KeyStroke, sections: [PageActionMenuSection]) -> Bool {
        switch (stroke.key, stroke.modifiers) {
        case (.up, []):
            highlighted = PageActionMenuBuilder.nextHighlight(current: highlighted, delta: -1, sections: sections)
        case (.down, []):
            highlighted = PageActionMenuBuilder.nextHighlight(current: highlighted, delta: 1, sections: sections)
        case (.returnKey, []):
            if let highlighted,
               let item = sections.flatMap(\.items).first(where: { $0.action == highlighted && $0.isEnabled }) {
                trigger(item)
            }
        case (.escape, []):
            onDismiss()
        default:
            break
        }
        return true
    }
}
