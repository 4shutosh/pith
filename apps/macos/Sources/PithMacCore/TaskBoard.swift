import CoreGraphics
import Foundation
import PithCore

public enum TaskScope: Equatable, Hashable {
    case open
    case tag(String)

    public var tagId: String? {
        if case let .tag(id) = self { return id }
        return nil
    }
}

public enum TaskBoardSection: Int, CaseIterable, Equatable {
    case inProgress
    case toDo
    case waiting
    case done

    public init(_ state: FfiTaskState) {
        switch state {
        case .doing: self = .inProgress
        case .todo: self = .toDo
        case .waiting: self = .waiting
        case .done, .canceled: self = .done
        }
    }
}

public struct TaskBoardGroup: Equatable {
    public let section: TaskBoardSection
    public let items: [FfiTaskItem]
}

public enum TaskBoard {
    public static let shownByDefault = 20

    public static func capped(_ section: TaskBoardSection, in scope: TaskScope) -> Bool {
        switch scope {
        case .open: return section == .toDo || section == .waiting
        case .tag: return section == .done
        }
    }

    public static func groups(_ items: [FfiTaskItem], pinned: [String: TaskBoardSection] = [:]) -> [TaskBoardGroup] {
        var bySection: [TaskBoardSection: [FfiTaskItem]] = [:]
        for item in items {
            let section = pinned[item.row.id] ?? TaskBoardSection(item.state)
            bySection[section, default: []].append(item)
        }
        return TaskBoardSection.allCases.compactMap { section in
            guard let items = bySection[section], !items.isEmpty else { return nil }
            return TaskBoardGroup(section: section, items: items)
        }
    }

    public static func pins(_ groups: [TaskBoardGroup]) -> [String: TaskBoardSection] {
        var out: [String: TaskBoardSection] = [:]
        for group in groups {
            for item in group.items {
                out[item.row.id] = group.section
            }
        }
        return out
    }

    public static func shown(_ group: TaskBoardGroup, in scope: TaskScope, expanded: Set<TaskBoardSection>) -> [FfiTaskItem] {
        guard capped(group.section, in: scope), !expanded.contains(group.section) else { return group.items }
        return Array(group.items.prefix(shownByDefault))
    }
}

public enum TagPickerMark: Equatable {
    case own
    case inherited
    case fallback
    case none

    public init(_ tagId: String, in tags: FfiTaskTags) {
        if tags.own.contains(tagId) {
            self = .own
        } else if tags.inherited.contains(tagId) {
            self = .inherited
        } else if tags.fallback == tagId {
            self = .fallback
        } else {
            self = .none
        }
    }

    public var isOn: Bool {
        self != .none
    }

    public var canToggle: Bool {
        self != .inherited
    }
}

public struct TagSidebarRows: Equatable {
    public let active: [FfiTrackedTag]
    public let quiet: [FfiTrackedTag]

    public init(_ tags: [FfiTrackedTag]) {
        active = tags.filter { $0.counts.open > 0 || $0.page.defaultTag }
        quiet = tags.filter { $0.counts.open == 0 && !$0.page.defaultTag }
    }
}

@MainActor
public final class TaskTagsModel: ObservableObject {
    @Published public private(set) var tags: [FfiTrackedTag] = [] {
        didSet { byId = Dictionary(tags.map { ($0.page.id, $0) }, uniquingKeysWith: { first, _ in first }) }
    }
    private var byId: [String: FfiTrackedTag] = [:]
    @Published public private(set) var counts = FfiTaskCounts(open: 0, todo: 0, doing: 0, waiting: 0, done: 0, canceled: 0)

    public init() {}

    public func show(tags: [FfiTrackedTag], counts: FfiTaskCounts) {
        if self.tags != tags {
            self.tags = tags
        }
        if self.counts != counts {
            self.counts = counts
        }
    }

    public func tag(_ id: String) -> FfiTrackedTag? {
        byId[id]
    }
}

public struct TaskScreenLayout: Equatable {
    public let metaInline: Bool
    public let compactSort: Bool
    public let filterWidth: CGFloat
    public let metaMaxWidth: CGFloat

    public init(width: CGFloat) {
        metaInline = width >= 600
        metaMaxWidth = (width * 0.4).rounded(.down)
        compactSort = width < 440
        filterWidth = width >= 600 ? 260 : .infinity
    }
}

public enum TaskSort: String, CaseIterable, Equatable {
    case recent = "Recent"
    case oldest = "Oldest first"
    case page = "By page"
}

public enum TaskTagFilter: Equatable, Hashable {
    case all
    case tag(String)
    case untagged
}

public struct TaskQuery: Equatable {
    public var text: String
    public var tag: TaskTagFilter
    public var sort: TaskSort

    public init(text: String = "", tag: TaskTagFilter = .all, sort: TaskSort = .recent) {
        self.text = text
        self.tag = tag
        self.sort = sort
    }

    public var isFiltering: Bool {
        !text.trimmingCharacters(in: .whitespaces).isEmpty || tag != .all
    }
}

public struct TaskTagChip: Equatable {
    public let filter: TaskTagFilter
    public let count: Int

    public init(filter: TaskTagFilter, count: Int) {
        self.filter = filter
        self.count = count
    }
}

public extension TaskBoard {
    static func crumbLine(_ item: FfiTaskItem, format: JournalDateFormat) -> String {
        item.crumbs.enumerated().map { index, crumb in
            index == 0 && item.pageJournalDay != nil ? format.format(crumb.label) : crumb.label
        }.joined(separator: " › ")
    }

    static func sideTagIds(_ item: FfiTaskItem, in scope: TaskScope?) -> [String] {
        item.tagIds.filter { !item.ownTagIds.contains($0) && $0 != scope?.tagId }
    }

    static func searchText(_ item: FfiTaskItem) -> String {
        let text = BlockPresentation.runs(item.row.display, showLinkBrackets: false).runs.map(\.display).joined()
        return ([text] + item.crumbs.map(\.label)).joined(separator: " ").lowercased()
    }

    static func apply(_ query: TaskQuery, to items: [FfiTaskItem], searchText: [String: String]) -> [FfiTaskItem] {
        let needle = query.text.trimmingCharacters(in: .whitespaces).lowercased()
        let words = needle.split(separator: " ").map(String.init)
        let kept = items.filter { item in
            let tagMatches: Bool
            switch query.tag {
            case .all: tagMatches = true
            case let .tag(id): tagMatches = item.tagIds.contains(id)
            case .untagged: tagMatches = item.tagIds.isEmpty
            }
            guard tagMatches else { return false }
            guard !words.isEmpty else { return true }
            let haystack = searchText[item.row.id] ?? Self.searchText(item)
            return words.allSatisfy { haystack.contains($0) }
        }
        let indexed = Array(kept.enumerated())
        switch query.sort {
        case .recent:
            return kept
        case .oldest:
            let sorted = indexed.sorted { (lhs: (offset: Int, element: FfiTaskItem), rhs: (offset: Int, element: FfiTaskItem)) -> Bool in
                let left: Int64 = lhs.element.updatedAt
                let right: Int64 = rhs.element.updatedAt
                if left != right { return left < right }
                return lhs.offset < rhs.offset
            }
            return sorted.map(\.element)
        case .page:
            return indexed.sorted { lhs, rhs in
                let left = pageKey(lhs.element)
                let right = pageKey(rhs.element)
                return left != right ? left < right : lhs.offset < rhs.offset
            }.map(\.element)
        }
    }

    private static func pageKey(_ item: FfiTaskItem) -> PageSortKey {
        if let day = item.pageJournalDay {
            return PageSortKey(isJournal: true, newestDay: -Int(day), title: "")
        }
        return PageSortKey(isJournal: false, newestDay: 0, title: (item.crumbs.first?.label ?? "").lowercased())
    }

    static func tagChips(_ items: [FfiTaskItem], tags: [FfiTrackedTag]) -> [TaskTagChip] {
        var counts: [String: Int] = [:]
        var untagged = 0
        for item in items {
            if item.tagIds.isEmpty {
                untagged += 1
            }
            for id in item.tagIds {
                counts[id, default: 0] += 1
            }
        }
        let titled = tags.filter { counts[$0.page.id, default: 0] > 0 }.sorted { lhs, rhs in
            let left = counts[lhs.page.id, default: 0]
            let right = counts[rhs.page.id, default: 0]
            return left != right ? left > right : lhs.page.title.localizedCaseInsensitiveCompare(rhs.page.title) == .orderedAscending
        }
        var chips = [TaskTagChip(filter: .all, count: items.count)]
        chips += titled.map { TaskTagChip(filter: .tag($0.page.id), count: counts[$0.page.id, default: 0]) }
        if untagged > 0 {
            chips.append(TaskTagChip(filter: .untagged, count: untagged))
        }
        return chips
    }
}

private struct PageSortKey: Comparable {
    let isJournal: Bool
    let newestDay: Int
    let title: String

    static func < (lhs: PageSortKey, rhs: PageSortKey) -> Bool {
        if lhs.isJournal != rhs.isJournal { return !lhs.isJournal }
        if lhs.newestDay != rhs.newestDay { return lhs.newestDay < rhs.newestDay }
        return lhs.title < rhs.title
    }
}

@MainActor
public final class TasksModel: ObservableObject {
    @Published public private(set) var scope: TaskScope?
    @Published public private(set) var groups: [TaskBoardGroup] = []
    @Published public private(set) var chips: [TaskTagChip] = []
    @Published public private(set) var isLoaded = false
    @Published public var expanded: Set<TaskBoardSection> = []
    @Published public var query = TaskQuery() {
        didSet {
            if query != oldValue {
                regroup()
            }
        }
    }
    private var items: [FfiTaskItem] = []
    private var searchText: [String: String] = [:]
    private var pinned: [String: TaskBoardSection] = [:]
    private var knownTags: [FfiTrackedTag] = []

    public init() {}

    public func open(_ scope: TaskScope) {
        guard self.scope != scope else { return }
        self.scope = scope
        reset()
        expanded = []
        query = TaskQuery()
    }

    public func close() {
        scope = nil
        reset()
    }

    private func reset() {
        items = []
        searchText = [:]
        groups = []
        chips = []
        pinned = [:]
        isLoaded = false
    }

    public func show(_ items: [FfiTaskItem], for scope: TaskScope, tags: [FfiTrackedTag] = []) {
        guard self.scope == scope else { return }
        self.items = items
        knownTags = tags
        searchText = Dictionary(items.map { ($0.row.id, TaskBoard.searchText($0)) }, uniquingKeysWith: { first, _ in first })
        let nextChips = TaskBoard.tagChips(items, tags: tags)
        if chips != nextChips {
            chips = nextChips
        }
        regroup()
        isLoaded = true
    }

    private func regroup() {
        let next = TaskBoard.groups(TaskBoard.apply(query, to: items, searchText: searchText), pinned: pinned)
        pinned.merge(TaskBoard.pins(next)) { _, new in new }
        if groups != next {
            groups = next
        }
    }

    public var visibleItems: [FfiTaskItem] {
        guard let scope else { return [] }
        return groups.flatMap { TaskBoard.shown($0, in: scope, expanded: expanded) }
    }
}

public struct TaskStatusOption: Equatable {
    public let state: FfiTaskState?
    public let title: String
    public let key: String

    public static let all: [TaskStatusOption] = [
        TaskStatusOption(state: .todo, title: "To do", key: "1"),
        TaskStatusOption(state: .doing, title: "Doing", key: "2"),
        TaskStatusOption(state: .waiting, title: "Waiting", key: "3"),
        TaskStatusOption(state: .done, title: "Done", key: "4"),
        TaskStatusOption(state: .canceled, title: "Canceled", key: "5"),
        TaskStatusOption(state: nil, title: "Clear", key: "0"),
    ]

    public static func current(_ status: TaskStatus) -> FfiTaskState {
        switch status {
        case .todo: return .todo
        case .doing: return .doing
        case .waiting: return .waiting
        case .done: return .done
        case .canceled: return .canceled
        }
    }

    public static func option(forKey key: String) -> TaskStatusOption? {
        all.first { $0.key == key }
    }

    public static func initialIndex(_ status: TaskStatus) -> Int {
        all.firstIndex { $0.state == current(status) } ?? 0
    }
}

public struct StatusMenuRequest: Equatable {
    public let blockId: String
    public let current: TaskStatus
    public let anchor: CGRect

    public init(blockId: String, current: TaskStatus, anchor: CGRect) {
        self.blockId = blockId
        self.current = current
        self.anchor = anchor
    }
}

public enum MenuPlacement {
    public static let margin: CGFloat = 8
    public static let gap: CGFloat = 4
    public static let leadingInset: CGFloat = 6

    public static func origin(anchor: CGRect, menu: CGSize, container: CGSize) -> CGPoint {
        let maxX = max(margin, container.width - menu.width - margin)
        let x = min(max(margin, anchor.minX - leadingInset), maxX)
        let below = anchor.maxY + gap
        let above = anchor.minY - gap - menu.height
        let y = below + menu.height <= container.height - margin ? below : max(margin, above)
        return CGPoint(x: x, y: y)
    }
}

public struct TagNameDraft: Equatable {
    public var text: String
    public var highlighted: Int?

    public init(text: String = "", highlighted: Int? = nil) {
        self.text = text
        self.highlighted = highlighted
    }

    public func choice(from suggestions: [String]) -> String? {
        if let highlighted, suggestions.indices.contains(highlighted) {
            return suggestions[highlighted]
        }
        let typed = text.trimmingCharacters(in: .whitespaces)
        return typed.isEmpty ? nil : typed
    }

    public mutating func move(_ delta: Int, count: Int) {
        guard count > 0 else {
            highlighted = nil
            return
        }
        switch highlighted {
        case nil: highlighted = delta > 0 ? 0 : nil
        case let index?:
            let next = index + delta
            highlighted = next < 0 ? nil : min(next, count - 1)
        }
    }
}
