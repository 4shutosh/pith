import AppKit
import Foundation
import PithCore
import PithMacCore
import XCTest

private func day(_ iso: String) -> JournalDay {
    guard let day = JournalDay(iso: iso) else {
        preconditionFailure("bad test date \(iso)")
    }
    return day
}

private func entry(_ iso: String, blocks: UInt32) -> FfiJournalDay {
    FfiJournalDay(date: iso, pageId: "page-\(iso)", blockCount: blocks)
}

final class JournalCalendarModelTests: XCTestCase {
    func testMonthsLayOutMondayFirstWeeksWithBlanksNotNeighbourDays() {
        let november = JournalMonth(year: 2026, month: 11)
        XCTAssertEqual(november.title, "November 2026")
        XCTAssertEqual(november.leadingBlanks, 6)
        XCTAssertEqual(november.days.count, 30)
        XCTAssertEqual(november.weeks.count, 6)
        XCTAssertEqual(november.weeks[0], [nil, nil, nil, nil, nil, nil, day("2026-11-01")])
        XCTAssertEqual(november.weeks[5], [day("2026-11-30"), nil, nil, nil, nil, nil, nil])

        let leap = JournalMonth(year: 2028, month: 2)
        XCTAssertEqual(leap.leadingBlanks, 1)
        XCTAssertEqual(leap.days.last, day("2028-02-29"))
        XCTAssertEqual(leap.weeks.count, 5)

        let plain = JournalMonth(year: 2027, month: 2)
        XCTAssertEqual(plain.leadingBlanks, 0)
        XCTAssertEqual(plain.days.count, 28)
        XCTAssertEqual(plain.weeks.count, 4)
    }

    func testDaysAndMonthsStepAcrossBoundaries() {
        XCTAssertEqual(day("2026-11-30").adding(days: 1), day("2026-12-01"))
        XCTAssertEqual(day("2026-01-01").adding(days: -1), day("2025-12-31"))
        XCTAssertEqual(day("2028-02-28").adding(days: 1), day("2028-02-29"))
        XCTAssertEqual(day("2027-02-28").adding(days: 1), day("2027-03-01"))
        XCTAssertEqual(day("2026-01-31").adding(months: 1), day("2026-02-28"))
        XCTAssertEqual(day("2025-12-15").adding(months: 1), day("2026-01-15"))
        XCTAssertEqual(day("2026-11-28").days(since: day("2026-10-28")), 31)
        XCTAssertEqual(day("2026-11-28").weekdayName, "Saturday")
        XCTAssertEqual(JournalMonth(year: 2026, month: 13), JournalMonth(year: 2027, month: 1))
        XCTAssertEqual(JournalMonth(year: 2026, month: 0), JournalMonth(year: 2025, month: 12))
        XCTAssertNil(JournalDay(iso: "2026-02-30"))
        XCTAssertNil(JournalDay(iso: "2026-2-03"))
    }

    func testHistorySpansFromTheFirstEntryToTodayOrTheSelectedDay() {
        let history = JournalHistory([entry("2026-08-03", blocks: 2), entry("2026-11-02", blocks: 9)])
        let today = day("2026-11-28")
        XCTAssertEqual(history.months(today: today, selected: today).map(\.id), ["2026-11", "2026-10", "2026-09", "2026-08"])
        XCTAssertEqual(
            history.months(today: today, selected: day("2027-01-05")).map(\.id),
            ["2027-01", "2026-12", "2026-11", "2026-10", "2026-09", "2026-08"]
        )
        XCTAssertEqual(JournalHistory.empty.months(today: today, selected: today).map(\.id), ["2026-11"])
        XCTAssertTrue(history.isWritten(day("2026-11-02")))
        XCTAssertFalse(history.isWritten(day("2026-11-03")))
    }

    func testRelativeLabels() {
        let today = day("2026-11-28")
        XCTAssertEqual(JournalRelative.label(today, today: today), "Today")
        XCTAssertEqual(JournalRelative.label(day("2026-11-27"), today: today), "Yesterday")
        XCTAssertEqual(JournalRelative.label(day("2026-11-29"), today: today), "Tomorrow")
        XCTAssertEqual(JournalRelative.label(day("2026-11-23"), today: today), "5 days ago")
        XCTAssertEqual(JournalRelative.label(day("2026-12-01"), today: today), "In 3 days")
    }

    func testKeysMoveByDayWeekMonthAndWrittenDay() {
        let history = JournalHistory([entry("2026-10-02", blocks: 1), entry("2026-11-20", blocks: 4)])
        let today = day("2026-11-28")
        var state = JournalCalendarState(selected: day("2026-11-30"))
        let steps: [(KeyStroke, String)] = [
            (KeyStroke(keyCode: 124), "2026-12-01"),
            (KeyStroke(keyCode: 126), "2026-11-24"),
            (KeyStroke(keyCode: 125), "2026-12-01"),
            (KeyStroke(keyCode: 123), "2026-11-30"),
            (KeyStroke(keyCode: 116), "2026-10-30"),
            (KeyStroke(keyCode: 121), "2026-11-30"),
            (KeyStroke(keyCode: 123, modifiers: [.option]), "2026-11-20"),
            (KeyStroke(keyCode: 123, modifiers: [.option]), "2026-10-02"),
            (KeyStroke(keyCode: 123, modifiers: [.option]), "2026-10-02"),
            (KeyStroke(keyCode: 124, modifiers: [.option]), "2026-11-20"),
            (KeyStroke(keyCode: 17, characters: "t"), "2026-11-28"),
        ]
        for (stroke, expected) in steps {
            XCTAssertEqual(state.handleKey(stroke, today: today, history: history), .moved)
            XCTAssertEqual(state.selected.iso, expected)
        }
        XCTAssertEqual(state.handleKey(KeyStroke(keyCode: 36), today: today, history: history), .open(today))
        XCTAssertNil(state.handleKey(KeyStroke(keyCode: 0, characters: "a"), today: today, history: history))
        XCTAssertEqual(KeyStroke(keyCode: 116).key, .pageUp)
        XCTAssertEqual(KeyStroke(keyCode: 121).key, .pageDown)
    }

    func testThePreviewSitsBesideTheMonthsOnlyWhenBothFit() {
        let wide = JournalCalendarLayout(width: 594)
        XCTAssertTrue(wide.showsSidePreview)
        XCTAssertEqual(wide.cell, 34)
        XCTAssertEqual(wide.gridWidth, 262)
        XCTAssertFalse(JournalCalendarLayout(width: 593).showsSidePreview)
        XCTAssertEqual(wide.column, 34)
        let narrow = JournalCalendarLayout(width: 593)
        XCTAssertEqual(narrow.column, 81)
        XCTAssertEqual(narrow.cell, 36)
        XCTAssertEqual(narrow.gridWidth, 591)
        XCTAssertEqual(JournalCalendarLayout(width: 400).gridWidth, 395)
        XCTAssertEqual(JournalCalendarLayout(width: 250).column, 32)
        XCTAssertEqual(JournalCalendarLayout(width: 250).cell, 32)
        XCTAssertEqual(JournalCalendarLayout(width: 250).gridWidth, 248)
    }

    func testMonthLengthsFollowTheGregorianLeapRules() {
        XCTAssertEqual(JournalMonth(year: 2100, month: 2).dayCount, 28)
        XCTAssertEqual(JournalMonth(year: 2000, month: 2).dayCount, 29)
        XCTAssertEqual(JournalMonth(year: 2024, month: 2).dayCount, 29)
        XCTAssertEqual(JournalMonth(year: 2026, month: 4).dayCount, 30)
        XCTAssertEqual(JournalMonth(year: 2026, month: 12).dayCount, 31)
        XCTAssertEqual(JournalMonth(year: 2100, month: 2).days.last, day("2100-02-28"))
        XCTAssertEqual(JournalMonth(year: 2026, month: 12).days.first, day("2026-12-01"))
    }

    func testHistoryIndexesWrittenDaysByMonth() {
        let history = JournalHistory([
            entry("2026-11-03", blocks: 1),
            entry("2026-11-25", blocks: 4),
            entry("2026-10-31", blocks: 2),
        ])
        XCTAssertEqual(history.writtenDays(in: JournalMonth(year: 2026, month: 11)), [3, 25])
        XCTAssertEqual(history.writtenDays(in: JournalMonth(year: 2026, month: 10)), [31])
        XCTAssertEqual(history.writtenDays(in: JournalMonth(year: 2026, month: 12)), [])
    }

    func testAWeekRunsMondayToSundayAroundAnyDay() {
        XCTAssertEqual(day("2026-07-15").week.map(\.iso), [
            "2026-07-13", "2026-07-14", "2026-07-15", "2026-07-16", "2026-07-17", "2026-07-18", "2026-07-19",
        ])
        XCTAssertEqual(day("2026-07-13").weekStart, day("2026-07-13"))
        XCTAssertEqual(day("2026-07-19").weekStart, day("2026-07-13"))
        XCTAssertEqual(day("2026-01-01").weekStart, day("2025-12-29"))
    }

    func testWeekArrowsSkipWeeksWithNothingWritten() {
        let history = JournalHistory([
            entry("2026-06-08", blocks: 1),
            entry("2026-07-02", blocks: 3),
            entry("2026-07-15", blocks: 8),
        ])
        XCTAssertEqual(history.writtenWeek(from: day("2026-07-15"), forward: false), day("2026-07-02"))
        XCTAssertEqual(history.writtenWeek(from: day("2026-07-02"), forward: false), day("2026-06-08"))
        XCTAssertEqual(history.writtenWeek(from: day("2026-06-10"), forward: false), day("2026-06-10"))
        XCTAssertEqual(history.writtenWeek(from: day("2026-06-08"), forward: true), day("2026-07-02"))
        XCTAssertEqual(history.writtenWeek(from: day("2026-07-01"), forward: true), day("2026-07-15"))
        XCTAssertEqual(history.writtenWeek(from: day("2026-07-15"), forward: true), day("2026-07-22"))
        XCTAssertTrue(history.hasWrittenWeek(before: day("2026-07-02")))
        XCTAssertFalse(history.hasWrittenWeek(before: day("2026-06-10")))
        XCTAssertFalse(JournalHistory.empty.hasWrittenWeek(before: day("2026-06-10")))
    }

    func testAPointInsideAMonthGridMapsToTheDayDrawnThere() {
        let november = JournalMonth(year: 2026, month: 11)
        func hit(_ x: CGFloat, _ y: CGFloat) -> JournalDay? {
            november.day(at: CGPoint(x: x, y: y), column: 40, row: 36, gap: 4)
        }
        XCTAssertEqual(hit(265, 1), day("2026-11-01"))
        XCTAssertEqual(hit(1, 41), day("2026-11-02"))
        XCTAssertEqual(hit(1, 201), day("2026-11-30"))
        XCTAssertEqual(hit(303, 161), day("2026-11-29"))
        XCTAssertNil(hit(1, 1))
        XCTAssertNil(hit(41, 41))
        XCTAssertNil(hit(1, 77))
        XCTAssertNil(hit(45, 201))
        XCTAssertNil(hit(308, 1))
        XCTAssertNil(hit(-1, 41))
    }

    func testHoverIsIgnoredUntilScrollingHasBeenQuietForAQuarterSecond() {
        let gate = ScrollHoverGate()
        XCTAssertTrue(gate.allowsHover(at: 5))
        gate.noteScroll(at: 10)
        XCTAssertFalse(gate.allowsHover(at: 10))
        XCTAssertFalse(gate.allowsHover(at: 10.2))
        XCTAssertTrue(gate.allowsHover(at: 10.25))
        gate.noteScroll(at: 10.3)
        XCTAssertFalse(gate.allowsHover(at: 10.4))
        XCTAssertTrue(gate.allowsHover(at: 11))
    }
}

@MainActor
final class JournalCalendarControllerTests: XCTestCase {
    private let setup = FfiTxMeta(writer: .user, actor: "setup", session: nil, summary: "seed", undoGroup: nil)

    func testOpeningAnEmptyDateCreatesNoPageUntilTheUserWritesText() throws {
        let graph = try PithGraph.openInMemory()
        let controller = try OutlinerController(graph: graph)
        controller.debounceNanoseconds = 60_000_000_000

        controller.openJournal(date: "2026-12-15")
        XCTAssertEqual(try graph.listPages().count, 0)
        XCTAssertEqual(controller.pendingJournalTitle, "2026-12-15")
        XCTAssertEqual(controller.journalHistory(), .empty)

        controller.ensureFirstBlockAndFocus()
        let blockId = try XCTUnwrap(controller.focusedBlockId)
        controller.updateDraft(blockId: blockId, text: "First note", isComposing: false)
        controller.flushDraft()

        XCTAssertEqual(try graph.listPages().count, 1)
        let history = controller.journalHistory()
        XCTAssertEqual(history.days.keys.map(\.iso), ["2026-12-15"])
        XCTAssertEqual(history.entry(day("2026-12-15"))?.blockCount, 1)
    }

    func testHistoryComesFromTheCoreAndCountsOnlyWrittenBlocks() throws {
        let graph = try PithGraph.openInMemory()
        let written = try graph.startJournal(date: "2026-11-12", meta: setup)
        _ = try graph.applyOps(ops: [.updateBlock(id: written.focusBlockId, content: "hello", expectedVersion: nil)], meta: setup)
        _ = try graph.startJournal(date: "2026-11-13", meta: setup)

        let controller = try OutlinerController(graph: graph)
        let history = controller.journalHistory()
        XCTAssertEqual(history.days.keys.map(\.iso), ["2026-11-12"])
        XCTAssertEqual(history.entry(day("2026-11-12"))?.pageId, try graph.journalPage(date: "2026-11-12")?.id)
    }
}
