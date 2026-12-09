import CoreGraphics
import Foundation

public enum SavedPaneTarget: Codable, Equatable {
    case journals
    case page(id: String, zoomedBlockId: String?)
    case pendingJournal(date: String)
    case allPages
    case shortcuts
    case settings
    case tasksOpen
    case tasksTag(String)
    case file(String)

    public static func from(
        listScreen: ListScreen?,
        isJournalStream: Bool,
        selectedPageId: String?,
        zoomedBlockId: String?,
        pendingPage: PendingPage?
    ) -> SavedPaneTarget? {
        if let screen = listScreen {
            switch screen {
            case .allPages: return .allPages
            case .shortcuts: return .shortcuts
            case .settings: return .settings
            case .tasks(.open): return .tasksOpen
            case let .tasks(.tag(id)): return .tasksTag(id)
            case .picker: return nil
            case let .file(path): return .file((path as NSString).standardizingPath)
            }
        }
        if isJournalStream && zoomedBlockId == nil {
            return .journals
        }
        if let pageId = selectedPageId {
            return .page(id: pageId, zoomedBlockId: zoomedBlockId)
        }
        if case let .journal(date) = pendingPage {
            return .pendingJournal(date: date)
        }
        return nil
    }
}

public struct SavedPaneShare: Codable, Equatable {
    public var node: SavedPaneNode
    public var fraction: Double

    public init(node: SavedPaneNode, fraction: Double) {
        self.node = node
        self.fraction = fraction
    }
}

public indirect enum SavedPaneNode: Codable, Equatable {
    case pane(id: UUID, target: SavedPaneTarget)
    case split(PaneAxis, [SavedPaneShare])

    public var paneEntries: [(UUID, SavedPaneTarget)] {
        switch self {
        case let .pane(id, target):
            return [(id, target)]
        case let .split(_, shares):
            return shares.flatMap(\.node.paneEntries)
        }
    }

    public var paneNode: PaneNode {
        switch self {
        case let .pane(id, _):
            return .pane(id)
        case let .split(axis, shares):
            return .split(axis, shares.map { PaneShare($0.node.paneNode, CGFloat($0.fraction)) })
        }
    }
}

public struct SavedWorkspaceTab: Codable, Equatable {
    public var id: UUID
    public var root: SavedPaneNode
    public var focusedPane: UUID
    public var isMaximized: Bool

    public init(id: UUID, root: SavedPaneNode, focusedPane: UUID, isMaximized: Bool) {
        self.id = id
        self.root = root
        self.focusedPane = focusedPane
        self.isMaximized = isMaximized
    }
}

public struct WorkspaceSession: Codable, Equatable {
    public var tabs: [SavedWorkspaceTab]
    public var activeIndex: Int

    public init(tabs: [SavedWorkspaceTab], activeIndex: Int) {
        self.tabs = tabs
        self.activeIndex = activeIndex
    }

    public static func capture(
        layout: WorkspaceLayout,
        target: (UUID) -> SavedPaneTarget?
    ) -> WorkspaceSession? {
        var seenPanes = Set<UUID>()
        var keptTabs: [SavedWorkspaceTab] = []
        var nextActive = 0
        var activeAssigned = false

        for (index, tab) in layout.tabs.enumerated() {
            guard let root = buildNode(tab.layout.root, target: target, seenPanes: &seenPanes) else {
                continue
            }
            let leaves = root.paneEntries.map(\.0)
            let focused = leaves.contains(tab.focusedPane) ? tab.focusedPane : leaves[0]
            let maximized = tab.isMaximized && leaves.count > 1 && focused == tab.focusedPane
            if index == layout.activeIndex {
                nextActive = keptTabs.count
                activeAssigned = true
            } else if !activeAssigned && index < layout.activeIndex {
                nextActive = keptTabs.count
            }
            keptTabs.append(SavedWorkspaceTab(id: tab.id, root: root, focusedPane: focused, isMaximized: maximized))
        }

        guard !keptTabs.isEmpty else { return nil }
        return WorkspaceSession(tabs: keptTabs, activeIndex: min(max(0, nextActive), keptTabs.count - 1))
    }

    public func resolved(validate: (SavedPaneTarget) -> SavedPaneTarget?) -> WorkspaceSession? {
        var seenPanes = Set<UUID>()
        var keptTabs: [SavedWorkspaceTab] = []
        var nextActive = 0
        var activeAssigned = false

        for (index, tab) in tabs.enumerated() {
            guard let root = Self.resolveNode(tab.root, validate: validate, seenPanes: &seenPanes) else {
                continue
            }
            let layout = PaneLayout(root: root.paneNode)
            guard layout.columns <= PaneLayout.maximumColumns, layout.rows <= PaneLayout.maximumRows else {
                continue
            }
            let leaves = root.paneEntries.map(\.0)
            let focused = leaves.contains(tab.focusedPane) ? tab.focusedPane : leaves[0]
            let maximized = tab.isMaximized && leaves.count > 1 && focused == tab.focusedPane
            if index == activeIndex {
                nextActive = keptTabs.count
                activeAssigned = true
            } else if !activeAssigned && index < activeIndex {
                nextActive = keptTabs.count
            }
            keptTabs.append(SavedWorkspaceTab(id: tab.id, root: root, focusedPane: focused, isMaximized: maximized))
        }

        guard !keptTabs.isEmpty else { return nil }
        return WorkspaceSession(tabs: keptTabs, activeIndex: min(max(0, nextActive), keptTabs.count - 1))
    }

    public var workspaceLayout: WorkspaceLayout? {
        let builtTabs = tabs.map { tab in
            WorkspaceTab(
                id: tab.id,
                layout: PaneLayout(root: tab.root.paneNode),
                focusedPane: tab.focusedPane,
                isMaximized: tab.isMaximized
            )
        }
        return WorkspaceLayout(tabs: builtTabs, activeIndex: activeIndex)
    }

    public var paneTargets: [UUID: SavedPaneTarget] {
        var out: [UUID: SavedPaneTarget] = [:]
        for tab in tabs {
            for (id, target) in tab.root.paneEntries {
                out[id] = target
            }
        }
        return out
    }

    private static func buildNode(
        _ node: PaneNode,
        target: (UUID) -> SavedPaneTarget?,
        seenPanes: inout Set<UUID>
    ) -> SavedPaneNode? {
        switch node {
        case let .pane(id):
            guard let resolved = target(id), seenPanes.insert(id).inserted else { return nil }
            return .pane(id: id, target: resolved)
        case let .split(axis, shares):
            var flat: [SavedPaneShare] = []
            for share in shares {
                guard let child = buildNode(share.node, target: target, seenPanes: &seenPanes) else { continue }
                let weight = share.fraction.isFinite && share.fraction > 0 ? Double(share.fraction) : 1
                appendNormalized(child, weight: weight, axis: axis, to: &flat)
            }
            return finalizeSplit(axis: axis, shares: flat)
        }
    }

    private static func resolveNode(
        _ node: SavedPaneNode,
        validate: (SavedPaneTarget) -> SavedPaneTarget?,
        seenPanes: inout Set<UUID>
    ) -> SavedPaneNode? {
        switch node {
        case let .pane(id, target):
            guard let resolved = validate(target), seenPanes.insert(id).inserted else { return nil }
            return .pane(id: id, target: resolved)
        case let .split(axis, shares):
            var flat: [SavedPaneShare] = []
            for share in shares {
                guard let child = resolveNode(share.node, validate: validate, seenPanes: &seenPanes) else { continue }
                let weight = share.fraction.isFinite && share.fraction > 0 ? share.fraction : 1
                appendNormalized(child, weight: weight, axis: axis, to: &flat)
            }
            return finalizeSplit(axis: axis, shares: flat)
        }
    }

    private static func appendNormalized(
        _ child: SavedPaneNode,
        weight: Double,
        axis: PaneAxis,
        to flat: inout [SavedPaneShare]
    ) {
        if case let .split(childAxis, childShares) = child, childAxis == axis {
            for nested in childShares {
                flat.append(SavedPaneShare(node: nested.node, fraction: nested.fraction * weight))
            }
        } else {
            flat.append(SavedPaneShare(node: child, fraction: weight))
        }
    }

    private static func finalizeSplit(axis: PaneAxis, shares: [SavedPaneShare]) -> SavedPaneNode? {
        if shares.isEmpty { return nil }
        if shares.count == 1 { return shares[0].node }
        let total = shares.reduce(0) { $0 + $1.fraction }
        guard total > 0 else {
            let even = 1.0 / Double(shares.count)
            return .split(axis, shares.map { SavedPaneShare(node: $0.node, fraction: even) })
        }
        return .split(axis, shares.map { SavedPaneShare(node: $0.node, fraction: $0.fraction / total) })
    }
}

private struct WorkspaceSessionsPayload: Codable {
    var sessions: [String: WorkspaceSession]
}

@MainActor
public final class WorkspaceSessionStore {
    public static let shared = WorkspaceSessionStore(defaults: AppDefaults.store)

    private let defaults: UserDefaults
    private let storageKey: String

    public init(defaults: UserDefaults = .standard, storageKey: String = "pith.workspaceSessions.v1") {
        self.defaults = defaults
        self.storageKey = storageKey
    }

    public func load(forTreePath path: String) -> WorkspaceSession? {
        let key = TreeStore.normalizePath(path)
        return readAll()[key]
    }

    public func save(_ session: WorkspaceSession?, forTreePath path: String) {
        let key = TreeStore.normalizePath(path)
        var all = readAll()
        if let session {
            all[key] = session
        } else {
            all.removeValue(forKey: key)
        }
        writeAll(all)
    }

    public func remove(forTreePath path: String) {
        let key = TreeStore.normalizePath(path)
        var all = readAll()
        guard all.removeValue(forKey: key) != nil else { return }
        writeAll(all)
    }

    private func readAll() -> [String: WorkspaceSession] {
        guard let data = defaults.data(forKey: storageKey),
              let payload = try? JSONDecoder().decode(WorkspaceSessionsPayload.self, from: data) else {
            return [:]
        }
        return payload.sessions
    }

    private func writeAll(_ sessions: [String: WorkspaceSession]) {
        if let data = try? JSONEncoder().encode(WorkspaceSessionsPayload(sessions: sessions)) {
            defaults.set(data, forKey: storageKey)
        }
    }
}
