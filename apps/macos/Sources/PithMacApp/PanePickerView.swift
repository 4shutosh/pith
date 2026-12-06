import AppKit
import PithCore
import PithMacCore
import SwiftUI

struct PanePickerView: View {
    @ObservedObject var controller: OutlinerController
    @ObservedObject var search: PaletteSearch
    @ObservedObject var settings: AppSettings = .shared
    let contentLeading: CGFloat
    let contentWidth: CGFloat
    @State private var selectedId: String?
    @State private var pointerAtLastChange = NSEvent.mouseLocation
    @FocusState private var fieldFocused: Bool

    private var query: String {
        search.input.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var rows: [PaletteRow] {
        PaletteResults.build(
            query: query,
            filter: .all,
            hits: search.query.trimmingCharacters(in: .whitespacesAndNewlines) == query ? search.hits : [],
            commands: [],
            recents: controller.recentPages,
            expanded: [],
            tabs: controller.pickerTabs?() ?? []
        ).rows.filter {
            if case .more = $0.kind { return false }
            return true
        }
    }

    private func selected(in rows: [PaletteRow]) -> PaletteRow? {
        rows.first { $0.id == selectedId } ?? rows.first
    }

    var body: some View {
        let rows = rows
        let active = selected(in: rows)
        ScrollViewReader { proxy in
            ScrollView {
                HStack(spacing: 0) {
                    VStack(alignment: .leading, spacing: 0) {
                        field
                            .padding(.bottom, 10)
                        ForEach(entries(rows)) { entry in
                            entryView(entry, isSelected: entry.row.id == active?.id)
                        }
                        if !rows.isEmpty {
                            Text("↑↓ to move   ↵ to open here   esc to close this split")
                                .font(Typography.ui(TypeScale.label))
                                .foregroundColor(Theme.textTertiary)
                                .padding(.top, 18)
                                .padding(.leading, 12)
                                .accessibilityHidden(true)
                        }
                        if rows.isEmpty {
                            Text(query.isEmpty ? "Type to find a page or block" : "No matches")
                                .font(Typography.ui(TypeScale.ui))
                                .foregroundColor(Theme.textTertiary)
                                .padding(.top, 10)
                                .padding(.leading, 12)
                        }
                    }
                    .frame(width: contentWidth, alignment: .leading)
                    .padding(.leading, contentLeading)
                    .padding(.top, EditorLayout.contentTop)
                    .padding(.bottom, 80)
                    Spacer(minLength: 0)
                }
            }
            .onChange(of: active?.id) { id in
                if let id {
                    proxy.scrollTo(id)
                }
            }
        }
        .onAppear { fieldFocused = true }
        .onChange(of: query) { text in
            controller.runSearch(text)
            selectedId = nil
            pointerAtLastChange = NSEvent.mouseLocation
        }
        .keyScope(.screen, whileEditingText: true) { handleKey($0, rows: rows) }
    }

    private struct Entry: Identifiable {
        let row: PaletteRow
        let header: String?
        var id: String { row.id }
    }

    private func entries(_ rows: [PaletteRow]) -> [Entry] {
        var previous: String?
        return rows.map { row in
            let header = row.section != previous ? row.section : nil
            previous = row.section
            return Entry(row: row, header: header)
        }
    }

    @ViewBuilder
    private func entryView(_ entry: Entry, isSelected: Bool) -> some View {
        if let header = entry.header {
            sectionHeader(header)
        }
        PanePickerRow(
            row: entry.row,
            isSelected: isSelected,
            dateFormat: settings.dateFormat,
            onHover: {
                guard NSEvent.mouseLocation != pointerAtLastChange else { return }
                selectedId = entry.row.id
            },
            onPick: { controller.pick(entry.row) }
        )
        .id(entry.row.id)
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(Typography.ui(TypeScale.label, .medium))
            .tracking(0.3)
            .foregroundColor(Theme.textTertiary)
            .padding(.top, 14)
            .padding(.bottom, 6)
            .padding(.leading, 12)
    }

    private var field: some View {
        HStack(spacing: 10) {
            SearchIcon(size: 15)
                .foregroundColor(Theme.textTertiary)
            TextField("Open a page, block or tab here", text: $search.input)
                .textFieldStyle(.plain)
                .font(Typography.ui(TypeScale.searchInput))
                .foregroundColor(Theme.textStrong)
                .focused($fieldFocused)
                .onSubmit {
                    if let row = selected(in: rows) {
                        controller.pick(row)
                    }
                }
        }
        .padding(.horizontal, 12)
        .frame(height: 44)
        .background(RoundedRectangle(cornerRadius: 9).fill(Theme.hover))
    }

    private func handleKey(_ stroke: KeyStroke, rows: [PaletteRow]) -> Bool {
        switch (stroke.key, stroke.modifiers) {
        case (.down, []):
            move(1, in: rows)
        case (.up, []):
            move(-1, in: rows)
        case (.escape, []):
            controller.dismissPicker?()
        default:
            return false
        }
        return true
    }

    private func move(_ delta: Int, in rows: [PaletteRow]) {
        guard !rows.isEmpty else { return }
        let current = rows.firstIndex { $0.id == selectedId } ?? 0
        selectedId = rows[min(rows.count - 1, max(0, current + delta))].id
    }
}

private struct PanePickerRow: View {
    let row: PaletteRow
    let isSelected: Bool
    let dateFormat: JournalDateFormat
    let onHover: () -> Void
    let onPick: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            icon
                .foregroundColor(isSelected ? Theme.textSecondary : Theme.textTertiary)
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 2) {
                title
                if case let .block(block) = row.kind {
                    Text(SearchPresentation.crumbs(of: block, format: dateFormat))
                        .font(Typography.ui(TypeScale.meta))
                        .foregroundColor(Theme.textTertiary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            if let trailing {
                Text(trailing)
                    .font(Typography.ui(TypeScale.meta))
                    .foregroundColor(Theme.textTertiary)
                    .lineLimit(1)
                    .fixedSize()
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .frame(minHeight: 36)
        .background(RoundedRectangle(cornerRadius: 7).fill(isSelected ? Theme.selected : Color.clear))
        .contentShape(Rectangle())
        .onTapGesture(perform: onPick)
        .onHover { if $0 { onHover() } }
        .cursor(.pointingHand)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    private var trailing: String? {
        switch row.kind {
        case let .tab(tab): return tab.paneCount > 1 ? "\(tab.paneCount) panes" : "Open tab"
        case let .page(page): return page.isJournal ? "Journal" : nil
        case .create: return "New page"
        case .block, .command, .more: return nil
        }
    }

    @ViewBuilder
    private var icon: some View {
        switch row.kind {
        case let .page(page):
            if page.isJournal { TodayIcon() } else { PageIcon() }
        case .tab:
            SplitIcon()
        case .create:
            PlusIcon().frame(width: 14, height: 14)
        case .block, .command, .more:
            Circle().fill(Theme.bullet).frame(width: 5, height: 5)
        }
    }

    @ViewBuilder
    private var title: some View {
        switch row.kind {
        case let .block(block):
            Text(SearchPresentation.highlighted(block.snippet))
                .font(Typography.ui(TypeScale.listRow))
                .foregroundColor(Theme.textPrimary)
                .lineLimit(2)
        case let .create(title):
            Text("Create page “\(title)”")
                .font(Typography.ui(TypeScale.listRow, .medium))
                .foregroundColor(Theme.textStrong)
                .lineLimit(1)
        default:
            Text(SearchPresentation.previewTitle(row.kind, format: dateFormat))
                .font(Typography.ui(TypeScale.listRow, .medium))
                .foregroundColor(Theme.textStrong)
                .lineLimit(1)
        }
    }
}
