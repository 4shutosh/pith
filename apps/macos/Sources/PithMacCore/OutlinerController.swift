import Foundation
import os
import PithCore

public enum NavTarget: Equatable {
    case page(id: String, zoomedBlockId: String?)
    case pendingJournal(title: String)
    case allPages
    case shortcuts
    case settings
    case journals
    case newPage
    case tasks(TaskScope)
    case file(String)

    var pageId: String? {
        if case let .page(id, _) = self { return id }
        return nil
    }
}

struct FileFindJob {
    let query: String
    let jumpToActive: Bool
}

public enum OpenRequest: Equatable {
    case page(String)
    case block(String)
    case zoom(String)
    case journals
    case journal(String)
    case pageTitled(String)
    case screen(ListScreen)
    case file(path: String, anchor: String?)
    case tab(Int)
}

public enum AutoLoad: Equatable {
    case earlierRows
    case moreRows
    case olderJournals
}

struct AutoLoadView: Equatable {
    let pageId: String?
    let zoomedBlockId: String?
    let isJournalStream: Bool
}

public enum OpenPlacement: Equatable {
    case newTab
    case split(PaneDirection)
}

public enum ListScreen: Equatable {
    case allPages
    case shortcuts
    case settings
    case tasks(TaskScope)
    case picker
    case file(String)

    public var taskScope: TaskScope? {
        if case let .tasks(scope) = self { return scope }
        return nil
    }

    public var filePath: String? {
        if case let .file(path) = self { return path }
        return nil
    }
}

public enum SidebarDestination: Equatable {
    case journals
    case allPages
    case shortcuts
    case settings
    case tasks
    case tag(String)
    case page(String)
    case file(String)
}

@MainActor
public final class OutlinerController: ObservableObject {
    @Published public private(set) var library = PageLibrary()
    @Published public private(set) var journals: [FfiPage] = []
    @Published public private(set) var editingTitleOf: DisplayedView?
    @Published public var pendingPageDelete: FfiPage?
    @Published public var pendingPageRestore: (id: String, title: String)?
    @Published public private(set) var isJournalStream: Bool = false
    @Published public private(set) var journalSections: [JournalSection] = []
    @Published public private(set) var hasOlderJournals: Bool = false
    public var journalStreamDays: Int = 7
    public static let journalStreamStep = 7
    public static let unscrolledAutoLoadLimit = 3
    private var autoLoadsSinceScroll = 0
    private var starvedAutoLoad: AutoLoad?
    private var autoLoadView: AutoLoadView?
    static let libraryPatchLimit = 200
    @Published public var selectedPageId: String?
    @Published public private(set) var pendingPage: PendingPage?
    @Published public var rows: [FfiFlatBlockRow] = []
    @Published public var totalVisible: UInt64 = 0
    public let document: DocumentSession
    public let file: MarkdownFileModel
    @Published public private(set) var earlierRowsAnchor: EarlierRowsAnchor?
    @Published public var linkedReferences: [FfiLinkedReferenceGroup] = []

    public var linkedReferenceCount: Int {
        linkedReferences.reduce(0) { $0 + $1.items.count }
    }
    @Published public var focusedBlockId: String?
    @Published public var selectedBlockIds: Set<String> = []
    public var draftText: String = ""
    private var draftCaret = 0
    @Published public var requestedCursorOffset: Int?
    @Published public var cursorRequestSeq: UInt64 = 0
    @Published public private(set) var listScreen: ListScreen? {
        didSet {
            if listScreen?.taskScope == nil && tasks.scope != nil {
                tasks.close()
            }
            if oldValue?.filePath != nil && listScreen?.filePath == nil {
                closeFind()
                file.close()
            }
            if (oldValue == .picker) != (listScreen == .picker) {
                pickerChanged?()
            }
        }
    }
    @Published public var tagPickerBlockId: String?
    @Published public private(set) var isAddingTag = false
    @Published public private(set) var statusMenu: StatusMenuRequest?
    @Published public private(set) var tagPickerTags: FfiTaskTags?
    @Published public var zoomedBlockId: String?
    @Published public var breadcrumb: [FfiCrumb] = []
    @Published public var completion: CompletionState?
    @Published public var errorMessage: String?
    @Published public var canGoBack: Bool = false
    @Published public var canGoForward: Bool = false
    public var openInterceptor: ((OpenRequest) -> Bool)?
    public var openElsewhere: ((OpenRequest, OpenPlacement) -> Void)?
    public var paneActionAvailable: ((AppAction) -> Bool)?
    public var onChangesApplied: ((_ fromRemote: Bool) -> Void)?
    public var onFileOpened: ((String) -> Void)?
    public var pickerTabs: (() -> [PaletteTab])?
    public var pickTab: ((Int) -> Void)?
    public var dismissPicker: (() -> Void)?
    public var pickerChanged: (() -> Void)?

    public let graph: PithGraph
    public let worker: GraphWorker
    public let background: GraphWorker
    public let shortcuts: ShortcutStore
    public let search = PaletteSearch()
    public let find = FindState()
    public let directory = PageDirectoryModel()
    public let unlinked = UnlinkedReferencesModel()
    public let transfer: TransferState
    public let tags = TaskTagsModel()
    public let tasks = TasksModel()
    public let blockDrag = BlockDragState()
    public private(set) var sync: SyncStateModel!
    public let actor: String
    @Published public private(set) var todayTitle: String
    private let today: () throws -> String
    public var debounceNanoseconds: UInt64 = 300_000_000
    public var pageWindowLimit: UInt64 = 500

    private var draftBaseVersion: Int64 = 0
    private var draftBaseText: String = ""
    private var editPrefix: String = ""
    private var selectionAnchorId: String?
    private var selectionFocusId: String?
    private var backStack: [NavTarget] = []
    private var forwardStack: [NavTarget] = []
    private var isRestoringHistory: Bool = false
    private var undoGroup: String = newId()
    private var lastDataVersion: Int64 = 0
    private var changeCursor: FfiChangeCursor
    private var hasAdoptedPageLists = false
    private var completionTicket: UInt64 = 0
    private var completionDismissal = CompletionDismissal()
    private lazy var summariesFlight: SingleFlight<Void> = SingleFlight { [weak self] _ in
        guard let self else { return }
        do {
            directory.show(try await background.run { try $0.listPageSummaries() })
        } catch {
            report(error)
        }
    }
    private lazy var unlinkedFlight: SingleFlight<String> = SingleFlight { [weak self] pageId in
        guard let self else { return }
        do {
            let refs = try await worker.run { try $0.unlinkedReferences(pageId: pageId, limit: 50) }
            self.unlinked.show(refs, for: pageId)
        } catch {
            report(error)
        }
    }
    private lazy var tagsFlight: SingleFlight<Void> = SingleFlight { [weak self] _ in
        guard let self else { return }
        do {
            let overview = try await background.run { try $0.taskOverview() }
            self.tags.show(tags: overview.tags, counts: overview.counts)
        } catch {
            report(error)
        }
    }
    private lazy var tasksFlight: SingleFlight<TaskScope> = SingleFlight { [weak self] scope in
        guard let self else { return }
        do {
            let items = try await worker.run { graph in
                switch scope {
                case .open: return try graph.taskList(tagId: nil, state: nil, openOnly: true)
                case let .tag(id): return try graph.taskList(tagId: id, state: nil, openOnly: false)
                }
            }
            self.tasks.show(items, for: scope, tags: self.tags.tags)
        } catch {
            report(error)
        }
    }
    private lazy var fileFindFlight: SingleFlight<FileFindJob> = SingleFlight { [weak self] job in
        guard let self, let text = file.file?.text else { return }
        let found = await Task.detached(priority: .userInitiated) {
            findInMarkdown(text: text, query: job.query)
        }.value
        guard !fileFindFlight.hasPending, listScreen?.filePath != nil, file.file?.text == text,
              find.query.trimmingCharacters(in: .whitespacesAndNewlines) == job.query else { return }
        showFindMatches(found.map { FfiPageMatch(blockId: "", start: $0.start, len: $0.len) }, jumpToActive: job.jumpToActive)
    }
    private lazy var searchFlight: SingleFlight<String> = SingleFlight { [weak self] query in
        guard let self else { return }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            let hits = trimmed.isEmpty ? [] : try await worker.run { try $0.search(query: trimmed, limit: 100) }
            if !searchFlight.hasPending {
                search.show(query, hits: hits)
            }
        } catch {
            report(error)
        }
    }
    private lazy var completionFlight: SingleFlight<BlockCompletionJob> = SingleFlight { [weak self] job in
        guard let self else { return }
        await completeBlockReference(job)
    }
    private var lastEditedBlockId: String?
    private var verticalMoveColumn: Int?
    private var lastPlacedVerticalColumn: Int?
    private var isComposingIME: Bool = false
    private var isEditingRef: Bool = false
    private var debounceTask: Task<Void, Never>?
    private var windowOffset: UInt64 = 0
    private let signposter = OSSignposter(subsystem: "app.pith", category: "editor")

    public init(
        graph: PithGraph,
        actor: String = "me",
        shortcuts: ShortcutStore? = nil,
        worker: GraphWorker? = nil,
        background: GraphWorker? = nil,
        dbPath: String? = nil,
        credentialStore: SyncCredentialStore? = nil,
        autoStartSync: Bool = false,
        today: @escaping () throws -> String = { try journalTitle(date: nil) },
        adopting source: OutlinerController? = nil
    ) throws {
        self.graph = graph
        self.worker = worker ?? GraphWorker(graph: graph)
        self.background = background ?? GraphWorker(graph: graph, qos: .utility)
        self.document = DocumentSession(graph: graph, worker: self.worker)
        self.file = MarkdownFileModel(worker: self.worker)
        self.shortcuts = shortcuts ?? ShortcutStore.shared
        self.actor = actor
        self.today = today
        self.todayTitle = try today()
        self.lastDataVersion = try graph.dataVersion()
        self.changeCursor = try graph.changeCursor()
        self.isJournalStream = true
        self.transfer = source?.transfer ?? TransferState()
        self.sync = source?.sync ?? SyncStateModel(
            background: self.background,
            credentialStore: credentialStore ?? InMemoryCredentialStore(),
            accountKey: dbPath ?? "in-memory",
            onRemoteApplied: { [weak self] in
                self?.pollExternalChanges()
            },
            onJoinedReload: { [weak self] in
                self?.reloadAfterSyncJoin()
            },
            autoStart: autoStartSync
        )
        file.onLoaded = { [weak self] in
            guard let self, self.find.isOpen, self.listScreen?.filePath != nil else { return }
            self.refreshFindMatches(jumpToActive: false)
        }
        document.host = DocumentSession.Host(
            meta: { [weak self] summary, group in
                FfiTxMeta(writer: .user, actor: self?.actor ?? actor, session: nil, summary: summary, undoGroup: group)
            },
            isShowing: { [weak self] pageId in self?.selectedPageId == pageId && self?.isDocumentPage == true },
            didSave: { [weak self] in self?.applyChanges() },
            report: { [weak self] error in self?.report(error) },
            notice: { [weak self] message in self?.errorMessage = message },
            debounceNanoseconds: { [weak self] in self?.debounceNanoseconds ?? 0 }
        )
        if let source {
            library = source.library
            journals = source.journals
            changeCursor = source.changeCursor
            hasAdoptedPageLists = true
        }
        try showTodayJournal()
        refreshTags()
    }

    public var currentPage: FfiPage? {
        guard let id = selectedPageId else { return nil }
        return library[id]
    }

    public var pageTitle: String? {
        if let page = currentPage {
            return page.title
        }
        return pendingPage?.title
    }

    public var pendingJournalTitle: String? {
        get {
            if case let .journal(date) = pendingPage { return date }
            return nil
        }
        set {
            pendingPage = newValue.map(PendingPage.journal)
        }
    }

    public var isNewUnsavedPage: Bool {
        guard listScreen == nil, case .untitled = pendingPage else { return false }
        return true
    }

    public var displayed: DisplayedView {
        DisplayedView(
            listScreen: listScreen,
            isJournalStream: isJournalStream,
            pageId: selectedPageId,
            zoomedBlockId: zoomedBlockId,
            pendingPage: pendingPage
        )
    }

    public var isShowingToday: Bool {
        listScreen == nil && pageTitle == todayTitle
    }

    public var isShowingJournal: Bool {
        listScreen == nil && (pendingJournalTitle != nil || currentPage?.journalDay != nil)
    }

    public var isDocumentPage: Bool {
        listScreen == nil && !isJournalStream && zoomedBlockId == nil && currentPage?.documentMode == true
    }


    public var currentJournalDate: String? {
        if let pending = pendingJournalTitle { return pending }
        if let page = currentPage, page.journalDay != nil { return page.title }
        return nil
    }

    public var favoritePages: [FfiPage] {
        library.favorites
    }

    public var hasMoreRows: Bool {
        !isJournalStream && windowOffset + UInt64(rows.count) < totalVisible
    }

    public var rowsAbove: UInt64 {
        hasEarlierRows ? windowOffset : 0
    }

    public var rowsBelow: UInt64 {
        hasMoreRows ? totalVisible - windowOffset - UInt64(rows.count) : 0
    }

    public var hasEarlierRows: Bool {
        !isJournalStream && zoomedBlockId == nil && windowOffset > 0
    }

    public var isShowingAllPages: Bool {
        listScreen == .allPages
    }

    public var recentPages: [FfiPage] {
        library.recents
    }

    public var sidebarDestination: SidebarDestination? {
        switch listScreen {
        case .allPages: return .allPages
        case .shortcuts: return .shortcuts
        case .settings: return .settings
        case .tasks(.open): return .tasks
        case let .tasks(.tag(id)): return .tag(id)
        case .picker: return nil
        case let .file(path): return .file(path)
        case nil: break
        }
        if let page = currentPage, page.tracked, zoomedBlockId == nil {
            return .tag(page.id)
        }
        if isJournalStream && zoomedBlockId == nil {
            return .journals
        }
        if let id = selectedPageId,
           favoritePages.contains(where: { $0.id == id }) || recentPages.contains(where: { $0.id == id }) {
            return .page(id)
        }
        return isShowingJournal ? .journals : nil
    }

    private func loadEverything() {
        if hasAdoptedPageLists {
            hasAdoptedPageLists = false
            loadView()
            refreshTasks()
            return
        }
        do {
            let fresh = try graph.changeCursor()
            try reloadPageLists()
            changeCursor = fresh
        } catch {
            report(error)
        }
        loadView()
        refreshTags()
        refreshTasks()
    }

    private func loadView() {
        do {
            let changes = try graph.changesAfter(cursor: changeCursor)
            changeCursor = changes.cursor
            if changes.reloadAll {
                try reloadPageLists()
            } else if !changes.pages.isEmpty {
                try refreshLibrary(changes.pages)
                try reloadJournals()
                forgetDeletedPages(changes.pages)
            }
            if try leaveDeletedViewIfNeeded() {
                return
            }
            try resolvePendingJournal()
            try loadVisible()
            try refreshPageExtras(unlinked: true)
            reconcileFocusAndSelection()
            if find.isOpen {
                refreshFindMatches(jumpToActive: false)
            }
            errorMessage = nil
        } catch {
            report(error)
        }
    }

    public func applyChanges(fromRemote: Bool = false) {
        do {
            let previousCursor = changeCursor
            let changes = try graph.changesAfter(cursor: changeCursor)
            let plan = RefreshPlan.make(changes, visiblePages: visiblePageIds, loadedRows: loadedRowIds)
            changeCursor = changes.cursor
            if !fromRemote && changes.cursor != previousCursor {
                sync.noteLocalWrite()
            }
            if changes.cursor != previousCursor {
                onChangesApplied?(fromRemote)
            }
            if changes.reloadAll || changes.tasksChanged {
                refreshTags()
                refreshTasks()
            }
            guard !plan.isEmpty else { return }
            if plan.reloadAll {
                try reloadPageLists()
                forgetDeletedPages(Array(Set(backStack.compactMap(\.pageId) + forwardStack.compactMap(\.pageId))))
                if try leaveDeletedViewIfNeeded() {
                    return
                }
                loadView()
                adoptExternalEditOfFocusedBlock()
                return
            }
            var reloadVisible = plan.reloadVisible
            if plan.reloadPageLists {
                let streamDays = journals.map(\.id)
                try refreshLibrary(changes.pages)
                try reloadJournals()
                forgetDeletedPages(changes.pages)
                if try leaveDeletedViewIfNeeded() {
                    return
                }
                if try resolvePendingJournal() || (isJournalStream && journals.map(\.id) != streamDays) {
                    reloadVisible = true
                }
            }
            if reloadVisible {
                try loadVisible()
            } else if !plan.patchRows.isEmpty, isDocumentPage, let pageId = selectedPageId {
                document.refresh(pageId: pageId)
            } else if !plan.patchRows.isEmpty {
                try patchRows(plan.patchRows)
            }
            try refreshPageExtras(unlinked: plan.touchesOtherPages)
            if listScreen == .allPages {
                refreshPageSummaries()
            }
            reconcileFocusAndSelection()
            if find.isOpen && (reloadVisible || plan.changesVisibleRows) {
                refreshFindMatches(jumpToActive: false)
            }
            adoptExternalEditOfFocusedBlock()
            errorMessage = nil
        } catch {
            report(error)
        }
    }

    public var isTagRefreshQueued: Bool {
        tagsFlight.hasPending
    }

    @discardableResult
    public func refreshTags() -> Task<Void, Never> {
        tagsFlight.submit(())
    }

    @discardableResult
    public func refreshTasks() -> Task<Void, Never>? {
        guard let scope = listScreen?.taskScope else { return nil }
        return tasksFlight.submit(scope)
    }

    public func showTasks(_ scope: TaskScope) {
        record("show tasks")
        if openInterceptor?(.screen(.tasks(scope))) == true { return }
        pushHistoryIfNeeded(for: .tasks(scope))
        clearSelection()
        leaveBlock()
        closeFind()
        isJournalStream = false
        tasks.close()
        tasks.open(scope)
        listScreen = .tasks(scope)
        refreshTasks()
    }

    public var tagActionPage: FfiPage? {
        if let id = listScreen?.taskScope?.tagId {
            return library[id]
        }
        guard listScreen == nil, zoomedBlockId == nil, !isJournalStream, let page = currentPage, page.journalDay == nil else {
            return nil
        }
        return page
    }

    public func setTagTracked(_ pageId: String, _ tracked: Bool) {
        run {
            _ = try graph.setTagTracked(pageId: pageId, tracked: tracked, meta: meta(tracked ? "track tag" : "untrack tag"))
            applyChanges()
            if !tracked, listScreen?.taskScope == .tag(pageId) {
                selectPage(pageId)
            }
        }
    }

    public func setDefaultTag(_ pageId: String) {
        run {
            _ = try graph.setDefaultTag(pageId: pageId, meta: meta("set default tag"))
            applyChanges()
        }
    }

    public var actionTaskId: String? {
        if let row = focusedTaskRow { return row.id }
        guard selectedBlockIds.count == 1, let id = selectedBlockIds.first,
              rows.first(where: { $0.id == id })?.display.taskState != nil else { return nil }
        return id
    }

    public func beginAddingTag() {
        isAddingTag = true
    }

    public func cancelAddingTag() {
        isAddingTag = false
    }

    public func tagSuggestions(_ query: String) -> [FfiTagSuggestion] {
        (try? graph.tagSuggestions(query: query, limit: 6)) ?? []
    }

    public func addTag(named name: String) {
        run {
            let id = try graph.trackTagNamed(name: name, meta: meta("add tag"))
            isAddingTag = false
            applyChanges()
            showTasks(.tag(id))
        }
    }

    public func openTagPicker(for blockId: String? = nil) {
        guard let blockId = blockId ?? actionTaskId else { return }
        if focusedBlockId == blockId {
            flushDraft()
        }
        run {
            tagPickerTags = try graph.taskTags(blockId: blockId)
            tagPickerBlockId = tagPickerTags == nil ? nil : blockId
        }
    }

    public func closeTagPicker() {
        tagPickerBlockId = nil
        tagPickerTags = nil
    }

    public func toggleTaskTag(_ blockId: String, _ tagId: String) {
        guard let current = tagPickerTags, tagPickerBlockId == blockId else { return }
        switch TagPickerMark(tagId, in: current) {
        case .inherited:
            return
        case .own:
            editTask(blockId) { graph, version in
                try graph.removeTaskTag(blockId: blockId, baseVersion: version, tagId: tagId, meta: self.meta("remove task tag"))
            }
        case .fallback, .none:
            editTask(blockId) { graph, version in
                try graph.addTaskTag(blockId: blockId, baseVersion: version, tagId: tagId, meta: self.meta("add task tag"))
            }
        }
        if tagPickerBlockId == blockId {
            tagPickerTags = (try? graph.taskTags(blockId: blockId)) ?? nil
        }
    }

    public func openStatusMenu(_ request: StatusMenuRequest) {
        statusMenu = request
    }

    public func closeStatusMenu() {
        statusMenu = nil
    }

    public func pickStatus(_ state: FfiTaskState?) {
        guard let request = statusMenu else { return }
        statusMenu = nil
        setTaskState(request.blockId, state)
    }

    public func setTaskState(_ blockId: String, _ state: FfiTaskState?) {
        editTask(blockId) { graph, version in
            try graph.setTaskState(blockId: blockId, baseVersion: version, state: state, meta: self.meta("set task state"))
        }
    }

    private func editTask(_ blockId: String, _ write: (PithGraph, Int64) throws -> FfiEditOutcome) {
        if focusedBlockId == blockId {
            flushDraft()
        }
        run {
            guard let version = try graph.blockRow(blockId: blockId)?.version else { return }
            _ = try write(graph, version)
            if focusedBlockId == blockId {
                refreshFocused(caretFromEnd: 0)
            } else {
                applyChanges()
            }
        }
    }

    public func toggleListedTaskDone(_ item: FfiTaskItem) {
        run {
            _ = try graph.toggleTaskDone(blockId: item.row.id, baseVersion: item.row.version, meta: meta("toggle task"))
            applyChanges()
        }
    }

    public func cycleListedTask(_ item: FfiTaskItem) {
        run {
            _ = try graph.cycleTask(blockId: item.row.id, baseVersion: item.row.version, meta: meta("cycle task"))
            applyChanges()
        }
    }

    private var visiblePageIds: Set<String> {
        var ids = Set(rows.map(\.pageId))
        if let selectedPageId {
            ids.insert(selectedPageId)
        }
        ids.formUnion(journalSections.compactMap(\.pageId))
        return ids
    }

    private func reloadPageLists() throws {
        update(\.library, to: PageLibrary(try graph.listPages()))
        try reloadJournals()
        refreshPageSummaries()
    }

    private func reloadJournals() throws {
        update(\.journals, to: try graph.journalsBefore(date: todayTitle, limit: UInt32(journalStreamDays + 1)))
    }

    private func refreshLibrary(_ changed: [String]) throws {
        guard changed.count <= Self.libraryPatchLimit else {
            update(\.library, to: PageLibrary(try graph.listPages()))
            return
        }
        var upserts: [FfiPage] = []
        var removals: [String] = []
        for id in changed {
            if let page = try graph.getPage(id: id) {
                upserts.append(page)
            } else {
                removals.append(id)
            }
        }
        var next = library
        next.apply(upserts: upserts, removals: removals)
        update(\.library, to: next)
    }

    @discardableResult
    private func resolvePendingJournal() throws -> Bool {
        guard selectedPageId == nil, let pending = pendingJournalTitle,
              let journal = try graph.journalPage(date: pending) else { return false }
        selectedPageId = journal.id
        pendingJournalTitle = nil
        return true
    }

    private func forgetDeletedPages(_ changed: [String]) {
        let gone = Set(changed.filter { library[$0] == nil })
        guard !gone.isEmpty else { return }
        let points = { (target: NavTarget) -> Bool in
            if case let .page(id, _) = target { return gone.contains(id) }
            return false
        }
        backStack.removeAll(where: points)
        forwardStack.removeAll(where: points)
        syncHistoryFlags()
    }

    private func leaveDeletedViewIfNeeded() throws -> Bool {
        guard listScreen == nil, let id = selectedPageId, library[id] == nil else {
            return false
        }
        clearSelection()
        endEditing()
        if isJournalStream && zoomedBlockId == nil {
            selectedPageId = nil
            pendingJournalTitle = todayTitle
            try loadVisible()
            return true
        }
        if let previous = backStack.popLast() {
            syncHistoryFlags()
            navigate(to: previous)
        } else {
            isRestoringHistory = true
            openTodayJournal()
            isRestoringHistory = false
        }
        return true
    }

    private func loadVisible() throws {
        if isJournalStream && zoomedBlockId == nil {
            try loadJournalStream()
            return
        }
        update(\.journalSections, to: [])
        update(\.hasOlderJournals, to: false)
        guard let pageId = selectedPageId else {
            update(\.rows, to: [])
            update(\.totalVisible, to: 0)
            document.close()
            endEditing()
            return
        }
        if let zoomed = zoomedBlockId, try graph.blockRow(blockId: zoomed) == nil {
            zoomedBlockId = nil
        }
        if isDocumentPage {
            let doc: FfiDocumentView
            if let current = document.view, current.page.id == pageId {
                doc = current
                document.refresh(pageId: pageId)
            } else {
                doc = try document.open(pageId: pageId)
            }
            update(\.rows, to: [])
            update(\.totalVisible, to: UInt64(doc.paragraphs.count))
            update(\.breadcrumb, to: [])
            return
        }
        document.close()
        let window: FfiPageWindow
        let limit = max(pageWindowLimit, UInt64(rows.count))
        if let zoomed = zoomedBlockId {
            window = try graph.readBlockWindow(blockId: zoomed, offset: 0, limit: limit)
            update(\.breadcrumb, to: try graph.blockBreadcrumb(blockId: zoomed))
        } else {
            window = try graph.readPageWindow(pageId: pageId, offset: windowOffset, limit: limit)
            update(\.breadcrumb, to: [])
        }
        update(\.rows, to: window.rows)
        update(\.totalVisible, to: window.totalVisible)
    }

    private func patchRows(_ ids: [String]) throws {
        var next = rows
        let fresh = try graph.blockRows(blockIds: ids, rootBlockId: zoomedBlockId)
        for row in fresh {
            if let index = next.firstIndex(where: { $0.id == row.id }) {
                next[index] = row
            }
        }
        update(\.rows, to: next)
    }

    private func refreshPageExtras(unlinked: Bool) throws {
        guard listScreen == nil, !isJournalStream || zoomedBlockId != nil, let pageId = selectedPageId else {
            update(\.linkedReferences, to: [])
            return
        }
        let targetId = zoomedBlockId ?? pageId
        update(\.linkedReferences, to: try graph.linkedReferences(targetId: targetId))
        guard zoomedBlockId == nil, currentPage?.journalDay == nil else { return }
        if unlinked || !self.unlinked.isLoaded(for: pageId) {
            refreshUnlinkedReferences()
        }
    }

    private func update<Value: Equatable>(_ keyPath: ReferenceWritableKeyPath<OutlinerController, Value>, to value: Value) {
        if self[keyPath: keyPath] != value {
            self[keyPath: keyPath] = value
        }
    }

    public func autoLoad(_ kind: AutoLoad) {
        let view = AutoLoadView(pageId: selectedPageId, zoomedBlockId: zoomedBlockId, isJournalStream: isJournalStream)
        if view != autoLoadView {
            autoLoadView = view
            resetAutoLoadAllowance()
        }
        guard autoLoadsSinceScroll < Self.unscrolledAutoLoadLimit else {
            starvedAutoLoad = kind
            return
        }
        autoLoadsSinceScroll += 1
        switch kind {
        case .earlierRows: loadEarlierRows()
        case .moreRows: loadMoreRows()
        case .olderJournals: loadOlderJournals()
        }
    }

    private func record(_ kind: String, _ detail: String = "") {
        let pane = String(UInt(bitPattern: ObjectIdentifier(self).hashValue) % 0xFFFF, radix: 16)
        FlightRecorder.shared.note(kind, detail.isEmpty ? "pane=\(pane)" : "pane=\(pane) \(detail)")
    }

    public func noteScrolled() {
        autoLoadsSinceScroll = 0
        if let starved = starvedAutoLoad {
            starvedAutoLoad = nil
            autoLoad(starved)
        }
    }

    public func loadOlderJournals() {
        record("load older journals", "days=\(journalSections.count) rows=\(rows.count)")
        guard isJournalStream, hasOlderJournals else { return }
        journalStreamDays += Self.journalStreamStep
        do {
            try reloadJournals()
        } catch {
            report(error)
        }
        loadView()
    }

    private func loadJournalStream() throws {
        let interval = signposter.beginInterval("journalStream")
        defer { signposter.endInterval("journalStream", interval) }
        var all: [FfiFlatBlockRow] = []
        if let todayId = selectedPageId {
            all = try graph.readPageWindow(pageId: todayId, offset: 0, limit: pageWindowLimit).rows
        }
        var sections = [JournalSection(pageId: selectedPageId, title: pageTitle ?? todayTitle, rowRange: 0..<all.count)]
        for journal in journals.prefix(journalStreamDays) {
            let window = try graph.readPageWindow(pageId: journal.id, offset: 0, limit: pageWindowLimit)
            let start = all.count
            all.append(contentsOf: window.rows)
            sections.append(JournalSection(pageId: journal.id, title: journal.title, rowRange: start..<all.count))
        }
        update(\.rows, to: all)
        update(\.totalVisible, to: UInt64(all.count))
        update(\.journalSections, to: sections)
        update(\.hasOlderJournals, to: journals.count > journalStreamDays)
        update(\.breadcrumb, to: [])
    }

    private func reconcileFocusAndSelection() {
        if let focused = focusedBlockId, !rows.contains(where: { $0.id == focused }) {
            endEditing()
        }
        if !selectedBlockIds.isEmpty {
            let live = Set(rows.map(\.id))
            selectedBlockIds.formIntersection(live)
            if selectedBlockIds.isEmpty {
                selectionAnchorId = nil
                selectionFocusId = nil
            }
        }
    }

    public func loadMoreRows() {
        record("load more rows", "rows=\(rows.count)")
        guard hasMoreRows, let pageId = selectedPageId else { return }
        let interval = signposter.beginInterval("loadMore")
        defer { signposter.endInterval("loadMore", interval) }
        run {
            let nextOffset = windowOffset + UInt64(rows.count)
            let window = if let zoomed = zoomedBlockId {
                try graph.readBlockWindow(blockId: zoomed, offset: nextOffset, limit: pageWindowLimit)
            } else {
                try graph.readPageWindow(pageId: pageId, offset: nextOffset, limit: pageWindowLimit)
            }
            let existing = Set(rows.map(\.id))
            rows.append(contentsOf: window.rows.filter { !existing.contains($0.id) })
            totalVisible = window.totalVisible
        }
    }

    public func loadEarlierRows() {
        record("load earlier rows", "rows=\(rows.count)")
        guard hasEarlierRows, let pageId = selectedPageId else { return }
        let interval = signposter.beginInterval("loadEarlier")
        defer { signposter.endInterval("loadEarlier", interval) }
        run {
            let start = windowOffset > pageWindowLimit ? windowOffset - pageWindowLimit : 0
            let window = try graph.readPageWindow(pageId: pageId, offset: start, limit: windowOffset - start)
            let existing = Set(rows.map(\.id))
            let anchor = rows.first?.id
            windowOffset = start
            update(\.rows, to: window.rows.filter { !existing.contains($0.id) } + rows)
            update(\.totalVisible, to: window.totalVisible)
            if let anchor {
                earlierRowsAnchor = EarlierRowsAnchor(blockId: anchor, seq: (earlierRowsAnchor?.seq ?? 0) &+ 1)
            }
        }
    }

    public func selectPage(_ pageId: String) {
        record("open page", pageId)
        if openInterceptor?(.page(pageId)) == true { return }
        pushHistoryIfNeeded(for: .page(id: pageId, zoomedBlockId: nil))
        clearSelection()
        leaveBlock()
        isJournalStream = false
        listScreen = nil
        zoomedBlockId = nil
        windowOffset = 0
        pendingJournalTitle = nil
        selectedPageId = pageId
        closeFind()
        rows = []
        loadView()
    }

    public func openTodayJournal() {
        record("open journals")
        if openInterceptor?(.journals) == true { return }
        openJournal(date: todayTitle, asStream: true)
    }

    public func openJournal(date: String) {
        if openInterceptor?(.journal(date)) == true { return }
        openJournal(date: date, asStream: false)
    }

    public func journalHistory() -> JournalHistory {
        do {
            return JournalHistory(try graph.journalActivity())
        } catch {
            report(error)
            return .empty
        }
    }

    public func journalPreview(pageId: String) async -> FfiLinkPreview? {
        do {
            return try await worker.run { try $0.previewPage(pageId: pageId, maxLines: 14) }
        } catch {
            report(error)
            return nil
        }
    }

    private func openJournal(date: String, asStream: Bool) {
        record("open journal", "\(date) stream=\(asStream)")
        let target: NavTarget = if asStream {
            .journals
        } else if let existing = try? graph.journalPage(date: date) {
            .page(id: existing.id, zoomedBlockId: nil)
        } else {
            .pendingJournal(title: date)
        }
        pushHistoryIfNeeded(for: target)
        clearSelection()
        leaveBlock()
        isJournalStream = asStream
        if asStream {
            journalStreamDays = Self.journalStreamStep
        }
        listScreen = nil
        zoomedBlockId = nil
        windowOffset = 0
        rows = []
        do {
            if let journal = try graph.journalPage(date: date) {
                pendingJournalTitle = nil
                selectedPageId = journal.id
            } else {
                selectedPageId = nil
                pendingJournalTitle = try journalTitle(date: date)
            }
            loadView()
        } catch {
            report(error)
        }
    }

    public func stepJournalDay(_ delta: Int) {
        let base = currentJournalDate ?? todayTitle
        run {
            let target = try shiftJournalDay(date: base, deltaDays: Int32(delta))
            openJournal(date: target)
        }
    }

    public func showAllPages() {
        record("show all pages")
        if openInterceptor?(.screen(.allPages)) == true { return }
        if listScreen != .allPages {
            directory.selectedTab = .journals
            directory.journalCalendar = nil
        }
        pushHistoryIfNeeded(for: .allPages)
        clearSelection()
        leaveBlock()
        closeFind()
        isJournalStream = false
        listScreen = .allPages
        refreshPageSummaries()
    }

    @discardableResult
    public func refreshPageSummaries() -> Task<Void, Never> {
        summariesFlight.submit(())
    }

    public func showPicker() {
        clearSelection()
        leaveBlock()
        closeFind()
        isJournalStream = false
        search.input = ""
        listScreen = .picker
    }

    public func pick(_ row: PaletteRow) {
        if case let .tab(tab) = row.kind {
            pickTab?(tab.index)
            return
        }
        open(row)
        forgetHistory()
    }

    public func openFile(path: String, anchor: String? = nil) {
        let standardized = (path as NSString).standardizingPath
        record("open file")
        if listScreen != .file(standardized), openInterceptor?(.file(path: standardized, anchor: anchor)) == true { return }
        pushHistoryIfNeeded(for: .file(standardized))
        clearSelection()
        leaveBlock()
        closeFind()
        isJournalStream = false
        listScreen = .file(standardized)
        file.open(path: standardized, anchor: anchor)
        onFileOpened?(standardized)
    }

    public func followFileLink(_ raw: String) -> URL? {
        guard let path = listScreen?.filePath, let target = MarkdownLink.resolve(raw, from: path) else { return nil }
        switch target {
        case let .anchor(anchor):
            file.scroll(toAnchor: anchor)
            return nil
        case let .markdown(path, anchor):
            openFile(path: path, anchor: anchor)
            return nil
        case let .external(url):
            return url
        }
    }

    public func showShortcuts() {
        if openInterceptor?(.screen(.shortcuts)) == true { return }
        pushHistoryIfNeeded(for: .shortcuts)
        clearSelection()
        leaveBlock()
        closeFind()
        isJournalStream = false
        listScreen = .shortcuts
    }

    public func showSettings() {
        if openInterceptor?(.screen(.settings)) == true { return }
        pushHistoryIfNeeded(for: .settings)
        clearSelection()
        leaveBlock()
        closeFind()
        isJournalStream = false
        listScreen = .settings
    }

    public func renameCurrentPage(to newTitle: String) {
        if isNewUnsavedPage {
            let trimmed = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            openPageByTitle(trimmed)
            return
        }
        guard let page = currentPage else { return }
        renamePage(page.id, to: newTitle)
    }

    public func renamePage(_ pageId: String, to newTitle: String) {
        let trimmed = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let page = library[pageId],
              page.journalDay == nil,
              trimmed != page.title else { return }
        if selectedPageId == pageId {
            flushDraft()
        }
        run {
            _ = try graph.applyOps(
                ops: [.renamePage(id: page.id, title: trimmed, expectedVersion: page.version)],
                meta: meta("rename page")
            )
            applyChanges()
        }
    }

    public func deletePage(_ pageId: String) {
        guard let page = library[pageId] else { return }
        if selectedPageId == page.id {
            clearSelection()
            leaveBlock()
        }
        run {
            _ = try graph.applyOps(
                ops: [.deletePage(id: page.id, expectedVersion: page.version)],
                meta: meta("delete page")
            )
            applyChanges()
        }
    }

    public var paletteItems: [PaletteItem] {
        AppAction.allCases.compactMap { action in
            guard action.inPalette, isAvailable(action) else { return nil }
            return PaletteItem(action: action, title: title(for: action), shortcut: shortcuts.displayString(for: action))
        }
    }

    public func paletteItems(matching query: String) -> [PaletteItem] {
        paletteCommands(matching: query).map(\.item)
    }

    public func paletteCommands(matching query: String) -> [ScoredCommand] {
        let wanted = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let items = paletteItems
        guard !wanted.isEmpty else { return items.map { ScoredCommand(item: $0, score: 0) } }
        return items.enumerated()
            .compactMap { index, item in
                commandScore(title: item.title, keywords: item.action.keywords, query: wanted).map { (index, ScoredCommand(item: item, score: $0)) }
            }
            .sorted { $0.1.score != $1.1.score ? $0.1.score > $1.1.score : $0.0 < $1.0 }
            .map(\.1)
    }

    public var hasPageActions: Bool {
        (listScreen == nil && !isJournalStream && (currentPage != nil || isNewUnsavedPage))
            || listScreen?.filePath != nil
    }

    public func isAvailable(_ action: AppAction) -> Bool {
        let onPage = listScreen == nil && zoomedBlockId == nil
        let editablePage = onPage && !isJournalStream && (currentPage.map { $0.journalDay == nil } ?? false)
        let inOutliner = listScreen == nil && (!rows.isEmpty || selectedPageId != nil)
        switch action {
        case .findInPage: return inOutliner || listScreen?.filePath != nil
        case .revealFileInFinder, .copyFilePath: return listScreen?.filePath != nil
        case .toggleFileOutline: return listScreen?.filePath != nil && !(file.file?.headings.isEmpty ?? true)
        case .openMarkdownFile, .makeDefaultMarkdownViewer: return true
        case .expandAll, .collapseAll: return inOutliner && selectedPageId != nil && !isDocumentPage
        case .convertToDocument: return editablePage && currentPage?.documentMode == false
        case .insertTable: return isDocumentPage
        case .convertToOutline: return editablePage && currentPage?.documentMode == true
        case .toggleFavorite: return onPage && currentPage != nil
        case .renamePage: return editablePage || isNewUnsavedPage
        case .deletePage: return editablePage
        case .toggleLinkedReferences: return listScreen == nil && !isJournalStream && currentPage != nil
        case .toggleUnlinkedReferences: return editablePage
        case .toggleTableOfContents: return listScreen == nil && !isJournalStream && currentPage != nil
        case .copyPageLink: return onPage && !isJournalStream && currentPage != nil
        case .previousDay, .nextDay: return isShowingJournal
        case .goBack: return canGoBack || zoomedBlockId != nil
        case .goForward: return canGoForward
        case .openPalette, .goToToday, .openJournals, .openAllPages, .openTasks, .searchShortcuts, .openShortcuts,
             .openSettings, .toggleSidebar, .toggleTheme, .newTree, .openTree, .newWindow:
            return true
        case .toggleTrackedTag: return tagActionPage != nil
        case .setDefaultTag: return tagActionPage.map { !$0.defaultTag } ?? false
        case .addTagToSidebar: return true
        case .editTaskTags: return !tags.tags.isEmpty && actionTaskId != nil
        case .markTaskWaiting, .cancelTask: return actionTaskId != nil
        case .importLogseqGraph, .importMarkdown, .exportMarkdown:
            return !transfer.isRunning
        case .focusEditor: return listScreen == nil
        case .zoomIn: return listScreen == nil && !isDocumentPage && (focusedBlockId != nil || hasBlockSelection)
        case .zoomOut: return listScreen == nil && zoomedBlockId != nil
        case .newPage: return true
        case .bold, .italic, .strikethrough, .highlight:
            return focusedBlockId != nil || isDocumentPage
        case .cycleTask, .moveBlockUp, .moveBlockDown, .toggleBlockCollapse, .copyBlockMarkdown:
            return focusedBlockId != nil
        case .moveSelectionUp, .moveSelectionDown, .cycleSelectedTasks, .expandSelection:
            return hasBlockSelection
        case .newTab, .previousTab, .nextTab, .splitRight, .splitDown, .closePane, .maximizePane,
             .movePaneToTab, .unsplitTab,
             .focusPaneLeft, .focusPaneRight, .focusPaneUp, .focusPaneDown:
            return paneActionAvailable?(action) ?? false
        }
    }

    public func perform(_ action: AppAction) {
        guard isAvailable(action) else { return }
        switch action {
        case .findInPage: openFind()
        case .expandAll: setAllCollapsed(false)
        case .collapseAll: setAllCollapsed(true)
        case .convertToDocument: convertCurrentPage(toDocument: true)
        case .insertTable: document.requestInsertTable()
        case .convertToOutline: convertCurrentPage(toDocument: false)
        case .toggleFavorite:
            if let page = currentPage { toggleFavorite(page.id) }
        case .toggleLinkedReferences:
            if let page = currentPage { toggleShowLinkedRefs(page.id) }
        case .toggleUnlinkedReferences:
            if let page = currentPage { toggleShowUnlinkedRefs(page.id) }
        case .toggleFileOutline:
            file.isOutlineOpen.toggle()
            objectWillChange.send()
        case .renamePage:
            beginTitleEdit()
        case .deletePage:
            pendingPageDelete = currentPage
        case .goToToday: goToToday()
        case .focusEditor: focusEditor()
        case .newPage: createNewBlankPage()
        case .openJournals: openTodayJournal()
        case .previousDay: stepJournalDay(-1)
        case .nextDay: stepJournalDay(1)
        case .openAllPages: showAllPages()
        case .openTasks: showTasks(.open)
        case .toggleTrackedTag:
            if let page = tagActionPage { setTagTracked(page.id, !page.tracked) }
        case .setDefaultTag:
            if let page = tagActionPage { setDefaultTag(page.id) }
        case .addTagToSidebar: beginAddingTag()
        case .editTaskTags: openTagPicker()
        case .markTaskWaiting: if let id = actionTaskId { setTaskState(id, .waiting) }
        case .cancelTask: if let id = actionTaskId { setTaskState(id, .canceled) }
        case .openShortcuts: showShortcuts()
        case .openSettings: showSettings()
        case .goBack: goBack()
        case .goForward: goForward()
        case .zoomIn: zoomIntoCurrentBlock()
        case .zoomOut: zoomOutOneLevel()
        case .moveSelectionUp: moveSelectedBlocks(up: true)
        case .moveSelectionDown: moveSelectedBlocks(up: false)
        case .cycleSelectedTasks: cycleSelectedTasks()
        case .expandSelection: expandSelection()
        case .openPalette, .searchShortcuts, .toggleSidebar, .toggleTheme, .cycleTask, .bold, .italic, .strikethrough,
             .highlight, .moveBlockUp, .moveBlockDown, .toggleBlockCollapse, .copyBlockMarkdown, .copyPageLink,
             .toggleTableOfContents,
             .importLogseqGraph, .importMarkdown, .exportMarkdown, .newTree, .openTree, .newWindow,
             .openMarkdownFile, .makeDefaultMarkdownViewer, .revealFileInFinder, .copyFilePath,
             .newTab, .previousTab, .nextTab, .splitRight, .splitDown, .closePane, .maximizePane,
             .movePaneToTab, .unsplitTab,
             .focusPaneLeft, .focusPaneRight, .focusPaneUp, .focusPaneDown:
            break
        }
    }

    public func makeSibling() throws -> OutlinerController {
        try OutlinerController(
            graph: graph,
            actor: actor,
            shortcuts: shortcuts,
            worker: worker,
            background: background,
            today: today,
            adopting: self
        )
    }

    public func startLogseqImport(sourcePath: String) {
        guard !transfer.isRunning else { return }
        let cancelFlag = transfer.begin(.importLogseq)
        let actor = self.actor
        let bridge = ProgressBridge(cancelFlag: cancelFlag) { [weak self] done, total in
            Task { @MainActor [weak self] in
                self?.transfer.updateProgress(kind: .importLogseq, done: done, total: total)
            }
        }
        Task { [weak self] in
            guard let self else { return }
            do {
                let report = try await self.background.run { graph in
                    try graph.importLogseqDb(
                        sourcePath: sourcePath,
                        dryRun: false,
                        actor: actor,
                        progress: bridge
                    )
                }
                self.applyChanges()
                self.transfer.finish(TransferState.summarizeImport(report))
            } catch let error as FfiError {
                self.applyChanges()
                if case let .Core(code, _) = error, code == "cancelled" {
                    self.transfer.markCancelled(.importLogseq)
                } else {
                    self.transfer.fail(.importLogseq, message: error.localizedDescription)
                }
            } catch {
                self.applyChanges()
                self.transfer.fail(.importLogseq, message: error.localizedDescription)
            }
        }
    }

    public func startMarkdownImport(sourcePath: String) {
        guard !transfer.isRunning else { return }
        let cancelFlag = transfer.begin(.importMarkdown)
        let actor = self.actor
        let bridge = ProgressBridge(cancelFlag: cancelFlag) { [weak self] done, total in
            Task { @MainActor [weak self] in
                self?.transfer.updateProgress(kind: .importMarkdown, done: done, total: total)
            }
        }
        Task { [weak self] in
            guard let self else { return }
            do {
                let report = try await self.background.run { graph in
                    try graph.importMarkdown(
                        sourcePath: sourcePath,
                        dryRun: false,
                        actor: actor,
                        progress: bridge
                    )
                }
                self.applyChanges()
                self.transfer.finish(TransferState.summarizeMarkdownImport(report))
            } catch let error as FfiError {
                self.applyChanges()
                if case let .Core(code, _) = error, code == "cancelled" {
                    self.transfer.markCancelled(.importMarkdown)
                } else {
                    self.transfer.fail(.importMarkdown, message: error.localizedDescription)
                }
            } catch {
                self.applyChanges()
                self.transfer.fail(.importMarkdown, message: error.localizedDescription)
            }
        }
    }

    public func convertCurrentPage(toDocument: Bool) {
        flushDraft()
        guard let page = currentPage, page.journalDay == nil, page.documentMode != toDocument else { return }
        run {
            _ = try graph.setPageDocumentMode(
                pageId: page.id,
                documentMode: toDocument,
                meta: meta(toDocument ? "convert to document" : "convert to outline")
            )
            applyChanges()
        }
    }

    private var loadedRowIds: Set<String> {
        Set(rows.map(\.id)).union(document.blockIds)
    }

    public func startMarkdownExport(outDir: String) {
        guard !transfer.isRunning else { return }
        let cancelFlag = transfer.begin(.exportMarkdown)
        let bridge = ProgressBridge(cancelFlag: cancelFlag) { [weak self] done, total in
            Task { @MainActor [weak self] in
                self?.transfer.updateProgress(kind: .exportMarkdown, done: done, total: total)
            }
        }
        Task { [weak self] in
            guard let self else { return }
            do {
                let report = try await self.background.run { graph in
                    try graph.exportMarkdown(outDir: outDir, progress: bridge)
                }
                self.transfer.finish(TransferState.summarizeExport(report, outDir: outDir))
            } catch let error as FfiError {
                if case let .Core(code, _) = error, code == "cancelled" {
                    self.transfer.markCancelled(.exportMarkdown)
                } else {
                    self.transfer.fail(.exportMarkdown, message: error.localizedDescription)
                }
            } catch {
                self.transfer.fail(.exportMarkdown, message: error.localizedDescription)
            }
        }
    }

    public func cancelTransfer() {
        transfer.requestCancel()
    }

    public func requestDelete(_ pageId: String) {
        pendingPageDelete = library[pageId].flatMap { $0.journalDay == nil ? $0 : nil }
    }

    public func confirmPendingDelete() {
        guard let page = pendingPageDelete else { return }
        pendingPageDelete = nil
        deletePage(page.id)
    }

    public func requestRestorePage(id: String, title: String) {
        pendingPageRestore = (id: id, title: title)
    }

    public func confirmPendingRestore() {
        guard let pending = pendingPageRestore else { return }
        pendingPageRestore = nil
        run {
            _ = try graph.applyOps(ops: [.restorePage(id: pending.id)], meta: meta("restore page"))
            selectPage(pending.id)
        }
    }

    public func openBlock(id blockId: String) {
        if openInterceptor?(.block(blockId)) == true { return }
        run {
            let loc = try graph.revealBlockLocation(blockId: blockId, meta: meta("reveal block"))
            if selectedPageId != loc.pageId || zoomedBlockId != nil || listScreen != nil || isJournalStream {
                selectPage(loc.pageId)
            }
            if loc.visibleIndex >= windowOffset + pageWindowLimit {
                windowOffset = loc.visibleIndex - pageWindowLimit / 2
            }
            loadView()
            focusBlock(blockId)
        }
    }

    public func setAllCollapsed(_ collapsed: Bool) {
        flushDraft()
        run {
            if isJournalStream && zoomedBlockId == nil {
                for section in journalSections {
                    if let pid = section.pageId {
                        _ = try graph.setAllCollapsed(
                            pageId: pid,
                            rootBlockId: nil,
                            collapsed: collapsed,
                            meta: meta(collapsed ? "collapse all" : "expand all")
                        )
                    }
                }
            } else if let pageId = selectedPageId {
                _ = try graph.setAllCollapsed(
                    pageId: pageId,
                    rootBlockId: zoomedBlockId,
                    collapsed: collapsed,
                    meta: meta(collapsed ? "collapse all" : "expand all")
                )
            }
            applyChanges()
        }
    }

    public func openFind() {
        guard listScreen == nil || listScreen?.filePath != nil else { return }
        find.isOpen = true
        refreshFindMatches(jumpToActive: false)
    }

    public func closeFind() {
        guard find.isOpen || !find.query.isEmpty || !find.matches.isEmpty || find.activeIndex != 0 else { return }
        find.isOpen = false
        find.query = ""
        find.matches = []
        find.activeIndex = 0
    }

    public func updateFindQuery(_ query: String) {
        find.query = query
        find.activeIndex = 0
        refreshFindMatches(jumpToActive: true)
    }

    public func nextFindMatch() {
        guard !find.matches.isEmpty else { return }
        find.activeIndex = (find.activeIndex + 1) % find.matches.count
        scrollToActiveFindMatch()
    }

    public func previousFindMatch() {
        guard !find.matches.isEmpty else { return }
        find.activeIndex = (find.activeIndex - 1 + find.matches.count) % find.matches.count
        scrollToActiveFindMatch()
    }

    private func refreshFindMatches(jumpToActive: Bool) {
        let trimmed = find.query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            find.matches = []
            find.activeIndex = 0
            return
        }
        if listScreen?.filePath != nil {
            fileFindFlight.submit(FileFindJob(query: trimmed, jumpToActive: jumpToActive))
            return
        }
        run {
            var found: [FfiPageMatch] = []
            if isJournalStream && zoomedBlockId == nil {
                for section in journalSections {
                    if let pid = section.pageId {
                        found.append(contentsOf: try graph.findInPage(pageId: pid, rootBlockId: nil, query: trimmed))
                    }
                }
            } else if isDocumentPage, let pageId = selectedPageId {
                document.flush()
                found = try graph.findInDocument(pageId: pageId, query: trimmed)
            } else if let pageId = selectedPageId {
                found = try graph.findInPage(pageId: pageId, rootBlockId: zoomedBlockId, query: trimmed)
            }
            showFindMatches(found, jumpToActive: jumpToActive)
        }
    }

    private func showFindMatches(_ found: [FfiPageMatch], jumpToActive: Bool) {
        if find.matches != found {
            find.matches = found
        }
        if find.activeIndex >= found.count {
            find.activeIndex = 0
        }
        if jumpToActive {
            scrollToActiveFindMatch()
        }
    }

    public func findSettled() async {
        await fileFindFlight.settled()
    }

    private func scrollToActiveFindMatch() {
        guard let match = find.activeMatch, listScreen?.filePath == nil else { return }
        if isDocumentPage {
            find.reveal(match.blockId)
            return
        }
        if !rows.contains(where: { $0.id == match.blockId }) {
            run {
                let index = try graph.revealBlock(blockId: match.blockId, meta: meta("reveal match"))
                if !isJournalStream, index >= windowOffset + pageWindowLimit {
                    windowOffset = index - pageWindowLimit / 2
                }
                loadView()
            }
        }
        find.reveal(match.blockId)
    }

    public func previewPage(id: String) -> FfiLinkPreview? {
        try? graph.previewPage(pageId: id, maxLines: 6)
    }

    public func previewBlock(id: String) -> FfiLinkPreview? {
        try? graph.previewBlock(blockId: id, maxLines: 5)
    }

    @discardableResult
    public func refreshUnlinkedReferences() -> Task<Void, Never> {
        guard let pageId = selectedPageId, !isJournalStream, zoomedBlockId == nil else {
            return Task {}
        }
        return unlinkedFlight.submit(pageId)
    }

    public func linkUnlinkedReference(blockId: String) {
        guard let pageId = selectedPageId else { return }
        run {
            _ = try graph.linkUnlinkedReference(
                blockId: blockId,
                targetPageId: pageId,
                meta: meta("link unlinked reference")
            )
            applyChanges()
        }
    }

    public func title(for action: AppAction) -> String {
        switch action {
        case .toggleFavorite:
            return currentPage?.favorite == true ? "Remove from Favorites" : "Add to Favorites"
        case .toggleTrackedTag:
            return tagActionPage?.tracked == true ? "Untrack Tag" : "Track as Tag"
        default:
            return action.title
        }
    }

    private var focusedTaskRow: FfiFlatBlockRow? {
        guard let id = focusedBlockId, let row = rows.first(where: { $0.id == id }), row.display.taskState != nil else {
            return nil
        }
        return row
    }

    public func toggleFavorite(_ pageId: String) {
        guard let page = library[pageId] else { return }
        run {
            _ = try graph.applyOps(
                ops: [.setPageFavorite(id: page.id, favorite: !page.favorite)],
                meta: meta(page.favorite ? "unfavorite page" : "favorite page")
            )
            applyChanges()
        }
    }

    public func toggleShowLinkedRefs(_ pageId: String) {
        guard let page = library[pageId] else { return }
        run {
            _ = try graph.applyOps(
                ops: [.setPageShowLinkedRefs(id: page.id, show: !page.showLinkedRefs)],
                meta: meta(page.showLinkedRefs ? "hide linked references" : "show linked references")
            )
            applyChanges()
        }
    }

    public func toggleShowUnlinkedRefs(_ pageId: String) {
        guard let page = library[pageId] else { return }
        run {
            _ = try graph.applyOps(
                ops: [.setPageShowUnlinkedRefs(id: page.id, show: !page.showUnlinkedRefs)],
                meta: meta(page.showUnlinkedRefs ? "hide unlinked references" : "show unlinked references")
            )
            applyChanges()
        }
    }

    public func goBack() {
        record("back")
        if let previous = backStack.popLast() {
            if let current = currentNavTarget() {
                forwardStack.append(current)
            }
            syncHistoryFlags()
            navigate(to: previous)
        } else if zoomedBlockId != nil {
            zoomOutOneLevel()
        }
    }

    public func goForward() {
        record("forward")
        guard let next = forwardStack.popLast() else { return }
        if let current = currentNavTarget() {
            backStack.append(current)
        }
        syncHistoryFlags()
        navigate(to: next)
    }

    private func currentNavTarget() -> NavTarget? {
        if let scope = listScreen?.taskScope { return .tasks(scope) }
        if listScreen == .allPages { return .allPages }
        if listScreen == .shortcuts { return .shortcuts }
        if listScreen == .settings { return .settings }
        if let path = listScreen?.filePath { return .file(path) }
        if isJournalStream && zoomedBlockId == nil { return .journals }
        if let id = selectedPageId { return .page(id: id, zoomedBlockId: zoomedBlockId) }
        if let title = pendingJournalTitle { return .pendingJournal(title: title) }
        return nil
    }

    private func pushHistoryIfNeeded(for next: NavTarget) {
        guard !isRestoringHistory, let current = currentNavTarget(), current != next else { return }
        resetAutoLoadAllowance()
        backStack.append(current)
        if backStack.count > 100 {
            backStack.removeFirst(backStack.count - 100)
        }
        forwardStack.removeAll()
        syncHistoryFlags()
    }

    public func forgetHistory() {
        backStack.removeAll()
        forwardStack.removeAll()
        syncHistoryFlags()
    }

    private func syncHistoryFlags() {
        canGoBack = !backStack.isEmpty
        canGoForward = !forwardStack.isEmpty
    }

    private func resetAutoLoadAllowance() {
        autoLoadsSinceScroll = 0
        starvedAutoLoad = nil
    }

    private func navigate(to target: NavTarget) {
        resetAutoLoadAllowance()
        isRestoringHistory = true
        defer { isRestoringHistory = false }
        clearSelection()
        leaveBlock()
        windowOffset = 0
        rows = []
        isJournalStream = false
        switch target {
        case .newPage:
            createNewBlankPage()
        case .journals:
            listScreen = nil
            zoomedBlockId = nil
            isJournalStream = true
            if let today = try? graph.journalPage(date: todayTitle) {
                selectedPageId = today.id
                pendingJournalTitle = nil
            } else {
                selectedPageId = nil
                pendingJournalTitle = todayTitle
            }
            loadView()
        case .allPages:
            listScreen = .allPages
            refreshPageSummaries()
        case .shortcuts:
            listScreen = .shortcuts
        case .settings:
            listScreen = .settings
        case let .file(path):
            listScreen = .file(path)
            file.open(path: path)
        case let .tasks(scope):
            tasks.close()
            tasks.open(scope)
            listScreen = .tasks(scope)
            refreshTasks()
        case let .pendingJournal(title):
            listScreen = nil
            zoomedBlockId = nil
            if let existing = try? graph.journalPage(date: title) {
                selectedPageId = existing.id
                pendingJournalTitle = nil
            } else {
                selectedPageId = nil
                pendingJournalTitle = title
            }
            loadView()
        case let .page(id, zoomed):
            listScreen = nil
            pendingJournalTitle = nil
            selectedPageId = id
            zoomedBlockId = zoomed
            loadView()
        }
    }

    public func openPage(id: String) {
        selectPage(id)
    }

    public func openPageByTitle(_ title: String) {
        if openInterceptor?(.pageTitled(title)) == true { return }
        leaveBlock()
        do {
            if let existing = try graph.getPageByTitle(title: title) {
                selectPage(existing.id)
                return
            }
            let id = newId()
            _ = try graph.applyOps(
                ops: [.createPage(id: id, title: title, journalDay: nil, documentMode: false)],
                meta: meta("create page \(title)")
            )
            selectPage(id)
        } catch {
            report(error)
        }
    }

    public func createNewBlankPage() {
        leaveBlock()
        if !isNewUnsavedPage {
            pushHistoryIfNeeded(for: .newPage)
            clearSelection()
            closeFind()
            listScreen = nil
            isJournalStream = false
            zoomedBlockId = nil
            windowOffset = 0
            selectedPageId = nil
            rows = []
            run { pendingPage = .untitled(title: try graph.nextUntitledTitle()) }
            loadView()
        }
        beginTitleEdit()
    }

    public var isEditingTitle: Bool {
        editingTitleOf == displayed
    }

    public func beginTitleEdit() {
        guard isAvailable(.renamePage) else { return }
        leaveBlock()
        editingTitleOf = displayed
    }

    public func endTitleEdit() {
        editingTitleOf = nil
    }

    public func focusBlock(_ blockId: String, cursorOffset: Int? = nil, preserveSelection: Bool = false) {
        record("focus block", "\(blockId) row=\(rows.firstIndex { $0.id == blockId } ?? -1) of \(rows.count)")
        let interval = signposter.beginInterval("focus")
        defer { signposter.endInterval("focus", interval) }
        verticalMoveColumn = nil
        lastPlacedVerticalColumn = nil
        clearSelection()
        if focusedBlockId != blockId {
            leaveBlock()
            guard let row = rows.first(where: { $0.id == blockId }) else { return }
            beginEditing(row)
        }
        if preserveSelection {
            requestedCursorOffset = nil
        } else {
            requestCursor(cursorOffset ?? TextOffsets.length(draftText))
        }
    }

    public func blurFocus() {
        record("blur")
        leaveBlock()
        document.requestBlur()
    }

    public func goToToday() {
        openTodayJournal()
        focusEndOfPage()
    }

    public func focusEditor() {
        if isDocumentPage {
            document.requestFocus()
            return
        }
        guard focusedBlockId == nil else { return }
        if let last = lastEditedBlockId, let row = rows.first(where: { $0.id == last }) {
            focusBlock(row.id, cursorOffset: TextOffsets.length(BlockPresentation.editable(row).text))
            return
        }
        focusEndOfPage()
    }

    private func focusEndOfPage() {
        let pageRows = isJournalStream ? Array(rows[journalSections.first?.rowRange ?? 0..<0]) : rows
        guard let last = pageRows.last else {
            ensureFirstBlockAndFocus()
            return
        }
        focusBlock(last.id, cursorOffset: TextOffsets.length(BlockPresentation.editable(last).text))
    }

    public var hasBlockSelection: Bool {
        !selectedBlockIds.isEmpty
    }

    public func selectBlock(_ blockId: String) {
        guard rows.contains(where: { $0.id == blockId }) else { return }
        leaveBlock()
        selectedBlockIds = [blockId]
        selectionAnchorId = blockId
        selectionFocusId = blockId
    }

    public func selectBlockFromFocus() {
        guard let blockId = focusedBlockId else { return }
        selectBlock(blockId)
    }

    public func clearSelection() {
        guard !selectedBlockIds.isEmpty || selectionAnchorId != nil || selectionFocusId != nil else { return }
        selectedBlockIds = []
        selectionAnchorId = nil
        selectionFocusId = nil
    }

    public func enterSelectedBlock() {
        let target = selectionFocusId ?? selectionAnchorId ?? orderedSelectedBlockIds().first
        guard let target else { return }
        focusBlock(target)
    }

    public func expandSelection() {
        if let focused = focusedBlockId {
            guard let pageId = rows.first(where: { $0.id == focused })?.pageId else { return }
            leaveBlock()
            selectSubtrees(of: [focused], on: pageId)
            return
        }
        let selected = orderedSelectedBlockIds()
        guard let first = selected.first,
              let pageId = rows.first(where: { $0.id == first })?.pageId else { return }
        let chosen = Set(selected)
        let tops = rows.filter { row in
            row.pageId == pageId && chosen.contains(row.id) && !(row.parentId.map(chosen.contains) ?? false)
        }.map(\.id)
        run {
            let next = try graph.expandBlockSelection(pageId: pageId, blockIds: tops)
            selectSubtrees(of: next, on: pageId)
        }
    }

    private func selectSubtrees(of tops: [String], on pageId: String) {
        var included = Set(tops)
        var ordered: [String] = []
        for row in rows where row.pageId == pageId {
            if included.contains(row.id) || row.parentId.map(included.contains) == true {
                included.insert(row.id)
                ordered.append(row.id)
            }
        }
        guard !ordered.isEmpty else { return }
        selectedBlockIds = Set(ordered)
        selectionAnchorId = ordered.first
        selectionFocusId = ordered.last
    }

    public func moveSelection(up: Bool) {
        guard !rows.isEmpty else { return }
        let current = selectionFocusId ?? selectionAnchorId ?? orderedSelectedBlockIds().first
        guard let current, let idx = rows.firstIndex(where: { $0.id == current }) else {
            selectBlock(rows[0].id)
            return
        }
        let nextIdx = max(0, min(rows.count - 1, idx + (up ? -1 : 1)))
        selectBlock(rows[nextIdx].id)
    }

    public func extendSelection(up: Bool) {
        guard !rows.isEmpty else { return }
        let delta = up ? -1 : 1
        if let focused = focusedBlockId, let idx = rows.firstIndex(where: { $0.id == focused }) {
            leaveBlock()
            let nextIdx = max(0, min(rows.count - 1, idx + delta))
            selectRange(fromIndex: idx, toIndex: nextIdx)
            return
        }
        guard let anchor = selectionAnchorId ?? orderedSelectedBlockIds().first,
              let anchorIdx = rows.firstIndex(where: { $0.id == anchor }) else { return }
        let focus = selectionFocusId ?? anchor
        let focusIdx = rows.firstIndex(where: { $0.id == focus }) ?? anchorIdx
        let nextIdx = max(0, min(rows.count - 1, focusIdx + delta))
        selectRange(fromIndex: anchorIdx, toIndex: nextIdx)
    }

    public func shiftClickBlock(_ blockId: String) {
        guard let targetIdx = rows.firstIndex(where: { $0.id == blockId }) else { return }
        let anchorId = selectionAnchorId ?? focusedBlockId ?? blockId
        let anchorIdx = rows.firstIndex(where: { $0.id == anchorId }) ?? targetIdx
        leaveBlock()
        selectRange(fromIndex: anchorIdx, toIndex: targetIdx)
    }

    public func selectBlockRange(from anchorId: String, to targetId: String) {
        guard let anchorIdx = rows.firstIndex(where: { $0.id == anchorId }),
              let targetIdx = rows.firstIndex(where: { $0.id == targetId }) else { return }
        leaveBlock()
        selectRange(fromIndex: anchorIdx, toIndex: targetIdx)
    }

    public func dragIds(startingAt blockId: String) -> [String] {
        if selectedBlockIds.contains(blockId) {
            return orderedSelectedBlockIds()
        }
        return [blockId]
    }

    public func dropBlocks(_ ids: [String], targetId: String, placement: FfiDropPlacement) {
        guard !ids.isEmpty else { return }
        flushDraft()
        let keepSelection = !selectedBlockIds.isEmpty && Set(ids).isSubset(of: selectedBlockIds)
        run {
            if try graph.moveBlocksToTarget(
                blockIds: ids,
                targetId: targetId,
                placement: placement,
                meta: meta("move blocks")
            ) != nil {
                applyChanges()
                if !keepSelection {
                    clearSelection()
                }
            }
        }
    }

    public func orderedSelectedBlockIds() -> [String] {
        rows.map(\.id).filter { selectedBlockIds.contains($0) }
    }

    public func selectedBlocksMarkdown() -> String? {
        let ids = orderedSelectedBlockIds()
        guard !ids.isEmpty else { return nil }
        var markdown: String?
        run { markdown = try graph.blocksMarkdown(blockIds: ids) }
        return markdown
    }

    public func deleteSelectedBlocks() {
        let ids = orderedSelectedBlockIds()
        guard !ids.isEmpty else { return }
        let firstIdx = rows.firstIndex(where: { selectedBlockIds.contains($0.id) })
        let fallbackId: String? = firstIdx.flatMap { idx in
            if idx > 0 { return rows[idx - 1].id }
            return rows.first(where: { !selectedBlockIds.contains($0.id) })?.id
        }
        run {
            _ = try graph.deleteBlocks(blockIds: ids, meta: meta("delete blocks"))
            clearSelection()
            applyChanges()
            if let fallbackId, rows.contains(where: { $0.id == fallbackId }) {
                selectBlock(fallbackId)
            }
        }
    }

    public func indentSelectedBlocks() {
        let ids = orderedSelectedBlockIds()
        guard !ids.isEmpty else { return }
        run {
            if try graph.indentBlocks(blockIds: ids, meta: meta("indent blocks")) != nil {
                applyChanges()
            }
        }
    }

    public func outdentSelectedBlocks() {
        let ids = orderedSelectedBlockIds()
        guard !ids.isEmpty else { return }
        run {
            if try graph.outdentBlocks(blockIds: ids, meta: meta("outdent blocks")) != nil {
                applyChanges()
            }
        }
    }

    public func moveSelectedBlocks(up: Bool) {
        let ids = orderedSelectedBlockIds()
        guard !ids.isEmpty else { return }
        run {
            let result = up
                ? try graph.moveBlocksUp(blockIds: ids, meta: meta("move blocks up"))
                : try graph.moveBlocksDown(blockIds: ids, meta: meta("move blocks down"))
            if result != nil {
                applyChanges()
            }
        }
    }

    public func cycleSelectedTasks() {
        let ids = orderedSelectedBlockIds()
        guard !ids.isEmpty else { return }
        run {
            if try graph.cycleTasks(blockIds: ids, meta: meta("cycle tasks")) != nil {
                applyChanges()
            }
        }
    }

    private func selectRange(fromIndex anchorIdx: Int, toIndex requestedFocusIdx: Int) {
        let page = rows[anchorIdx].pageId
        let pageStart = rows[..<anchorIdx].lastIndex(where: { $0.pageId != page }).map { $0 + 1 } ?? 0
        let pageEnd = rows[anchorIdx...].firstIndex(where: { $0.pageId != page }).map { $0 - 1 } ?? rows.count - 1
        let focusIdx = min(max(requestedFocusIdx, pageStart), pageEnd)
        let lower = min(anchorIdx, focusIdx)
        let upper = max(anchorIdx, focusIdx)
        selectedBlockIds = Set(rows[lower...upper].map(\.id))
        selectionAnchorId = rows[anchorIdx].id
        selectionFocusId = rows[focusIdx].id
    }

    public func ensureFirstBlockAndFocus() {
        if isDocumentPage {
            focusEditor()
            return
        }
        let pageRows = isJournalStream ? Array(rows[journalSections.first?.rowRange ?? 0..<0]) : rows
        if let first = pageRows.first {
            focusBlock(first.id, cursorOffset: TextOffsets.length(BlockPresentation.editable(first).text))
            return
        }
        run {
            let outcome: FfiEditOutcome
            if let pageId = selectedPageId {
                outcome = try graph.appendBlock(pageId: pageId, text: "", meta: meta("new block"))
            } else if case let .untitled(pending) = pendingPage {
                let title = try graph.getPageByTitle(title: pending) == nil ? pending : try graph.nextUntitledTitle()
                outcome = try graph.startPage(title: title, meta: meta("new page"))
                selectedPageId = try graph.getPageByTitle(title: title)?.id
                pendingPage = nil
            } else {
                let targetDate = pendingJournalTitle
                outcome = try graph.startJournal(date: targetDate, meta: meta("start journal"))
                selectedPageId = try graph.journalPage(date: targetDate)?.id
                pendingJournalTitle = nil
            }
            apply(outcome)
        }
    }

    public func updateDraft(blockId: String, text: String, isComposing: Bool, caret: Int? = nil) {
        guard focusedBlockId == blockId else { return }
        verticalMoveColumn = nil
        lastPlacedVerticalColumn = nil
        draftText = text
        isComposingIME = isComposing
        if let caret, !isComposing {
            let context = completionContext(text: draftText, caret: UInt32(caret))
            updateCompletion(context: context)
            isEditingRef = completionDismissal.isOpen(for: context)
        } else {
            isEditingRef = false
        }
        debounceTask?.cancel()
        guard !isComposing, !isEditingRef else { return }
        scheduleDebounceSave()
    }

    public func updateCaret(blockId: String, caret: Int) {
        guard focusedBlockId == blockId, !isComposingIME else { return }
        if caret != draftCaret {
            verticalMoveColumn = nil
            lastPlacedVerticalColumn = nil
        }
        draftCaret = caret
        let context = completionContext(text: draftText, caret: UInt32(caret))
        let wasEditingRef = isEditingRef
        if context != completion?.context {
            updateCompletion(context: context)
        }
        isEditingRef = completionDismissal.isOpen(for: context)
        if wasEditingRef && !isEditingRef && isDirty {
            scheduleDebounceSave()
        }
    }

    private func scheduleDebounceSave() {
        debounceTask?.cancel()
        let delay = debounceNanoseconds
        debounceTask = Task { [weak self] in
            if delay > 0 {
                try? await Task.sleep(nanoseconds: delay)
            }
            guard !Task.isCancelled else { return }
            self?.flushDraft()
        }
    }

    public func flushDraft() {
        document.flush()
        debounceTask?.cancel()
        debounceTask = nil
        guard !isComposingIME, let blockId = focusedBlockId, isDirty else { return }
        let interval = signposter.beginInterval("save")
        defer { signposter.endInterval("save", interval) }
        do {
            let content = BlockPresentation.combine(prefix: editPrefix, body: draftText)
            _ = try graph.applyOps(
                ops: [.updateBlock(id: blockId, content: content, expectedVersion: draftBaseVersion)],
                meta: meta("edit block", group: undoGroup)
            )
            applyChanges()
            if let saved = rows.first(where: { $0.id == blockId }) {
                if editPrefix.isEmpty {
                    draftBaseVersion = saved.version
                    draftBaseText = draftText
                } else {
                    rebase(on: saved)
                }
            }
        } catch FfiError.Core(code: "not_found", _), FfiError.Core(code: "deleted_entity", _) {
            applyChanges()
        } catch {
            report(error)
        }
    }

    public func handleReturn(at cursorOffset: Int) {
        record("return", "at=\(cursorOffset) block=\(focusedBlockId ?? "none")")
        guard let blockId = focusedBlockId else { return }
        cancelPendingSave()
        let (before, after) = TextOffsets.split(draftText, atScalar: cursorOffset)
        let combinedBefore = BlockPresentation.combine(prefix: editPrefix, body: before)
        let isZoomedRoot = blockId == zoomedBlockId
        command {
            if isZoomedRoot {
                return try graph.splitBlockAsChild(
                    blockId: blockId,
                    baseVersion: draftBaseVersion,
                    before: combinedBefore,
                    after: after,
                    meta: meta("split block")
                )
            }
            return try graph.splitBlock(
                blockId: blockId,
                baseVersion: draftBaseVersion,
                before: combinedBefore,
                after: after,
                meta: meta("split block")
            )
        }
    }

    public func handleBackspaceAtStart() {
        guard let blockId = focusedBlockId else { return }
        cancelPendingSave()
        let text = draftText
        let content = BlockPresentation.combine(prefix: editPrefix, body: text)
        command {
            try graph.backspaceAtStart(
                blockId: blockId,
                baseVersion: draftBaseVersion,
                content: content,
                text: text,
                meta: meta("backspace at start")
            )
        }
    }

    public func handleDeleteForwardAtEnd() {
        guard let blockId = focusedBlockId else { return }
        let content = BlockPresentation.combine(prefix: editPrefix, body: draftText)
        let hadPendingSave = debounceTask != nil
        cancelPendingSave()
        run {
            if let outcome = try graph.deleteForwardAtEnd(
                blockId: blockId,
                baseVersion: draftBaseVersion,
                content: content,
                meta: meta("delete forward at end")
            ) {
                apply(outcome)
            } else if hadPendingSave {
                flushDraft()
            }
        }
    }

    public func indentFocusedBlock() {
        guard let blockId = focusedBlockId else { return }
        flushDraft()
        command {
            try graph.indentBlock(blockId: blockId, baseVersion: draftBaseVersion, meta: meta("indent block"))
        }
    }

    public func outdentFocusedBlock() {
        guard let blockId = focusedBlockId else { return }
        flushDraft()
        command {
            try graph.outdentBlock(blockId: blockId, baseVersion: draftBaseVersion, meta: meta("outdent block"))
        }
    }

    @discardableResult
    public func indentDocumentBlock(_ blockId: String, outdent: Bool) -> Bool {
        document.flush()
        guard let pageId = selectedPageId,
              let paragraph = document.view?.paragraphs.first(where: { $0.blockId == blockId }) else {
            return false
        }
        var changed = false
        run {
            let outcome: FfiEditOutcome? = outdent
                ? try graph.outdentBlock(blockId: blockId, baseVersion: paragraph.version, meta: meta("outdent block"))
                : try graph.indentBlock(blockId: blockId, baseVersion: paragraph.version, meta: meta("indent block"))
            if outcome != nil {
                changed = true
                _ = try document.open(pageId: pageId)
                applyChanges()
            }
        }
        return changed
    }

    public func moveFocusUp(column: Int) {
        record("focus up", focusedBlockId ?? "none")
        guard let blockId = focusedBlockId,
              let idx = rows.firstIndex(where: { $0.id == blockId }),
              idx > 0 else {
            return
        }
        let targetColumn = (lastPlacedVerticalColumn == column ? verticalMoveColumn : nil) ?? column
        let target = rows[idx - 1]
        let text = BlockPresentation.editable(target).text
        let offset = TextOffsets.offsetInLastLine(atColumn: targetColumn, in: text)
        focusBlock(target.id, cursorOffset: offset)
        verticalMoveColumn = targetColumn
        lastPlacedVerticalColumn = TextOffsets.column(ofScalar: offset, in: text)
    }

    public func moveFocusDown(column: Int) {
        record("focus down", focusedBlockId ?? "none")
        guard let blockId = focusedBlockId,
              let idx = rows.firstIndex(where: { $0.id == blockId }),
              idx + 1 < rows.count else {
            return
        }
        let targetColumn = (lastPlacedVerticalColumn == column ? verticalMoveColumn : nil) ?? column
        let target = rows[idx + 1]
        let text = BlockPresentation.editable(target).text
        let offset = TextOffsets.offsetInFirstLine(atColumn: targetColumn, in: text)
        focusBlock(target.id, cursorOffset: offset)
        verticalMoveColumn = targetColumn
        lastPlacedVerticalColumn = TextOffsets.column(ofScalar: offset, in: text)
    }

    public func moveFocusToPreviousEnd() {
        guard let blockId = focusedBlockId,
              let idx = rows.firstIndex(where: { $0.id == blockId }),
              idx > 0 else {
            return
        }
        let target = rows[idx - 1]
        let text = BlockPresentation.editable(target).text
        focusBlock(target.id, cursorOffset: TextOffsets.length(text))
    }

    public func moveFocusToNextStart() {
        guard let blockId = focusedBlockId,
              let idx = rows.firstIndex(where: { $0.id == blockId }),
              idx + 1 < rows.count else {
            return
        }
        focusBlock(rows[idx + 1].id, cursorOffset: 0)
    }

    public func cycleTask(caret: Int) {
        guard let blockId = focusedBlockId else { return }
        flushDraft()
        let caretFromEnd = TextOffsets.length(draftText) - caret
        run {
            _ = try graph.cycleTask(blockId: blockId, baseVersion: draftBaseVersion, meta: meta("cycle task"))
            refreshFocused(caretFromEnd: caretFromEnd)
        }
    }

    private func blockRowInView(_ blockId: String) -> FfiFlatBlockRow? {
        if let row = rows.first(where: { $0.id == blockId }) {
            return row
        }
        for group in linkedReferences {
            for item in group.items {
                if let row = item.rows.first(where: { $0.id == blockId }) {
                    return row
                }
            }
        }
        return nil
    }

    public func toggleTaskDone(_ blockId: String) {
        if focusedBlockId == blockId {
            flushDraft()
        }
        guard let row = blockRowInView(blockId) else { return }
        let baseVersion = focusedBlockId == blockId ? draftBaseVersion : row.version
        let caretFromEnd = focusedBlockId == blockId ? 0 : nil as Int?
        run {
            _ = try graph.toggleTaskDone(blockId: blockId, baseVersion: baseVersion, meta: meta("toggle task"))
            if let caretFromEnd {
                refreshFocused(caretFromEnd: caretFromEnd)
            } else {
                applyChanges()
            }
        }
    }

    public func canToggleCollapse(_ row: FfiFlatBlockRow) -> Bool {
        row.hasChildren && row.id != zoomedBlockId
    }

    public func toggleCollapse(_ blockId: String) {
        leaveBlock()
        guard let row = blockRowInView(blockId), canToggleCollapse(row) else { return }
        run {
            _ = try graph.applyOps(
                ops: [.setCollapsed(id: row.id, collapsed: !row.collapsed)],
                meta: meta("toggle collapse")
            )
            applyChanges()
        }
    }

    public func undo() {
        flushDraft()
        run {
            _ = try graph.undoLast(actor: actor, force: false)
            afterHistoryStep()
        }
    }

    public func redo() {
        flushDraft()
        run {
            _ = try graph.redoLast(actor: actor, force: false)
            afterHistoryStep()
        }
    }

    @discardableResult
    public func runSearch(_ query: String) -> Task<Void, Never> {
        searchFlight.submit(query)
    }

    public func searchSettled() async {
        await searchFlight.settled()
    }

    public func completionSettled() async {
        await completionFlight.settled()
    }



    public func openSearchHit(_ hit: FfiSearchHit) {
        switch hit {
        case let .page(pageId, _, _, _, _, _):
            selectPage(pageId)
        case let .block(blockId, pageId, _, _, _, _, cursor, _):
            openBlock(blockId, on: pageId, cursor: cursor)
        }
    }

    public func open(_ row: PaletteRow) {
        switch row.kind {
        case let .page(page):
            selectPage(page.id)
        case let .block(block):
            openBlock(block.id, on: block.pageId, cursor: block.cursor)
        case let .create(title):
            openPageByTitle(title)
        case .command, .more, .tab:
            break
        }
    }

    public func preview(for row: PaletteRow) async -> PalettePreview? {
        do {
            switch row.kind {
            case let .page(page):
                return try await worker.run { try $0.previewPage(pageId: page.id, maxLines: 14) }.map(PalettePreview.page)
            case let .block(block):
                return try await worker.run { try $0.searchContext(blockId: block.id, before: 3, after: 6) }.map(PalettePreview.block)
            case .command, .more, .create, .tab:
                return nil
            }
        } catch {
            report(error)
            return nil
        }
    }

    private func openBlock(_ blockId: String, on pageId: String, cursor: UInt32) {
        if openInterceptor?(.block(blockId)) == true { return }
        selectPage(pageId)
        run {
            let index = try graph.revealBlock(blockId: blockId, meta: meta("reveal block"))
            if index >= windowOffset + pageWindowLimit {
                windowOffset = index - pageWindowLimit / 2
            }
            loadView()
        }
        guard let row = rows.first(where: { $0.id == blockId }) else { return }
        focusBlock(blockId, cursorOffset: editOffset(fromRendered: Int(cursor), in: row))
    }

    public func zoomFromBullet(_ blockId: String) {
        if openInterceptor?(.zoom(blockId)) == true { return }
        zoom(into: blockId)
    }

    public func zoom(into blockId: String) {
        record("zoom", blockId)
        let pageId = blockRowInView(blockId)?.pageId
            ?? (try? graph.blockRow(blockId: blockId))?.pageId
            ?? selectedPageId
        if let pageId {
            pushHistoryIfNeeded(for: .page(id: pageId, zoomedBlockId: blockId))
        }
        clearSelection()
        leaveBlock()
        isJournalStream = false
        if let pageId {
            selectedPageId = pageId
            pendingJournalTitle = nil
        }
        zoomedBlockId = blockId
        rows = []
        loadView()
    }

    public func zoomOut(to crumb: FfiCrumb) {
        if let pageId = selectedPageId {
            pushHistoryIfNeeded(for: .page(id: pageId, zoomedBlockId: crumb.blockId))
        }
        clearSelection()
        leaveBlock()
        zoomedBlockId = crumb.blockId
        rows = []
        loadView()
    }

    public func zoomIntoCurrentBlock() {
        if let blockId = focusedBlockId {
            let caret = draftCaret
            zoom(into: blockId)
            focusBlock(blockId, cursorOffset: caret)
        } else if let blockId = selectionFocusId ?? selectionAnchorId ?? orderedSelectedBlockIds().first {
            zoom(into: blockId)
            selectBlock(blockId)
        }
    }

    public func zoomOutOneLevel() {
        guard let cameFrom = zoomedBlockId, breadcrumb.count >= 2 else { return }
        let editing = focusedBlockId.map { (id: $0, caret: draftCaret) }
        let selected = selectionFocusId ?? selectionAnchorId
        zoomOut(to: breadcrumb[breadcrumb.count - 2])
        if let editing {
            if rows.contains(where: { $0.id == editing.id }) {
                focusBlock(editing.id, cursorOffset: editing.caret)
            } else {
                focusBlock(cameFrom)
            }
        } else if let selected, rows.contains(where: { $0.id == selected }) {
            selectBlock(selected)
        } else {
            selectBlock(cameFrom)
        }
    }

    public func moveFocusedBlock(up: Bool, caret: Int) {
        guard let blockId = focusedBlockId else { return }
        flushDraft()
        let caretFromEnd = TextOffsets.length(draftText) - caret
        run {
            let outcome = up
                ? try graph.moveBlockUp(blockId: blockId, baseVersion: draftBaseVersion, meta: meta("move block up"))
                : try graph.moveBlockDown(blockId: blockId, baseVersion: draftBaseVersion, meta: meta("move block down"))
            if outcome != nil {
                refreshFocused(caretFromEnd: caretFromEnd)
            }
        }
    }

    public func toggleFocusedCollapse(caret: Int) {
        guard let blockId = focusedBlockId, let row = rows.first(where: { $0.id == blockId }), canToggleCollapse(row) else { return }
        flushDraft()
        let caretFromEnd = TextOffsets.length(draftText) - caret
        run {
            _ = try graph.applyOps(
                ops: [.setCollapsed(id: blockId, collapsed: !row.collapsed)],
                meta: meta("toggle collapse")
            )
            refreshFocused(caretFromEnd: caretFromEnd)
        }
    }

    public func paste(_ pasted: String, selectionStart: Int, selectionEnd: Int) -> Bool {
        guard let blockId = focusedBlockId else { return false }
        cancelPendingSave()
        let (before, rest) = TextOffsets.split(draftText, atScalar: selectionStart)
        let (_, after) = TextOffsets.split(rest, atScalar: selectionEnd - selectionStart)
        var handled = false
        run {
            guard let outcome = try graph.pasteText(
                blockId: blockId,
                baseVersion: draftBaseVersion,
                before: BlockPresentation.combine(prefix: editPrefix, body: before),
                after: after,
                pasted: pasted,
                meta: meta("paste")
            ) else { return }
            handled = true
            apply(outcome)
        }
        return handled
    }

    public func focusedBlockMarkdown() -> String? {
        guard let blockId = focusedBlockId else { return nil }
        flushDraft()
        var markdown: String?
        run { markdown = try graph.subtreeMarkdown(blockId: blockId) }
        return markdown
    }

    public func moveCompletion(_ delta: Int) {
        guard var state = completion, !state.items.isEmpty else { return }
        state.selected = (state.selected + delta + state.items.count) % state.items.count
        completion = state
    }

    public func acceptCompletion(at index: Int? = nil) {
        guard let state = completion else { return }
        let chosen = index ?? state.selected
        guard state.items.indices.contains(chosen) else { return }
        let item = state.items[chosen]
        if let command = item.slash {
            runSlashCommand(command, context: state.context)
            return
        }
        let value = item.value
        clearCompletion()
        isEditingRef = false
        let edit = applyCompletion(text: draftText, context: state.context, value: value)
        draftText = edit.text
        requestCursor(Int(edit.caret))
        flushDraft()
    }

    public func dismissCompletion() {
        completionDismissal.dismiss(completion?.context)
        clearCompletion()
        if isEditingRef {
            isEditingRef = false
            if isDirty {
                scheduleDebounceSave()
            }
        }
    }

    private func updateCompletion(context: FfiCompletionContext?) {
        guard completionDismissal.allows(context), let context else {
            clearCompletion()
            return
        }
        let interval = signposter.beginInterval("completion")
        defer { signposter.endInterval("completion", interval) }
        completionTicket &+= 1
        var items: [CompletionItem] = []
        switch context.kind {
        case .page:
            items = pageCompletionItems(query: context.query)
        case .tag:
            items = tagCompletionItems(query: context.query)
        case .block:
            guard context.query.count >= 3 else {
                clearCompletion()
                return
            }
            requestBlockCompletion(context)
            return
        case .slash:
            items = slashCommands(matching: context.query)
        case .emoji:
            items = emojiCompletionItems(query: context.query)
        }
        completion = items.isEmpty ? nil : CompletionState(context: context, items: items, selected: 0)
    }

    private func clearCompletion() {
        completionTicket &+= 1
        update(\.completion, to: nil)
    }

    private func requestBlockCompletion(_ context: FfiCompletionContext) {
        completionFlight.submit(BlockCompletionJob(context: context, editing: focusedBlockId, ticket: completionTicket))
    }

    private func completeBlockReference(_ job: BlockCompletionJob) async {
        let query = job.context.query
        guard let hits = try? await worker.run({ try $0.search(query: query, limit: 20) }),
              !completionFlight.hasPending, job.ticket == completionTicket, focusedBlockId == job.editing else { return }
        let items: [CompletionItem] = hits.compactMap { hit in
            guard case let .block(blockId, _, _, _, breadcrumb, snippet, _, _) = hit, blockId != job.editing else {
                return nil
            }
            return CompletionItem(
                label: snippet.map(\.text).joined(),
                detail: SearchPresentation.breadcrumb(breadcrumb),
                value: blockId,
                isNew: false
            )
        }
        update(\.completion, to: items.isEmpty ? nil : CompletionState(context: job.context, items: items, selected: 0))
    }

    public func pageCompletionItems(query: String) -> [CompletionItem] {
        let pages: [FfiPage]
        do {
            pages = try graph.suggestPages(query: query, limit: 8)
        } catch {
            report(error)
            return []
        }
        var items = pages.map { CompletionItem(label: $0.title, detail: nil, value: $0.title, isNew: false) }
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        if !trimmed.isEmpty, !pages.contains(where: { $0.title.caseInsensitiveCompare(trimmed) == .orderedSame }) {
            items.append(CompletionItem(label: trimmed, detail: "New page", value: trimmed, isNew: true))
        }
        return items
    }

    public func tagCompletionItems(query: String) -> [CompletionItem] {
        let pages: [FfiPage]
        do {
            pages = try graph.suggestTags(query: query, limit: 8)
        } catch {
            report(error)
            return []
        }
        var items = pages.map { CompletionItem(label: $0.title, detail: nil, value: $0.title, isNew: false) }
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        if !trimmed.isEmpty, !pages.contains(where: { $0.title.caseInsensitiveCompare(trimmed) == .orderedSame }) {
            items.append(CompletionItem(label: trimmed, detail: "New tag", value: trimmed, isNew: true))
        }
        return items
    }

    public func emojiCompletionItems(query: String) -> [CompletionItem] {
        PithCore.suggestEmojis(query: query, limit: 8).map {
            CompletionItem(label: ":\($0.shortcode):", detail: nil, value: $0.glyph, isNew: false)
        }
    }

    private func slashCommands(matching query: String) -> [CompletionItem] {
        do {
            return try PithCore.slashCommands(query: query).map {
                CompletionItem(label: $0.label, detail: $0.detail, value: $0.label, isNew: false, slash: $0.command)
            }
        } catch {
            report(error)
            return []
        }
    }

    private func runSlashCommand(_ command: FfiSlashCommand, context: FfiCompletionContext) {
        guard let blockId = focusedBlockId else { return }
        cancelPendingSave()
        clearCompletion()
        isEditingRef = false
        let caret = TextOffsets.length(editPrefix) + Int(context.end)
        run {
            guard let outcome = try graph.runSlashCommand(
                blockId: blockId,
                baseVersion: draftBaseVersion,
                text: editPrefix + draftText,
                caret: UInt32(caret),
                command: command,
                meta: meta("slash command")
            ) else { return }
            apply(outcome)
        }
    }

    public func pollExternalChanges() {
        refreshToday()
        if listScreen?.filePath != nil {
            file.refreshIfChanged()
        }
        do {
            let currentVersion = try graph.dataVersion()
            guard currentVersion != lastDataVersion else { return }
            lastDataVersion = currentVersion
            applyChanges(fromRemote: true)
        } catch {
            report(error)
        }
    }

    public func reloadAfterSyncJoin() {
        run {
            lastDataVersion = try graph.dataVersion()
            changeCursor = try graph.changeCursor()
            try showTodayJournal()
            refreshTags()
        }
    }

    private var isDirty: Bool {
        focusedBlockId != nil && draftText != draftBaseText
    }

    public func refreshToday() {
        let showsTodayStream = listScreen == nil && isJournalStream && zoomedBlockId == nil
        guard !(showsTodayStream && (focusedBlockId != nil || hasBlockSelection)) else { return }
        run {
            let now = try today()
            guard now != todayTitle else { return }
            todayTitle = now
            try reloadJournals()
            if showsTodayStream {
                isRestoringHistory = true
                defer { isRestoringHistory = false }
                openTodayJournal()
            }
        }
    }

    private func showTodayJournal() throws {
        if let journal = try graph.journalPage(date: todayTitle) {
            pendingJournalTitle = nil
            selectedPageId = journal.id
        } else {
            selectedPageId = nil
            pendingJournalTitle = todayTitle
        }
        loadEverything()
    }

    private func beginEditing(_ row: FfiFlatBlockRow) {
        lastEditedBlockId = row.id
        focusedBlockId = row.id
        rebase(on: row)
        draftText = draftBaseText
        undoGroup = newId()
    }

    private func endEditing() {
        cancelPendingSave()
        clearCompletion()
        focusedBlockId = nil
        draftText = ""
    }

    private func leaveBlock() {
        flushDraft()
        endEditing()
    }

    private func cancelPendingSave() {
        debounceTask?.cancel()
        debounceTask = nil
        isComposingIME = false
        isEditingRef = false
    }

    private func command(_ body: () throws -> FfiEditOutcome?) {
        run {
            guard let outcome = try body() else { return }
            apply(outcome)
        }
    }

    private func apply(_ outcome: FfiEditOutcome) {
        applyChanges()
        guard let row = rows.first(where: { $0.id == outcome.focusBlockId }) else { return }
        let cursor = outcome.cursor.map { editOffset(fromRendered: Int($0), in: row) }
        if focusedBlockId == row.id {
            rebase(on: row)
            undoGroup = newId()
            draftText = draftBaseText
        } else {
            beginEditing(row)
        }
        requestCursor(cursor ?? TextOffsets.length(draftText))
    }

    private func afterHistoryStep() {
        applyChanges()
        if let focused = focusedBlockId, let row = rows.first(where: { $0.id == focused }) {
            beginEditing(row)
            requestCursor(TextOffsets.length(draftText))
        }
    }

    private func adoptExternalEditOfFocusedBlock() {
        guard !isDirty,
              let blockId = focusedBlockId,
              let row = rows.first(where: { $0.id == blockId }),
              row.version != draftBaseVersion else { return }
        rebase(on: row)
        draftText = draftBaseText
        requestCursor(TextOffsets.length(draftText))
    }

    private func refreshFocused(caretFromEnd: Int) {
        applyChanges()
        guard let blockId = focusedBlockId, let row = rows.first(where: { $0.id == blockId }) else { return }
        rebase(on: row)
        draftText = draftBaseText
        requestCursor(max(0, TextOffsets.length(draftText) - caretFromEnd))
    }

    private func rebase(on row: FfiFlatBlockRow) {
        let editable = BlockPresentation.editable(row)
        draftBaseVersion = row.version
        draftBaseText = editable.text
        editPrefix = editable.prefix
    }

    private func editOffset(fromRendered offset: Int, in row: FfiFlatBlockRow) -> Int {
        max(0, offset - TextOffsets.length(BlockPresentation.editable(row).prefix))
    }

    private func run(_ body: () throws -> Void) {
        do {
            try body()
        } catch {
            report(error)
        }
    }

    private func report(_ error: Error) {
        if case let FfiError.Core(_, message) = error {
            errorMessage = message
        } else {
            errorMessage = "\(error)"
        }
    }

    private func meta(_ summary: String, group: String? = nil) -> FfiTxMeta {
        FfiTxMeta(writer: .user, actor: actor, session: nil, summary: summary, undoGroup: group)
    }

    private func requestCursor(_ offset: Int) {
        requestedCursorOffset = offset
        draftCaret = offset
        cursorRequestSeq &+= 1
    }
}
