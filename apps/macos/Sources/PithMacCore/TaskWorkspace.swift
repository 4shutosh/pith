import CoreGraphics
import Foundation
import PithCore

public enum TaskPageFilter: Equatable, Hashable {
    case all
    case page(String)
    case journals
}

public struct TaskPageEntry: Equatable {
    public let filter: TaskPageFilter
    public let title: String
    public let count: Int

    public init(filter: TaskPageFilter, title: String, count: Int) {
        self.filter = filter
        self.title = title
        self.count = count
    }
}

public enum TaskStep: Equatable {
    case up
    case down
    case left
    case right
}

public enum TaskScopeRow: Equatable, Hashable {
    case tag(TaskTagFilter)
    case page(TaskPageFilter)
}

public enum TaskScopeColumn {
    public static let pagesShown = 10

    public static func shownPages(_ pages: [TaskPageEntry], expanded: Bool) -> [TaskPageEntry] {
        expanded ? pages : Array(pages.prefix(pagesShown))
    }

    public static func pageRows(_ pages: [TaskPageEntry]) -> [TaskPageFilter] {
        [.all] + pages.map(\.filter)
    }

    public static func step<Row: Equatable>(from current: Row, by delta: Int, in rows: [Row]) -> Row? {
        guard !rows.isEmpty else { return nil }
        guard let index = rows.firstIndex(of: current) else { return rows[0] }
        return rows[min(rows.count - 1, max(0, index + delta))]
    }
}

public enum TaskKeyRegion: Int, Equatable {
    case pages
    case tasks

    public func moved(_ step: TaskStep) -> TaskKeyRegion {
        switch step {
        case .left: return TaskKeyRegion(rawValue: rawValue - 1) ?? self
        case .right: return TaskKeyRegion(rawValue: rawValue + 1) ?? self
        case .up, .down: return self
        }
    }
}

public extension TaskBoard {
    static let statusFilters: [TaskBoardSection] = [.toDo, .inProgress, .waiting]

    static func statusFilters(for scope: TaskScope?) -> [TaskBoardSection] {
        switch scope {
        case .tag: return [.toDo, .inProgress, .waiting, .done]
        case .open, nil: return statusFilters
        }
    }

    static func statusCounts(_ items: [FfiTaskItem]) -> [TaskBoardSection: Int] {
        var counts: [TaskBoardSection: Int] = [:]
        for item in items {
            counts[TaskBoardSection(item.state), default: 0] += 1
        }
        return counts
    }

    static func inStatus(_ items: [FfiTaskItem], _ status: TaskBoardSection?) -> [FfiTaskItem] {
        guard let status else { return items }
        return items.filter { TaskBoardSection($0.state) == status }
    }

    static func statusFilter(after current: TaskBoardSection?, for scope: TaskScope? = .open) -> TaskBoardSection? {
        let filters = statusFilters(for: scope)
        guard let current else { return filters.first }
        guard let index = filters.firstIndex(of: current), filters.indices.contains(index + 1) else { return nil }
        return filters[index + 1]
    }

    static func pageFilter(_ item: FfiTaskItem) -> TaskPageFilter {
        item.pageJournalDay == nil ? .page(item.row.pageId) : .journals
    }

    static func pages(_ items: [FfiTaskItem]) -> [TaskPageEntry] {
        var order: [TaskPageFilter] = []
        var counts: [TaskPageFilter: Int] = [:]
        var titles: [TaskPageFilter: String] = [:]
        for item in items {
            let filter = pageFilter(item)
            if counts[filter] == nil {
                order.append(filter)
                titles[filter] = filter == .journals ? "" : item.crumbs.first?.label ?? ""
            }
            counts[filter, default: 0] += 1
        }
        return order.map { TaskPageEntry(filter: $0, title: titles[$0] ?? "", count: counts[$0] ?? 0) }
    }

    static func pageTitle(_ item: FfiTaskItem, format: JournalDateFormat) -> String {
        let label = item.crumbs.first?.label ?? ""
        return item.pageJournalDay != nil ? format.format(label) : label
    }

    static func location(_ item: FfiTaskItem, format: JournalDateFormat, within page: TaskPageFilter) -> String {
        if case .page = page {
            return item.crumbs.dropFirst().map(\.label).joined(separator: " › ")
        }
        return crumbLine(item, format: format)
    }

    static func step(from id: String?, _ step: TaskStep, in columns: [[String]]) -> String? {
        let filled = columns.filter { !$0.isEmpty }
        guard let first = filled.first?.first else { return nil }
        guard let id,
              let column = filled.firstIndex(where: { $0.contains(id) }),
              let row = filled[column].firstIndex(of: id) else { return first }
        switch step {
        case .up:
            return filled[column][max(0, row - 1)]
        case .down:
            return filled[column][min(filled[column].count - 1, row + 1)]
        case .left, .right:
            let next = column + (step == .left ? -1 : 1)
            guard filled.indices.contains(next) else { return nil }
            return filled[next][min(filled[next].count - 1, row)]
        }
    }
}

public struct TaskOutlineRow: Equatable {
    public let item: FfiTaskItem
    public let depth: Int
}

public struct TaskOutlineGroup: Equatable {
    public let pageId: String
    public let rows: [TaskOutlineRow]
}

public enum TaskOutline {
    public static let maxDepth = 3

    public static func groups(_ items: [FfiTaskItem]) -> [TaskOutlineGroup] {
        var namedOrder: [String] = []
        var journalDays: [String: Int32] = [:]
        var byPage: [String: [FfiTaskItem]] = [:]
        for item in items {
            if byPage[item.row.pageId] == nil {
                if let day = item.pageJournalDay {
                    journalDays[item.row.pageId] = day
                } else {
                    namedOrder.append(item.row.pageId)
                }
            }
            byPage[item.row.pageId, default: []].append(item)
        }
        let journalOrder = journalDays.keys.sorted { lhs, rhs in
            let left = journalDays[lhs] ?? 0
            let right = journalDays[rhs] ?? 0
            return left != right ? left > right : lhs < rhs
        }
        return (namedOrder + journalOrder).map { pageId in
            var depths: [String: Int] = [:]
            let rows = (byPage[pageId] ?? []).map { item -> TaskOutlineRow in
                let parent = item.crumbs.reversed().compactMap(\.blockId).first { depths[$0] != nil }
                let depth = parent.flatMap { depths[$0] }.map { min(maxDepth, $0 + 1) } ?? 0
                depths[item.row.id] = depth
                return TaskOutlineRow(item: item, depth: depth)
            }
            return TaskOutlineGroup(pageId: pageId, rows: rows)
        }
    }
}

public struct TaskWorkspaceLayout: Equatable {
    public static let pagesWidth: CGFloat = 176
    public static let gap: CGFloat = 32
    public static let minimumMainWidth: CGFloat = 420

    public let showsPagesRail: Bool
    public let mainWidth: CGFloat

    public init(width: CGFloat, hasPagesRail: Bool = true) {
        let rail = Self.pagesWidth + Self.gap
        showsPagesRail = hasPagesRail && width >= rail + Self.minimumMainWidth
        mainWidth = showsPagesRail ? width - rail : width
    }
}
