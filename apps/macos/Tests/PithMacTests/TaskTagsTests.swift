import Foundation
import PithCore
import PithMacCore
import XCTest

@MainActor
final class TaskTagsTests: XCTestCase {
    private let setup = FfiTxMeta(writer: .user, actor: "setup", session: nil, summary: "seed", undoGroup: nil)

    private func page(_ graph: PithGraph, _ title: String) throws -> String {
        let id = newId()
        _ = try graph.applyOps(ops: [.createPage(id: id, title: title, journalDay: nil, documentMode: false)], meta: setup)
        return id
    }

    private func item(_ id: String, _ state: FfiTaskState) -> FfiTaskItem {
        let display = FfiBlockDisplay(taskState: nil, prefix: "", runs: [])
        let row = FfiFlatBlockRow(
            id: id,
            pageId: "p",
            parentId: nil,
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
        return FfiTaskItem(row: row, state: state, tagIds: [], ownTagIds: [], crumbs: [], updatedAt: 0, pageJournalDay: nil)
    }

    private func counts(todo: UInt32 = 0, doing: UInt32 = 0, waiting: UInt32 = 0, done: UInt32 = 0, canceled: UInt32 = 0) -> FfiTaskCounts {
        FfiTaskCounts(open: todo + doing + waiting, todo: todo, doing: doing, waiting: waiting, done: done, canceled: canceled)
    }

    private func tag(_ title: String, _ counts: FfiTaskCounts, isDefault: Bool = false) -> FfiTrackedTag {
        FfiTrackedTag(
            page: FfiPage(
                id: title,
                title: title,
                journalDay: nil,
                documentMode: false,
                favorite: false,
                tracked: true,
                defaultTag: isDefault,
                version: 1,
                updatedAt: 0
            ),
            counts: counts
        )
    }

    private func ids(_ groups: [TaskBoardGroup]) -> [[String]] {
        groups.map { $0.items.map(\.row.id) }
    }

    func testTheBoardGroupsInProgressFirstAndFilesCanceledUnderDone() {
        let groups = TaskBoard.groups([
            item("a", .todo),
            item("b", .done),
            item("c", .doing),
            item("d", .canceled),
            item("e", .waiting),
        ])
        XCTAssertEqual(groups.map(\.section), [.inProgress, .toDo, .waiting, .done])
        XCTAssertEqual(ids(groups), [["c"], ["a"], ["e"], ["b", "d"]])
    }

    func testATaskStaysInItsSectionUntilTheScreenReopens() {
        let model = TasksModel()
        model.open(.tag("pith"))
        model.show([item("a", .todo), item("b", .todo)], for: .tag("pith"))
        model.show([item("a", .doing), item("b", .todo), item("c", .doing)], for: .tag("pith"))
        XCTAssertEqual(model.groups.map(\.section), [.inProgress, .toDo])
        XCTAssertEqual(ids(model.groups), [["c"], ["a", "b"]])
        XCTAssertEqual(model.groups[1].items.first?.state, .doing)

        model.close()
        model.open(.tag("pith"))
        model.show([item("a", .doing), item("b", .todo)], for: .tag("pith"))
        XCTAssertEqual(ids(model.groups), [["a"], ["b"]])
    }

    func testResultsForAnotherScopeAreIgnored() {
        let model = TasksModel()
        model.open(.open)
        model.show([item("a", .todo)], for: .tag("pith"))
        XCTAssertFalse(model.isLoaded)
        XCTAssertEqual(model.groups, [])
    }

    func testLongSectionsShowTwentyUntilExpandedDoneOnATagAndToDoAcrossTags() {
        let todo = (1...25).map { item("t\($0)", .todo) }
        let done = (1...25).map { item("d\($0)", .done) }
        let doing = (1...25).map { item("n\($0)", .doing) }
        let groups = TaskBoard.groups(doing + todo + done)
        let shown = { (scope: TaskScope, expanded: Set<TaskBoardSection>) in
            groups.map { TaskBoard.shown($0, in: scope, expanded: expanded).count }
        }
        XCTAssertEqual(shown(.tag("pith"), []), [25, 25, 20])
        XCTAssertEqual(shown(.tag("pith"), [.done]), [25, 25, 25])
        XCTAssertEqual(shown(.open, []), [25, 20, 25])
        XCTAssertEqual(shown(.open, [.toDo]), [25, 25, 25])

        let model = TasksModel()
        model.open(.open)
        model.show(doing + todo, for: .open)
        XCTAssertEqual(model.visibleItems.count, 45)
        model.expanded.insert(.toDo)
        XCTAssertEqual(model.visibleItems.count, 50)
    }

    func testTagsWithNothingOpenFoldIntoQuietExceptTheDefault() {
        let rows = TagSidebarRows([
            tag("home", counts(done: 3), isDefault: true),
            tag("old", counts(done: 2, canceled: 1)),
            tag("pith", counts(todo: 1)),
            tag("reading", counts(waiting: 1)),
        ])
        XCTAssertEqual(rows.active.map(\.page.title), ["home", "pith", "reading"])
        XCTAssertEqual(rows.quiet.map(\.page.title), ["old"])
    }

    func testProgressIsTheShareOfSubtasksDone() {
        XCTAssertEqual(TaskProgress.fraction(.doing, rollup: FfiTaskRollup(done: 1, total: 4)), 0.25)
        XCTAssertEqual(TaskProgress.fraction(.doing, rollup: nil), 0.5)
        XCTAssertEqual(TaskProgress.fraction(.doing, rollup: FfiTaskRollup(done: 0, total: 0)), 0.5)
        XCTAssertEqual(TaskProgress.fraction(.done, rollup: FfiTaskRollup(done: 1, total: 4)), 1)
        XCTAssertEqual(TaskProgress.fraction(.todo, rollup: FfiTaskRollup(done: 3, total: 4)), 0)
        XCTAssertEqual(TaskProgress.fraction(counts(todo: 1, doing: 1, done: 2, canceled: 5)), 0.5)
        XCTAssertEqual(TaskProgress.fraction(counts()), 0)
    }

    func testATrackedPageLeavesFavoritesAndRecent() {
        func page(_ id: String, favorite: Bool, tracked: Bool) -> FfiPage {
            FfiPage(
                id: id,
                title: id,
                journalDay: nil,
                documentMode: false,
                favorite: favorite,
                tracked: tracked,
                defaultTag: false,
                version: 1,
                updatedAt: 0
            )
        }
        let library = PageLibrary([
            page("starred", favorite: true, tracked: false),
            page("starred tag", favorite: true, tracked: true),
            page("plain", favorite: false, tracked: false),
            page("plain tag", favorite: false, tracked: true),
        ])
        XCTAssertEqual(library.favorites.map(\.id), ["starred"])
        XCTAssertEqual(library.recents.map(\.id), ["plain"])
    }

    func testTheTaskMarkStyleDefaultsToArcAndIsRemembered() throws {
        let suite = "pith.test.taskmark.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(AppSettings(defaults: defaults).taskMarkStyle, .arc)
        AppSettings(defaults: defaults).taskMarkStyle = .gauge
        XCTAssertEqual(AppSettings(defaults: defaults).taskMarkStyle, .gauge)
    }

    func testAddingATagUsesTheHighlightedSuggestionElseWhatWasTyped() {
        let suggestions = ["errands", "reading"]
        XCTAssertEqual(TagNameDraft(text: "  new tag ").choice(from: suggestions), "new tag")
        XCTAssertNil(TagNameDraft(text: "   ").choice(from: suggestions))
        XCTAssertEqual(TagNameDraft(text: "er", highlighted: 1).choice(from: suggestions), "reading")

        var draft = TagNameDraft(text: "e")
        draft.move(1, count: 2)
        XCTAssertEqual(draft.highlighted, 0)
        draft.move(1, count: 2)
        draft.move(1, count: 2)
        XCTAssertEqual(draft.highlighted, 1)
        draft.move(-1, count: 2)
        draft.move(-1, count: 2)
        XCTAssertNil(draft.highlighted)
        draft.move(1, count: 0)
        XCTAssertNil(draft.highlighted)
    }

    func testAddingATagByNameTracksItAndOpensItsTasks() throws {
        let graph = try PithGraph.openInMemory()
        let notes = try page(graph, "Notes")
        _ = try graph.appendBlock(pageId: notes, text: "TODO buy milk #errands", meta: setup)
        let controller = try OutlinerController(graph: graph)
        XCTAssertTrue(controller.isAvailable(.addTagToSidebar))
        controller.perform(.addTagToSidebar)
        XCTAssertTrue(controller.isAddingTag)
        XCTAssertEqual(controller.tagSuggestions("err").map(\.page.title), ["errands"])

        controller.addTag(named: "#errands")
        XCTAssertFalse(controller.isAddingTag)
        let errands = try XCTUnwrap(try graph.listPages().first { $0.title == "errands" })
        XCTAssertTrue(errands.tracked)
        XCTAssertEqual(controller.listScreen, .tasks(.tag(errands.id)))
        XCTAssertEqual(controller.tagSuggestions(""), [])
    }

    func testTheStatusMenuListsEveryStateThenClearWithNumberKeys() {
        XCTAssertEqual(TaskStatusOption.all.map(\.title), ["To do", "Doing", "Waiting", "Done", "Canceled", "Clear"])
        XCTAssertEqual(TaskStatusOption.all.map(\.state), [.todo, .doing, .waiting, .done, .canceled, nil])
        XCTAssertEqual(TaskStatusOption.option(forKey: "3")?.state, .waiting)
        XCTAssertEqual(TaskStatusOption.option(forKey: "0")?.title, "Clear")
        XCTAssertNil(TaskStatusOption.option(forKey: "9"))
        XCTAssertEqual(TaskStatusOption.initialIndex(.done), 3)
        XCTAssertEqual(TaskStatusOption.initialIndex(.todo), 0)
    }

    func testTheStatusMenuOpensBelowTheIconAndStaysInsideTheWindow() {
        let menu = CGSize(width: 208, height: 240)
        let window = CGSize(width: 1280, height: 820)
        let icon = CGRect(x: 408, y: 238, width: 14, height: 14)
        XCTAssertEqual(MenuPlacement.origin(anchor: icon, menu: menu, container: window), CGPoint(x: 402, y: 256))
        let low = CGRect(x: 408, y: 700, width: 14, height: 14)
        XCTAssertEqual(MenuPlacement.origin(anchor: low, menu: menu, container: window), CGPoint(x: 402, y: 456))
        let right = CGRect(x: 1250, y: 100, width: 14, height: 14)
        XCTAssertEqual(MenuPlacement.origin(anchor: right, menu: menu, container: window), CGPoint(x: 1064, y: 118))
        let left = CGRect(x: 2, y: 100, width: 14, height: 14)
        XCTAssertEqual(MenuPlacement.origin(anchor: left, menu: menu, container: window), CGPoint(x: 8, y: 118))
        let tiny = CGSize(width: 300, height: 200)
        XCTAssertEqual(MenuPlacement.origin(anchor: CGRect(x: 40, y: 40, width: 14, height: 14), menu: menu, container: tiny), CGPoint(x: 34, y: 8))
    }

    func testPickingFromTheMenuSetsTheStateAndClosesIt() throws {
        let graph = try PithGraph.openInMemory()
        let notes = try page(graph, "Notes")
        let task = try graph.appendBlock(pageId: notes, text: "TODO write", meta: setup).focusBlockId
        let controller = try OutlinerController(graph: graph)
        controller.selectPage(notes)
        controller.openStatusMenu(StatusMenuRequest(blockId: task, current: .todo, anchor: .zero))
        controller.pickStatus(.waiting)
        XCTAssertNil(controller.statusMenu)
        XCTAssertEqual(try graph.blockRow(blockId: task)?.display.taskState, "WAITING")
    }

    func testPickingClearTurnsATaskBackIntoPlainText() throws {
        let graph = try PithGraph.openInMemory()
        let notes = try page(graph, "Notes")
        let task = try graph.appendBlock(pageId: notes, text: "DOING write the post", meta: setup).focusBlockId
        let controller = try OutlinerController(graph: graph)
        controller.selectPage(notes)
        controller.setTaskState(task, .done)
        XCTAssertEqual(try graph.blockRow(blockId: task)?.display.taskState, "DONE")
        controller.setTaskState(task, nil)
        let row = try XCTUnwrap(try graph.blockRow(blockId: task))
        XCTAssertNil(row.display.taskState)
        XCTAssertEqual(row.rawContent, "write the post")
    }

    func testTheLocationLineFormatsJournalDaysLikeEverywhereElse() {
        var task = item("a", .todo)
        task.crumbs = [FfiCrumb(blockId: nil, label: "2026-11-25"), FfiCrumb(blockId: "b", label: "Planning")]
        task.pageJournalDay = 20261125
        XCTAssertEqual(TaskBoard.crumbLine(task, format: .medium), "Nov 25, 2026 › Planning")
        task.pageJournalDay = nil
        XCTAssertEqual(TaskBoard.crumbLine(task, format: .medium), "2026-11-25 › Planning")
    }

    func testRowsShowOnlyTagsNotAlreadyWrittenInTheTaskOrTheScreenTag() {
        var task = item("a", .todo)
        task.tagIds = ["own", "parent", "screen", "home"]
        task.ownTagIds = ["own"]
        XCTAssertEqual(TaskBoard.sideTagIds(task, in: .tag("screen")), ["parent", "home"])
        XCTAssertEqual(TaskBoard.sideTagIds(task, in: .open), ["parent", "screen", "home"])
    }

    func testFilteringMatchesEveryWordAndTagChipsCountWhatIsListed() {
        var buy = item("buy", .todo)
        buy.crumbs = [FfiCrumb(blockId: nil, label: "Errands")]
        buy.tagIds = ["home"]
        var post = item("post", .doing)
        post.crumbs = [FfiCrumb(blockId: nil, label: "Blog")]
        post.tagIds = ["work", "home"]
        let loose = item("loose", .todo)
        let items = [buy, post, loose]
        let search = ["buy": "buy milk errands", "post": "write the post blog", "loose": "call mum"]
        let run = { (query: TaskQuery) in TaskBoard.apply(query, to: items, searchText: search).map(\.row.id) }
        XCTAssertEqual(run(TaskQuery(text: "blog post")), ["post"])
        XCTAssertEqual(run(TaskQuery(text: "MILK")), ["buy"])
        XCTAssertEqual(run(TaskQuery(text: "milk blog")), [])
        XCTAssertEqual(run(TaskQuery(tag: .tag("home"))), ["buy", "post"])
        XCTAssertEqual(run(TaskQuery(tag: .untagged)), ["loose"])
        XCTAssertEqual(run(TaskQuery(text: "call", tag: .tag("home"))), [])

        let home = FfiTrackedTag(page: FfiPage(id: "home", title: "home", journalDay: nil, documentMode: false, favorite: false, tracked: true, defaultTag: false, version: 1, updatedAt: 0), counts: counts())
        let work = FfiTrackedTag(page: FfiPage(id: "work", title: "work", journalDay: nil, documentMode: false, favorite: false, tracked: true, defaultTag: false, version: 1, updatedAt: 0), counts: counts())
        XCTAssertEqual(TaskBoard.tagChips(items, tags: [work, home]), [
            TaskTagChip(filter: .all, count: 3),
            TaskTagChip(filter: .tag("home"), count: 2),
            TaskTagChip(filter: .tag("work"), count: 1),
            TaskTagChip(filter: .untagged, count: 1),
        ])
    }

    func testSortingByOldestOrByPageKeepsOutlineOrderOnTies() {
        func dated(_ id: String, page: String, day: Int32?, at: Int64) -> FfiTaskItem {
            var task = item(id, .todo)
            task.crumbs = [FfiCrumb(blockId: nil, label: page)]
            task.pageJournalDay = day
            task.updatedAt = at
            return task
        }
        let items = [
            dated("j1", page: "2026-11-28", day: 20261128, at: 50),
            dated("p1", page: "Zeta", day: nil, at: 10),
            dated("j2", page: "2026-11-02", day: 20261102, at: 10),
            dated("p2", page: "alpha", day: nil, at: 30),
            dated("p3", page: "alpha", day: nil, at: 20),
        ]
        let run = { (sort: TaskSort) in TaskBoard.apply(TaskQuery(sort: sort), to: items, searchText: [:]).map(\.row.id) }
        XCTAssertEqual(run(.recent), ["j1", "p1", "j2", "p2", "p3"])
        XCTAssertEqual(run(.oldest), ["p1", "j2", "p3", "p2", "j1"])
        XCTAssertEqual(run(.page), ["p2", "p3", "p1", "j1", "j2"])
    }

    func testThePickerMarksTagsOnTheTaskInheritedOnesAndTheDefault() {
        let current = FfiTaskTags(own: ["own"], inherited: ["parent"], fallback: nil)
        XCTAssertEqual(TagPickerMark("own", in: current), .own)
        XCTAssertEqual(TagPickerMark("parent", in: current), .inherited)
        XCTAssertEqual(TagPickerMark("other", in: current), .none)
        XCTAssertEqual(TagPickerMark("home", in: FfiTaskTags(own: [], inherited: [], fallback: "home")), .fallback)
        XCTAssertEqual([TagPickerMark.own, .inherited, .fallback, .none].map(\.isOn), [true, true, true, false])
        XCTAssertEqual([TagPickerMark.own, .inherited, .fallback, .none].map(\.canToggle), [true, false, true, true])
    }

    func testThePickerAddsAndRemovesTagsAndTaskActionsSetWaitingAndCanceled() throws {
        let graph = try PithGraph.openInMemory()
        let notes = try page(graph, "Notes")
        let pith = try page(graph, "pith")
        _ = try graph.setTagTracked(pageId: pith, tracked: true, meta: setup)
        let task = try graph.appendBlock(pageId: notes, text: "TODO write the post", meta: setup).focusBlockId
        let controller = try OutlinerController(graph: graph)
        controller.selectPage(notes)
        controller.focusBlock(task)
        XCTAssertEqual(controller.actionTaskId, task)

        controller.openTagPicker()
        XCTAssertEqual(controller.tagPickerBlockId, task)
        XCTAssertEqual(controller.tagPickerTags, FfiTaskTags(own: [], inherited: [], fallback: nil))

        controller.toggleTaskTag(task, pith)
        XCTAssertEqual(controller.tagPickerTags, FfiTaskTags(own: [pith], inherited: [], fallback: nil))
        XCTAssertEqual(try graph.taskTags(blockId: task)?.own, [pith])

        controller.toggleTaskTag(task, pith)
        XCTAssertEqual(controller.tagPickerTags?.own, [])
        controller.closeTagPicker()
        XCTAssertNil(controller.tagPickerBlockId)

        controller.perform(.markTaskWaiting)
        XCTAssertEqual(try graph.blockRow(blockId: task)?.display.taskState, "WAITING")
        controller.perform(.cancelTask)
        XCTAssertEqual(try graph.blockRow(blockId: task)?.display.taskState, "CANCELED")
    }

    func testTagsRefreshOnlyWhenAChangeTouchesTasks() async throws {
        let graph = try PithGraph.openInMemory()
        let pith = try page(graph, "pith")
        _ = try graph.setTagTracked(pageId: pith, tracked: true, meta: setup)
        let controller = try OutlinerController(graph: graph)
        await controller.refreshTags().value
        XCTAssertEqual(controller.tags.tags.first?.counts, counts())

        _ = try graph.appendBlock(pageId: pith, text: "plain prose", meta: setup)
        controller.applyChanges()
        XCTAssertFalse(controller.isTagRefreshQueued)

        _ = try graph.appendBlock(pageId: pith, text: "TODO write the post", meta: setup)
        controller.applyChanges()
        XCTAssertTrue(controller.isTagRefreshQueued)
        await controller.refreshTags().value
        XCTAssertEqual(controller.tags.tags.first?.counts, counts(todo: 1))
    }

    func testTrackingATagFillsTheSidebarAndItsTaskScreen() async throws {
        let graph = try PithGraph.openInMemory()
        let pith = try page(graph, "pith")
        _ = try graph.appendBlock(pageId: pith, text: "DOING ship streams", meta: setup)
        _ = try graph.appendBlock(pageId: pith, text: "TODO write the post", meta: setup)
        let controller = try OutlinerController(graph: graph)
        controller.selectPage(pith)
        XCTAssertEqual(controller.title(for: .toggleTrackedTag), "Track as Tag")

        controller.perform(.toggleTrackedTag)
        await controller.refreshTags().value
        XCTAssertEqual(controller.tags.tags.map(\.page.title), ["pith"])
        XCTAssertEqual(controller.tags.tags.first?.counts, counts(todo: 1, doing: 1))
        XCTAssertEqual(controller.tags.counts.doing, 1)
        XCTAssertEqual(controller.title(for: .toggleTrackedTag), "Untrack Tag")
        XCTAssertEqual(controller.sidebarDestination, .tag(pith))

        controller.showTasks(.tag(pith))
        await controller.refreshTasks()?.value
        XCTAssertEqual(controller.sidebarDestination, .tag(pith))
        XCTAssertEqual(controller.tasks.groups.map(\.section), [.inProgress, .toDo])
        XCTAssertTrue(controller.isAvailable(.toggleTrackedTag))

        controller.goBack()
        XCTAssertNil(controller.listScreen)
        XCTAssertNil(controller.tasks.scope)
        controller.goForward()
        XCTAssertEqual(controller.listScreen, .tasks(.tag(pith)))
    }
}
