import Foundation
import PithCore
import PithMacCore
import XCTest

@MainActor
final class TaskWorkspaceTests: XCTestCase {
    private func item(
        _ id: String,
        _ state: FfiTaskState,
        page: String = "p",
        title: String = "Page",
        journalDay: Int32? = nil,
        ancestors: [String] = [],
        tags: [String] = []
    ) -> FfiTaskItem {
        let display = FfiBlockDisplay(taskState: nil, prefix: "", runs: [])
        let row = FfiFlatBlockRow(
            id: id,
            pageId: page,
            parentId: ancestors.last,
            orderKey: "a",
            depth: 0,
            rawContent: id,
            renderedContent: id,
            spans: [],
            kind: .paragraph,
            props: [],
            display: display,
            collapsed: false,
            hasChildren: false,
            taskRollup: nil,
            version: 1
        )
        let crumbs = [FfiCrumb(blockId: nil, label: title)] + ancestors.map { FfiCrumb(blockId: $0, label: $0) }
        return FfiTaskItem(row: row, state: state, tagIds: tags, ownTagIds: [], crumbs: crumbs, updatedAt: 0, pageJournalDay: journalDay)
    }

    private func ids(_ items: [FfiTaskItem]) -> [String] {
        items.map(\.row.id)
    }

    func testPagesListEachPageOnceInFirstSeenOrderAndFoldJournalDaysIntoOneEntry() {
        let pages = TaskBoard.pages([
            item("a", .todo, page: "app", title: "macOS app"),
            item("b", .todo, page: "d1", title: "2026-12-01", journalDay: 20261201),
            item("c", .doing, page: "sync", title: "Sync server"),
            item("d", .todo, page: "app", title: "macOS app"),
            item("e", .todo, page: "d2", title: "2026-11-26", journalDay: 20261126),
        ])

        XCTAssertEqual(pages, [
            TaskPageEntry(filter: .page("app"), title: "macOS app", count: 2),
            TaskPageEntry(filter: .journals, title: "", count: 2),
            TaskPageEntry(filter: .page("sync"), title: "Sync server", count: 1),
        ])
    }

    func testQueryNarrowsToOnePageOrToAllJournalDays() {
        let items = [
            item("a", .todo, page: "app"),
            item("b", .todo, page: "d1", journalDay: 20261201),
            item("c", .todo, page: "sync"),
            item("d", .todo, page: "d2", journalDay: 20261126),
        ]

        XCTAssertEqual(ids(TaskBoard.matching(TaskQuery(page: .page("sync")), in: items, searchText: [:])), ["c"])
        XCTAssertEqual(ids(TaskBoard.matching(TaskQuery(page: .journals), in: items, searchText: [:])), ["b", "d"])
        XCTAssertEqual(ids(TaskBoard.matching(TaskQuery(), in: items, searchText: [:])), ["a", "b", "c", "d"])
        XCTAssertTrue(TaskQuery(page: .journals).isFiltering)
    }

    func testPagesColumnShowsTenPagesUntilExpandedAndStartsWithAllPages() {
        let twelve = (1...12).map { TaskPageEntry(filter: .page("p\($0)"), title: "P\($0)", count: 1) }
        let one = [TaskPageEntry(filter: .page("app"), title: "macOS app", count: 2)]

        XCTAssertEqual(TaskScopeColumn.shownPages(twelve, expanded: false).map(\.title), ["P1", "P2", "P3", "P4", "P5", "P6", "P7", "P8", "P9", "P10"])
        XCTAssertEqual(TaskScopeColumn.shownPages(twelve, expanded: true).count, 12)
        XCTAssertEqual(TaskScopeColumn.shownPages(one, expanded: false), one)
        XCTAssertEqual(TaskScopeColumn.pageRows(one + [TaskPageEntry(filter: .journals, title: "", count: 1)]), [.all, .page("app"), .journals])
        XCTAssertEqual(TaskScopeColumn.pageRows([]), [.all])
    }

    func testScopeKeysStepThroughAColumnAndStopAtTheEnds() {
        let pages: [TaskPageFilter] = [.all, .page("app"), .journals]

        XCTAssertEqual(TaskScopeColumn.step(from: .page("app"), by: 1, in: pages), .journals)
        XCTAssertEqual(TaskScopeColumn.step(from: .page("app"), by: -1, in: pages), .all)
        XCTAssertEqual(TaskScopeColumn.step(from: .all, by: -1, in: pages), .all)
        XCTAssertEqual(TaskScopeColumn.step(from: .journals, by: 1, in: pages), .journals)
        XCTAssertEqual(TaskScopeColumn.step(from: .page("gone"), by: 1, in: pages), .all)
        XCTAssertNil(TaskScopeColumn.step(from: TaskPageFilter.all, by: 1, in: []))
    }

    func testLeftAndRightWalkPagesAndTasksAndStopAtTheEnds() {
        XCTAssertEqual(TaskKeyRegion.tasks.moved(.left), .pages)
        XCTAssertEqual(TaskKeyRegion.pages.moved(.left), .pages)
        XCTAssertEqual(TaskKeyRegion.pages.moved(.right), .tasks)
        XCTAssertEqual(TaskKeyRegion.tasks.moved(.right), .tasks)
        XCTAssertEqual(TaskKeyRegion.pages.moved(.up), .pages)
    }

    func testArrowKeysStepThroughTasks() {
        let grid = [["a1", "a2", "a3"]]

        XCTAssertEqual(TaskBoard.step(from: nil, .down, in: grid), "a1")
        XCTAssertEqual(TaskBoard.step(from: "a1", .down, in: grid), "a2")
        XCTAssertEqual(TaskBoard.step(from: "a3", .down, in: grid), "a3")
        XCTAssertEqual(TaskBoard.step(from: "a2", .up, in: grid), "a1")
        XCTAssertEqual(TaskBoard.step(from: "a1", .up, in: grid), "a1")
        XCTAssertNil(TaskBoard.step(from: "a2", .left, in: grid))
        XCTAssertNil(TaskBoard.step(from: "a2", .right, in: grid))
        XCTAssertNil(TaskBoard.step(from: nil, .down, in: [[]]))
    }

    func testOutlineGroupsByPageAndNestsATaskUnderItsNearestTaskAncestor() {
        let groups = TaskOutline.groups([
            item("parent", .doing, page: "app"),
            item("child", .todo, page: "app", ancestors: ["parent"]),
            item("grandchild", .todo, page: "app", ancestors: ["parent", "note", "child"]),
            item("underNote", .todo, page: "app", ancestors: ["plainBlock"]),
            item("viaNote", .todo, page: "app", ancestors: ["parent", "plainBlock"]),
            item("other", .todo, page: "sync"),
        ])

        XCTAssertEqual(groups.map(\.pageId), ["app", "sync"])
        XCTAssertEqual(groups[0].rows.map(\.item.row.id), ["parent", "child", "grandchild", "underNote", "viaNote"])
        XCTAssertEqual(groups[0].rows.map(\.depth), [0, 1, 2, 0, 1])
        XCTAssertEqual(groups[1].rows.map(\.depth), [0])
    }

    func testOutlineSortsJournalDaysNewestFirstAfterNamedPages() {
        let groups = TaskOutline.groups([
            item("j1", .todo, page: "d-oct", title: "2026-10-07", journalDay: 20261007),
            item("p1", .todo, page: "q2", title: "Q2 Tracker"),
            item("j2", .todo, page: "d-nov29", title: "2026-11-29", journalDay: 20261129),
            item("p2", .doing, page: "pith", title: "pith"),
            item("j3", .todo, page: "d-nov24", title: "2026-11-24", journalDay: 20261124),
        ])

        XCTAssertEqual(groups.map(\.pageId), ["q2", "pith", "d-nov29", "d-nov24", "d-oct"])
    }

    func testOutlineIndentStopsAtThreeLevels() {
        let groups = TaskOutline.groups([
            item("a", .todo),
            item("b", .todo, ancestors: ["a"]),
            item("c", .todo, ancestors: ["a", "b"]),
            item("d", .todo, ancestors: ["a", "b", "c"]),
            item("e", .todo, ancestors: ["a", "b", "c", "d"]),
        ])

        XCTAssertEqual(groups[0].rows.map(\.depth), [0, 1, 2, 3, 3])
    }

    func testCardLocationDropsThePageOnceThePageIsTheScope() {
        let task = item("t", .todo, page: "d1", title: "2026-11-27", journalDay: 20261127, ancestors: ["Release"])

        XCTAssertEqual(TaskBoard.location(task, format: .medium, within: .all), "Nov 27, 2026 › Release")
        XCTAssertEqual(TaskBoard.location(task, format: .medium, within: .journals), "Nov 27, 2026 › Release")
        XCTAssertEqual(TaskBoard.location(task, format: .medium, within: .page("d1")), "Release")
        XCTAssertEqual(TaskBoard.pageTitle(task, format: .medium), "Nov 27, 2026")
    }

    func testLayoutShowsSinglePagesRailWhenWideAndHidesWhenSinglePage() {
        let wide = TaskWorkspaceLayout(width: 960, hasPagesRail: true)
        XCTAssertTrue(wide.showsPagesRail)
        XCTAssertEqual(wide.mainWidth, 752)

        let justFits = TaskWorkspaceLayout(width: 628, hasPagesRail: true)
        XCTAssertTrue(justFits.showsPagesRail)
        XCTAssertEqual(justFits.mainWidth, 420)

        let narrow = TaskWorkspaceLayout(width: 627, hasPagesRail: true)
        XCTAssertFalse(narrow.showsPagesRail)
        XCTAssertEqual(narrow.mainWidth, 627)

        let singlePage = TaskWorkspaceLayout(width: 960, hasPagesRail: false)
        XCTAssertFalse(singlePage.showsPagesRail)
        XCTAssertEqual(singlePage.mainWidth, 960)
    }

    func testModelScopesOutlineToSelectedPageAndResetsWhenPageEmpties() {
        let model = TasksModel()
        model.open(.open)
        let app = item("a", .doing, page: "app", title: "macOS app")
        let sync = item("c", .todo, page: "sync", title: "Sync server")
        model.show([app, sync], for: .open)

        XCTAssertEqual(model.pages.map(\.title), ["macOS app", "Sync server"])
        model.select(.page(.page("sync")))
        XCTAssertEqual(model.outline.map(\.pageId), ["sync"])
        XCTAssertFalse(model.isEmpty)

        model.show([app], for: .open)
        XCTAssertEqual(model.query.page, .all)
        XCTAssertEqual(model.outline.map(\.pageId), ["app"])
    }

    func testStatusFilterNarrowsOutlineWhilePreservingStatusCounts() {
        let model = TasksModel()
        model.open(.tag("pith"))
        model.show([
            item("parent", .doing, tags: ["pith"]),
            item("child", .todo, ancestors: ["parent"], tags: ["pith"]),
            item("held", .waiting, tags: ["pith"]),
            item("finished", .done, tags: ["pith"]),
        ], for: .tag("pith"))

        XCTAssertEqual(model.statusCounts, [.inProgress: 1, .toDo: 1, .waiting: 1, .done: 1])

        model.query.status = .toDo
        XCTAssertEqual(model.outline[0].rows.map(\.item.row.id), ["child"])
        XCTAssertEqual(model.outline[0].rows.map(\.depth), [0])
        XCTAssertEqual(model.statusCounts, [.inProgress: 1, .toDo: 1, .waiting: 1, .done: 1])
        XCTAssertTrue(model.query.isFiltering)

        model.query.status = .done
        XCTAssertEqual(model.outline[0].rows.map(\.item.row.id), ["finished"])

        model.query.status = nil
        XCTAssertEqual(model.outline[0].rows.map(\.item.row.id), ["parent", "child", "held", "finished"])
    }

    func testStatusFilterKeyCyclesAcrossScopeFiltersThenAll() {
        XCTAssertEqual(TaskBoard.statusFilters(for: .open), [.toDo, .inProgress, .waiting])
        XCTAssertEqual(TaskBoard.statusFilters(for: .tag("pith")), [.toDo, .inProgress, .waiting, .done])

        XCTAssertEqual(TaskBoard.statusFilter(after: nil, for: .open), .toDo)
        XCTAssertEqual(TaskBoard.statusFilter(after: .toDo, for: .open), .inProgress)
        XCTAssertEqual(TaskBoard.statusFilter(after: .inProgress, for: .open), .waiting)
        XCTAssertNil(TaskBoard.statusFilter(after: .waiting, for: .open))

        XCTAssertEqual(TaskBoard.statusFilter(after: .waiting, for: .tag("pith")), .done)
        XCTAssertNil(TaskBoard.statusFilter(after: .done, for: .tag("pith")))
    }
}
