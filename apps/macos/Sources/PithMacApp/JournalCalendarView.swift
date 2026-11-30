import PithCore
import PithMacCore
import SwiftUI

struct JournalCalendarView: View {
    @ObservedObject var controller: OutlinerController
    let history: JournalHistory
    let today: JournalDay
    @Binding var state: JournalCalendarState
    let width: CGFloat
    @ObservedObject private var settings = AppSettings.shared
    @State private var loaded: (pageId: String, preview: FfiLinkPreview)?
    @State private var hovered: JournalDay?
    @State private var pointer = CalendarPointer()

    private var layout: JournalCalendarLayout {
        JournalCalendarLayout(width: width)
    }

    private var selectedEntry: FfiJournalDay? {
        history.entry(state.selected)
    }

    private var preview: FfiLinkPreview? {
        guard let loaded, loaded.pageId == selectedEntry?.pageId else { return nil }
        return loaded.preview
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if layout.showsSidePreview {
                HStack(alignment: .top, spacing: JournalCalendarLayout.paneGap) {
                    dayPreview(compact: false)
                    monthColumn
                }
            } else {
                weekStrip
                dayPreview(compact: true)
            }
        }
        .task(id: selectedEntry?.pageId) {
            guard let pageId = selectedEntry?.pageId else { return }
            try? await Task.sleep(nanoseconds: 120_000_000)
            guard !Task.isCancelled else { return }
            if let preview = await controller.journalPreview(pageId: pageId) {
                loaded = (pageId, preview)
            }
        }
    }

    private func dayPreview(compact: Bool) -> some View {
        JournalDayPreview(
            day: state.selected,
            today: today,
            entry: selectedEntry,
            preview: preview,
            title: settings.formatJournalTitle(state.selected.iso),
            compact: compact,
            onOpen: { controller.openJournal(date: state.selected.iso) }
        )
    }

    private var weekStrip: some View {
        let week = state.selected.week
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 4) {
                MonthJumpButton(selected: state.selected, today: today, history: history) { day in
                    state.selected = day
                }
                .padding(.leading, -6)
                Spacer(minLength: 8)
                if !week.contains(today) {
                    StripTextButton(title: "Today", help: "Go to today (T)") { state.selected = today }
                }
                HStack(spacing: 2) {
                    StripArrow(forward: false, help: "Previous week with notes") {
                        state.selected = history.writtenWeek(from: state.selected, forward: false)
                    }
                    .disabled(!history.hasWrittenWeek(before: state.selected))
                    StripArrow(forward: true, help: "Next week with notes") {
                        state.selected = history.writtenWeek(from: state.selected, forward: true)
                    }
                }
                .padding(.trailing, -5)
            }
            VStack(spacing: 4) {
                HStack(spacing: JournalCalendarLayout.gap) {
                    ForEach(Array(JournalMonth.weekdayInitials.enumerated()), id: \.offset) { _, initial in
                        Text(initial)
                            .font(Typography.ui(TypeScale.label, .medium))
                            .foregroundColor(Theme.textTertiary)
                            .frame(maxWidth: .infinity)
                    }
                }
                HStack(spacing: JournalCalendarLayout.gap) {
                    ForEach(week) { day in
                        JournalDayCell(
                            day: day,
                            size: layout.cell,
                            isWritten: history.isWritten(day),
                            isToday: day == today,
                            isFuture: day > today,
                            isSelected: day == state.selected,
                            onOpen: { controller.openJournal(date: day.iso) }
                        )
                        .frame(maxWidth: .infinity)
                        .onHover { inside in
                            if inside && day != state.selected { state.selected = day }
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var monthColumn: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: JournalCalendarLayout.gap) {
                ForEach(Array(JournalMonth.weekdayInitials.enumerated()), id: \.offset) { _, initial in
                    Text(initial)
                        .font(Typography.ui(TypeScale.label, .medium))
                        .foregroundColor(Theme.textTertiary)
                        .frame(width: layout.column)
                }
            }
            .padding(.bottom, 8)
            Rectangle().fill(Theme.divider).frame(height: 1)
            ScrollViewReader { proxy in
                ScrollView(showsIndicators: false) {
                    LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                        ForEach(history.months(today: today, selected: state.selected)) { month in
                            Section {
                                JournalMonthGrid(
                                    month: month,
                                    column: layout.column,
                                    cell: layout.cell,
                                    written: history.writtenDays(in: month),
                                    today: today,
                                    selectedDay: state.selected.calendarMonth == month ? state.selected.day : nil,
                                    pointer: pointer,
                                    onOpen: { day in
                                        state.selected = day
                                        controller.openJournal(date: day.iso)
                                    }
                                )
                                .equatable()
                                .padding(.bottom, 10)
                            } header: {
                                JournalMonthHeader(month: month)
                                    .background(PointerRegion(pointer: pointer, region: .blocker))
                            }
                            .id(month.id)
                        }
                    }
                    .padding(.bottom, 24)
                    .background(
                        ScrollActivityProbe(
                            settleDelay: ScrollHoverGate.quietAfterScroll,
                            onScroll: { pointer.noteScroll() },
                            onPointerMove: { pointer.pointerMoved(to: $0) },
                            onSettle: { pointer.resolve($0) }
                        )
                    )
                }
                .onAppear {
                    proxy.scrollTo(state.selected.calendarMonth.id, anchor: .top)
                    pointer.onPoint = { day in
                        guard day != state.selected else { return }
                        hovered = day
                        state.selected = day
                    }
                }
                .onChange(of: state.selected) { day in
                    guard day != hovered else { return }
                    hovered = nil
                    withAnimation(Motion.fast) { proxy.scrollTo(day) }
                }
            }
        }
        .frame(width: layout.gridWidth, alignment: .leading)
    }
}

private struct StripArrow: View {
    let forward: Bool
    let help: String
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            ChevronIcon(expanded: false)
                .rotationEffect(.degrees(forward ? 0 : 180))
                .foregroundColor(!isEnabled ? Theme.bullet : isHovered ? Theme.textStrong : Theme.textTertiary)
                .frame(width: 24, height: 24)
                .background(RoundedRectangle(cornerRadius: 6).fill(isHovered && isEnabled ? Theme.hover : Color.clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(PressButtonStyle(scale: 0.9))
        .cursor(isEnabled ? .pointingHand : .arrow)
        .onHover { isHovered = $0 }
        .help(help)
        .accessibilityLabel(help)
    }
}

private struct StripTextButton: View {
    let title: String
    let help: String
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(Typography.ui(TypeScale.meta, .medium))
                .foregroundColor(isHovered ? Theme.textStrong : Theme.textSecondary)
                .padding(.horizontal, 8)
                .frame(height: 24)
                .background(RoundedRectangle(cornerRadius: 6).fill(isHovered ? Theme.hover : Color.clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(PressButtonStyle(scale: 0.96))
        .cursor(.pointingHand)
        .onHover { isHovered = $0 }
        .help(help)
    }
}

private struct MonthJumpButton: View {
    let selected: JournalDay
    let today: JournalDay
    let history: JournalHistory
    let onPick: (JournalDay) -> Void
    @State private var isOpen = false
    @State private var isHovered = false

    var body: some View {
        Button {
            isOpen.toggle()
        } label: {
            HStack(spacing: 5) {
                Text(selected.calendarMonth.title)
                    .font(Typography.ui(TypeScale.ui, .semibold))
                    .foregroundColor(Theme.textStrong)
                    .lineLimit(1)
                ChevronIcon(expanded: true)
                    .foregroundColor(isHovered ? Theme.textPrimary : Theme.textTertiary)
            }
            .padding(.horizontal, 6)
            .frame(height: 24)
            .background(RoundedRectangle(cornerRadius: 6).fill(isHovered ? Theme.hover : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressButtonStyle(scale: 0.96))
        .cursor(.pointingHand)
        .animation(Motion.hover, value: isHovered)
        .onHover { isHovered = $0 }
        .help("Jump to a day in another month")
        .accessibilityLabel("Choose month, \(selected.calendarMonth.title)")
        .popover(isPresented: $isOpen, arrowEdge: .bottom) {
            JournalMonthPicker(selected: selected, today: today, history: history) { day in
                isOpen = false
                onPick(day)
            }
        }
    }
}

private struct JournalMonthPicker: View {
    let selected: JournalDay
    let today: JournalDay
    let history: JournalHistory
    let onPick: (JournalDay) -> Void
    @State private var month: JournalMonth?
    @State private var pointer = CalendarPointer()

    private static let column: CGFloat = 30
    private static let cell: CGFloat = 28

    var body: some View {
        let shown = month ?? selected.calendarMonth
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 2) {
                StripArrow(forward: false, help: "Previous month") { month = shown.adding(months: -1) }
                Text(shown.title)
                    .font(Typography.ui(TypeScale.ui, .semibold))
                    .foregroundColor(Theme.textStrong)
                    .frame(maxWidth: .infinity)
                StripArrow(forward: true, help: "Next month") { month = shown.adding(months: 1) }
            }
            HStack(spacing: JournalCalendarLayout.gap) {
                ForEach(Array(JournalMonth.weekdayInitials.enumerated()), id: \.offset) { _, initial in
                    Text(initial)
                        .font(Typography.ui(TypeScale.label, .medium))
                        .foregroundColor(Theme.textTertiary)
                        .frame(width: Self.column)
                }
            }
            JournalMonthGrid(
                month: shown,
                column: Self.column,
                cell: Self.cell,
                written: history.writtenDays(in: shown),
                today: today,
                selectedDay: selected.calendarMonth == shown ? selected.day : nil,
                pointer: pointer,
                onOpen: onPick
            )
            .frame(height: (Self.cell + JournalCalendarLayout.gap) * 6, alignment: .top)
        }
        .padding(12)
    }
}

private struct JournalMonthHeader: View {
    let month: JournalMonth

    var body: some View {
        Text(month.title)
            .font(Typography.ui(TypeScale.ui, .semibold))
            .foregroundColor(Theme.textStrong)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 14)
            .padding(.bottom, 8)
            .background(Theme.canvas)
            .accessibilityAddTraits(.isHeader)
    }
}

private final class WeakView {
    weak var view: NSView?

    init(_ view: NSView) {
        self.view = view
    }
}

private enum PointerRegionKind {
    case blocker
    case month(JournalMonth, column: CGFloat, row: CGFloat)
}

@MainActor
private final class CalendarPointer {
    private let gate = ScrollHoverGate()
    private var regions: [(view: WeakView, kind: PointerRegionKind)] = []
    var onPoint: ((JournalDay) -> Void)?

    func register(_ view: NSView, as kind: PointerRegionKind) {
        regions.removeAll { $0.view.view == nil || $0.view.view === view }
        regions.append((WeakView(view), kind))
    }

    func noteScroll() {
        gate.noteScroll(at: ProcessInfo.processInfo.systemUptime)
    }

    func pointerMoved(to windowPoint: NSPoint) {
        guard gate.allowsHover(at: ProcessInfo.processInfo.systemUptime) else { return }
        resolve(windowPoint)
    }

    func resolve(_ windowPoint: NSPoint) {
        var hit: JournalDay?
        for region in regions {
            guard let view = region.view.view, view.window != nil else { continue }
            let local = view.convert(windowPoint, from: nil)
            guard view.bounds.contains(local) else { continue }
            switch region.kind {
            case .blocker:
                return
            case let .month(month, column, row):
                let fromTop = NSPoint(x: local.x, y: view.isFlipped ? local.y : view.bounds.height - local.y)
                hit = month.day(at: fromTop, column: column, row: row, gap: JournalCalendarLayout.gap)
            }
        }
        if let hit {
            onPoint?(hit)
        }
    }
}

private struct PointerRegion: NSViewRepresentable {
    let pointer: CalendarPointer
    let region: PointerRegionKind

    func makeNSView(context: Context) -> NSView {
        let view = PassthroughView()
        pointer.register(view, as: region)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        pointer.register(nsView, as: region)
    }
}

private final class PassthroughView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }
}

private struct JournalMonthGrid: View, Equatable {
    let month: JournalMonth
    let column: CGFloat
    let cell: CGFloat
    let written: Set<Int>
    let today: JournalDay
    let selectedDay: Int?
    let pointer: CalendarPointer
    let onOpen: (JournalDay) -> Void

    static func == (lhs: JournalMonthGrid, rhs: JournalMonthGrid) -> Bool {
        lhs.month == rhs.month
            && lhs.column == rhs.column
            && lhs.cell == rhs.cell
            && lhs.written == rhs.written
            && lhs.today == rhs.today
            && lhs.selectedDay == rhs.selectedDay
    }

    var body: some View {
        VStack(alignment: .leading, spacing: JournalCalendarLayout.gap) {
            ForEach(Array(month.weeks.enumerated()), id: \.offset) { _, week in
                HStack(spacing: JournalCalendarLayout.gap) {
                    ForEach(0..<7, id: \.self) { index in
                        if let day = week[index] {
                            JournalDayCell(
                                day: day,
                                size: cell,
                                isWritten: written.contains(day.day),
                                isToday: day == today,
                                isFuture: day > today,
                                isSelected: day.day == selectedDay,
                                onOpen: { onOpen(day) }
                            )
                            .frame(width: column)
                            .id(day)
                        } else {
                            Color.clear.frame(width: column, height: cell)
                        }
                    }
                }
            }
        }
        .background(PointerRegion(pointer: pointer, region: .month(month, column: column, row: cell)))
    }
}

private struct JournalDayCell: View {
    let day: JournalDay
    let size: CGFloat
    let isWritten: Bool
    let isToday: Bool
    let isFuture: Bool
    let isSelected: Bool
    let onOpen: () -> Void

    var body: some View {
        let iso = day.iso
        Button(action: onOpen) {
            Text("\(day.day)")
                .font(Typography.ui(TypeScale.meta, isToday || isWritten ? .semibold : .regular))
                .monospacedDigit()
                .foregroundColor(numberColor)
                .frame(width: size, height: size)
                .overlay { outline }
                .overlay(alignment: .bottom) {
                    if isToday {
                        Capsule()
                            .fill(Theme.accent)
                            .frame(width: 10, height: 2)
                            .padding(.bottom, 5)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .cursor(.pointingHand)
        .help(isWritten ? "Open \(iso)" : "Start \(iso)")
        .accessibilityLabel(accessibilityLabel(iso))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func accessibilityLabel(_ iso: String) -> String {
        var parts = [iso]
        if isToday { parts.append("today") }
        parts.append(isWritten ? "has notes" : "empty")
        return parts.joined(separator: ", ")
    }

    @ViewBuilder
    private var outline: some View {
        if isSelected && isWritten {
            RoundedRectangle(cornerRadius: 7).strokeBorder(Theme.textStrong, lineWidth: 1.5)
        } else if isSelected {
            RoundedRectangle(cornerRadius: 7).strokeBorder(Theme.textStrong, style: JournalDotted.selected)
        }
    }

    private var numberColor: Color {
        if isToday || isWritten { return Theme.textStrong }
        return isFuture ? Theme.bullet : Theme.textTertiary
    }
}

private enum JournalDotted {
    static let selected = StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [0.1, 4])
    static let card = StrokeStyle(lineWidth: 1.25, lineCap: .round, dash: [0.1, 4.5])
}

private struct JournalDayPreview: View {
    let day: JournalDay
    let today: JournalDay
    let entry: FfiJournalDay?
    let preview: FfiLinkPreview?
    let title: String
    let compact: Bool
    let onOpen: () -> Void
    @State private var isHovered = false

    var body: some View {
        card
            .padding(20)
            .frame(maxWidth: .infinity, maxHeight: fillsHeight ? .infinity : nil, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 8).fill(entry == nil ? Color.clear : Theme.elevated))
            .overlay { border }
            .contentShape(Rectangle())
            .onTapGesture(perform: onOpen)
            .cursor(.pointingHand)
            .onHover { isHovered = $0 }
            .animation(Motion.hover, value: isHovered)
            .help(entry == nil ? "Start writing on \(day.iso)" : "Open \(day.iso)")
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(named: entry == nil ? "Start writing" : "Open", onOpen)
    }

    private var fillsHeight: Bool {
        compact && entry != nil
    }

    private var relativeLabel: some View {
        Text(JournalRelative.label(day, today: today))
            .font(Typography.ui(TypeScale.label))
            .foregroundColor(day == today ? Theme.accent : Theme.textTertiary)
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    SectionLabel(title: day.weekdayName)
                    Spacer(minLength: 8)
                    relativeLabel
                }
                Text(title)
                    .font(Typography.ui(TypeScale.sectionTitle, .semibold))
                    .tracking(-0.3)
                    .foregroundColor(Theme.textStrong)
                    .lineLimit(1)
                Text(meta)
                    .font(Typography.ui(TypeScale.meta))
                    .foregroundColor(Theme.textTertiary)
            }
            Rectangle().fill(Theme.divider).frame(height: 1)
            if fillsHeight {
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 14) { content }
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: .infinity, alignment: .top)
            } else {
                content
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 14) {
                    KeyHint(keys: "↵", label: entry == nil ? "Start writing" : "Open")
                    KeyHint(keys: "⌥←→", label: "Written days")
                    KeyHint(keys: "T", label: "Today")
                }
                HStack(spacing: 14) {
                    KeyHint(keys: "↵", label: entry == nil ? "Start writing" : "Open")
                    KeyHint(keys: "⌥←→", label: "Written days")
                }
                KeyHint(keys: "↵", label: entry == nil ? "Start writing" : "Open")
            }
        }
    }

    @ViewBuilder
    private var border: some View {
        if entry == nil {
            RoundedRectangle(cornerRadius: 8).strokeBorder(isHovered ? Theme.textSecondary : Theme.textTertiary, style: JournalDotted.card)
        } else {
            RoundedRectangle(cornerRadius: 8).strokeBorder(isHovered ? Theme.bullet : Theme.elevatedBorder, lineWidth: 1)
        }
    }

    private var meta: String {
        guard let entry else { return "Nothing written" }
        return "\(entry.blockCount) \(entry.blockCount == 1 ? "block" : "blocks")"
    }

    @ViewBuilder
    private var content: some View {
        if entry == nil {
            PreviewNote(text: emptyNote)
                .fixedSize(horizontal: false, vertical: true)
        } else if let preview {
            let lines = preview.lines
            VStack(alignment: .leading, spacing: 2) {
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    OutlineLine(depth: line.depth, spans: line.spans, isTarget: false)
                }
            }
            .padding(.horizontal, -6)
            if preview.totalBlocks > UInt64(lines.count) {
                PreviewNote(text: "+\(preview.totalBlocks - UInt64(lines.count)) more")
            }
        } else {
            Color.clear.frame(height: 60)
        }
    }

    private var emptyNote: String {
        if day == today { return "Nothing yet today. The page is created when you write." }
        if day > today { return "This day hasn't come yet. You can still plan it." }
        return "Nothing was written this day. The page is created only when you write."
    }
}
