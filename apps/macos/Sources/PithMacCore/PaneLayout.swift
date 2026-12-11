import CoreGraphics
import Foundation

public enum PaneAxis: String, Codable, Equatable {
    case columns
    case rows
}

public enum PaneDirection: CaseIterable, Equatable {
    case left
    case right
    case up
    case down

    public var axis: PaneAxis {
        switch self {
        case .left, .right: return .columns
        case .up, .down: return .rows
        }
    }

    public var isForward: Bool {
        self == .right || self == .down
    }
}

public struct PaneShare: Equatable {
    public var node: PaneNode
    public var fraction: CGFloat

    public init(_ node: PaneNode, _ fraction: CGFloat) {
        self.node = node
        self.fraction = fraction
    }
}

public indirect enum PaneNode: Equatable {
    case pane(UUID)
    case split(PaneAxis, [PaneShare])
}

public enum TabStripLayout {
    public static let minimumTabWidth: CGFloat = 48
    public static let standardTabWidth: CGFloat = 172
    public static let closeSlotThreshold: CGFloat = 104

    public static func scrolls(tabCount: Int, width: CGFloat, spacing: CGFloat, reserved: CGFloat) -> Bool {
        let count = CGFloat(max(0, tabCount))
        return count * minimumTabWidth + max(0, count - 1) * spacing + reserved > width
    }

    public static func tabWidth(
        tabCount: Int,
        width: CGFloat,
        spacing: CGFloat,
        reserved: CGFloat,
        lockedWidth: CGFloat? = nil
    ) -> CGFloat {
        guard tabCount > 0 else { return standardTabWidth }
        let count = CGFloat(tabCount)
        let available = max(0, width - reserved - max(0, count - 1) * spacing)
        let natural = min(standardTabWidth, max(minimumTabWidth, floor(available / count)))
        if let lockedWidth {
            return min(natural, max(minimumTabWidth, lockedWidth))
        }
        return natural
    }
}

public enum PaneDropZone {
    public static func direction(at point: CGPoint, in rect: CGRect) -> PaneDirection? {
        guard rect.contains(point), rect.width > 0, rect.height > 0 else { return nil }
        let x = (point.x - rect.minX) / rect.width
        let y = (point.y - rect.minY) / rect.height
        if x < 1.0 / 3 { return .left }
        if x > 2.0 / 3 { return .right }
        return y < 0.5 ? .up : .down
    }

    public static func rect(for direction: PaneDirection, in rect: CGRect) -> CGRect {
        switch direction {
        case .left: return CGRect(x: rect.minX, y: rect.minY, width: rect.width / 2, height: rect.height)
        case .right: return CGRect(x: rect.midX, y: rect.minY, width: rect.width / 2, height: rect.height)
        case .up: return CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height / 2)
        case .down: return CGRect(x: rect.minX, y: rect.midY, width: rect.width, height: rect.height / 2)
        }
    }
}

public enum PaneSplitSharing: Sendable {
    case evenly
    case halvingTarget
}

public struct PaneFrame: Equatable {
    public let id: UUID
    public let rect: CGRect

    public init(id: UUID, rect: CGRect) {
        self.id = id
        self.rect = rect
    }
}

public struct PaneDivider: Equatable, Identifiable {
    public let path: [Int]
    public let index: Int
    public let axis: PaneAxis
    public let splitRect: CGRect
    public let position: CGFloat

    public var id: String {
        (path + [index]).map(String.init).joined(separator: ".")
    }

    public var line: CGRect {
        switch axis {
        case .columns: return CGRect(x: position, y: splitRect.minY, width: 0, height: splitRect.height)
        case .rows: return CGRect(x: splitRect.minX, y: position, width: splitRect.width, height: 0)
        }
    }
}

public struct PaneLayout: Equatable {
    public static let maximumColumns = 4
    public static let maximumRows = 4
    public static let minimumPaneSize = CGSize(width: 280, height: 200)

    public private(set) var root: PaneNode

    public init(root: PaneNode) {
        self.root = Self.normalized(root)
    }

    public init(pane: UUID) {
        self.root = .pane(pane)
    }

    public var paneIds: [UUID] {
        Self.leaves(root)
    }

    public var columns: Int {
        Self.extent(root, along: .columns)
    }

    public var rows: Int {
        Self.extent(root, along: .rows)
    }

    public func contains(_ id: UUID) -> Bool {
        paneIds.contains(id)
    }

    public func splitting(
        _ id: UUID,
        toward direction: PaneDirection,
        adding newId: UUID,
        sharing: PaneSplitSharing = .evenly
    ) -> PaneLayout? {
        guard contains(id), !contains(newId) else { return nil }
        let next = PaneLayout(root: Self.split(root, id, direction, newId, sharing))
        guard next.columns <= Self.maximumColumns, next.rows <= Self.maximumRows else { return nil }
        return next
    }

    public func docking(_ other: PaneLayout, toward direction: PaneDirection) -> PaneLayout? {
        guard Set(paneIds).isDisjoint(with: other.paneIds) else { return nil }
        let pair = direction.isForward
            ? [PaneShare(root, 0.5), PaneShare(other.root, 0.5)]
            : [PaneShare(other.root, 0.5), PaneShare(root, 0.5)]
        let next = PaneLayout(root: .split(direction.axis, pair))
        guard next.columns <= Self.maximumColumns, next.rows <= Self.maximumRows else { return nil }
        return next
    }

    public func replacing(_ id: UUID, with other: PaneLayout) -> PaneLayout? {
        guard contains(id), Set(paneIds).isDisjoint(with: other.paneIds) else { return nil }
        let next = PaneLayout(root: Self.replace(root, id, other.root))
        guard next.columns <= Self.maximumColumns, next.rows <= Self.maximumRows else { return nil }
        return next
    }

    private static func replace(_ node: PaneNode, _ id: UUID, _ other: PaneNode) -> PaneNode {
        switch node {
        case let .pane(existing):
            return existing == id ? other : node
        case let .split(axis, shares):
            return .split(axis, shares.map { PaneShare(replace($0.node, id, other), $0.fraction) })
        }
    }

    public func closing(_ id: UUID) -> PaneLayout? {
        guard contains(id), paneIds.count > 1, let remaining = Self.removing(id, from: root) else { return nil }
        return PaneLayout(root: remaining)
    }

    public func frames(in rect: CGRect) -> [PaneFrame] {
        var out: [PaneFrame] = []
        Self.walk(root, rect, path: []) { node, nodeRect, _ in
            if case let .pane(id) = node {
                out.append(PaneFrame(id: id, rect: nodeRect))
            }
        }
        return out
    }

    public func frame(of id: UUID, in rect: CGRect) -> CGRect? {
        frames(in: rect).first { $0.id == id }?.rect
    }

    public func dividers(in rect: CGRect) -> [PaneDivider] {
        var out: [PaneDivider] = []
        Self.walk(root, rect, path: []) { node, nodeRect, path in
            guard case let .split(axis, shares) = node else { return }
            var edge: CGFloat = axis == .columns ? nodeRect.minX : nodeRect.minY
            let length = axis == .columns ? nodeRect.width : nodeRect.height
            for index in 0..<(shares.count - 1) {
                edge += shares[index].fraction * length
                out.append(PaneDivider(path: path, index: index, axis: axis, splitRect: nodeRect, position: edge))
            }
        }
        return out
    }

    public func fits(in size: CGSize, minimumPane: CGSize = PaneLayout.minimumPaneSize) -> Bool {
        frames(in: CGRect(origin: .zero, size: size)).allSatisfy {
            $0.rect.width >= minimumPane.width - 0.5 && $0.rect.height >= minimumPane.height - 0.5
        }
    }

    public func neighbor(of id: UUID, toward direction: PaneDirection) -> UUID? {
        let unit = CGRect(x: 0, y: 0, width: 1, height: 1)
        let all = frames(in: unit)
        guard let current = all.first(where: { $0.id == id })?.rect else { return nil }
        let tolerance: CGFloat = 0.0001
        var best: (id: UUID, overlap: CGFloat, start: CGFloat)?
        for candidate in all where candidate.id != id {
            let other = candidate.rect
            let touches: Bool
            let overlap: CGFloat
            let start: CGFloat
            switch direction {
            case .right:
                touches = abs(other.minX - current.maxX) < tolerance
                overlap = min(other.maxY, current.maxY) - max(other.minY, current.minY)
                start = other.minY
            case .left:
                touches = abs(other.maxX - current.minX) < tolerance
                overlap = min(other.maxY, current.maxY) - max(other.minY, current.minY)
                start = other.minY
            case .down:
                touches = abs(other.minY - current.maxY) < tolerance
                overlap = min(other.maxX, current.maxX) - max(other.minX, current.minX)
                start = other.minX
            case .up:
                touches = abs(other.maxY - current.minY) < tolerance
                overlap = min(other.maxX, current.maxX) - max(other.minX, current.minX)
                start = other.minX
            }
            guard touches, overlap > tolerance else { continue }
            if let held = best {
                let wider = overlap > held.overlap + tolerance
                let tied = abs(overlap - held.overlap) <= tolerance
                if wider || (tied && start < held.start) {
                    best = (candidate.id, overlap, start)
                }
            } else {
                best = (candidate.id, overlap, start)
            }
        }
        return best?.id
    }

    public func movingDivider(
        _ divider: PaneDivider,
        to position: CGFloat,
        minimumPane: CGSize = PaneLayout.minimumPaneSize
    ) -> PaneLayout {
        var next = self
        next.root = Self.updating(root, at: divider.path[...]) { node in
            guard case .split(let axis, var shares) = node, divider.index + 1 < shares.count else { return node }
            let origin = axis == .columns ? divider.splitRect.minX : divider.splitRect.minY
            let length = axis == .columns ? divider.splitRect.width : divider.splitRect.height
            guard length > 0 else { return node }
            let before = shares[..<divider.index].reduce(0) { $0 + $1.fraction }
            let pair = shares[divider.index].fraction + shares[divider.index + 1].fraction
            let leadingFloor = Self.minimumLength(shares[divider.index].node, along: axis, minimumPane) / length
            let trailingFloor = Self.minimumLength(shares[divider.index + 1].node, along: axis, minimumPane) / length
            guard leadingFloor + trailingFloor <= pair else { return node }
            let wanted = (position - origin) / length - before
            let leading = min(pair - trailingFloor, max(leadingFloor, wanted))
            shares[divider.index].fraction = leading
            shares[divider.index + 1].fraction = pair - leading
            return .split(axis, shares)
        }
        return next
    }

    public func equalizing(_ divider: PaneDivider) -> PaneLayout {
        var next = self
        next.root = Self.updating(root, at: divider.path[...]) { node in
            guard case let .split(axis, shares) = node else { return node }
            let weights = shares.map { CGFloat(Self.extent($0.node, along: axis)) }
            let total = weights.reduce(0, +)
            return .split(axis, zip(shares, weights).map { PaneShare($0.node, $1 / total) })
        }
        return next
    }

    private static func leaves(_ node: PaneNode) -> [UUID] {
        switch node {
        case let .pane(id): return [id]
        case let .split(_, shares): return shares.flatMap { leaves($0.node) }
        }
    }

    private static func extent(_ node: PaneNode, along axis: PaneAxis) -> Int {
        switch node {
        case .pane:
            return 1
        case let .split(splitAxis, shares):
            let parts = shares.map { extent($0.node, along: axis) }
            return splitAxis == axis ? parts.reduce(0, +) : (parts.max() ?? 1)
        }
    }

    private static func minimumLength(_ node: PaneNode, along axis: PaneAxis, _ minimumPane: CGSize) -> CGFloat {
        switch node {
        case .pane:
            return axis == .columns ? minimumPane.width : minimumPane.height
        case let .split(splitAxis, shares):
            let parts = shares.map { share -> CGFloat in
                let needed = minimumLength(share.node, along: axis, minimumPane)
                return splitAxis == axis ? needed / max(share.fraction, .leastNonzeroMagnitude) : needed
            }
            return parts.max() ?? 0
        }
    }

    private static func split(
        _ node: PaneNode,
        _ id: UUID,
        _ direction: PaneDirection,
        _ newId: UUID,
        _ sharing: PaneSplitSharing
    ) -> PaneNode {
        switch node {
        case let .pane(existing):
            guard existing == id else { return node }
            let pair = direction.isForward
                ? [PaneShare(.pane(id), 0.5), PaneShare(.pane(newId), 0.5)]
                : [PaneShare(.pane(newId), 0.5), PaneShare(.pane(id), 0.5)]
            return .split(direction.axis, pair)
        case let .split(axis, shares):
            if axis == direction.axis, let index = shares.firstIndex(where: { $0.node == .pane(id) }) {
                let count = CGFloat(shares.count)
                var next = shares
                var added = 1 / (count + 1)
                switch sharing {
                case .evenly:
                    next = shares.map { PaneShare($0.node, $0.fraction * count / (count + 1)) }
                case .halvingTarget:
                    added = shares[index].fraction / 2
                    next[index] = PaneShare(shares[index].node, added)
                }
                next.insert(PaneShare(.pane(newId), added), at: direction.isForward ? index + 1 : index)
                return .split(axis, next)
            }
            return .split(axis, shares.map { PaneShare(split($0.node, id, direction, newId, sharing), $0.fraction) })
        }
    }

    private static func removing(_ id: UUID, from node: PaneNode) -> PaneNode? {
        switch node {
        case let .pane(existing):
            return existing == id ? nil : node
        case let .split(axis, shares):
            let kept = shares.compactMap { share in
                removing(id, from: share.node).map { PaneShare($0, share.fraction) }
            }
            return kept.isEmpty ? nil : .split(axis, kept)
        }
    }

    private static func normalized(_ node: PaneNode) -> PaneNode {
        guard case let .split(axis, shares) = node else { return node }
        var flat: [PaneShare] = []
        for share in shares {
            let child = normalized(share.node)
            if case let .split(childAxis, childShares) = child, childAxis == axis {
                flat.append(contentsOf: childShares.map { PaneShare($0.node, $0.fraction * share.fraction) })
            } else {
                flat.append(PaneShare(child, share.fraction))
            }
        }
        if flat.count == 1 {
            return flat[0].node
        }
        let total = flat.reduce(0) { $0 + $1.fraction }
        guard total > 0 else { return .split(axis, flat) }
        return .split(axis, flat.map { PaneShare($0.node, $0.fraction / total) })
    }

    private static func walk(_ node: PaneNode, _ rect: CGRect, path: [Int], _ visit: (PaneNode, CGRect, [Int]) -> Void) {
        visit(node, rect, path)
        guard case let .split(axis, shares) = node else { return }
        var offset: CGFloat = 0
        for (index, share) in shares.enumerated() {
            let child: CGRect
            switch axis {
            case .columns:
                child = CGRect(x: rect.minX + offset * rect.width, y: rect.minY, width: share.fraction * rect.width, height: rect.height)
            case .rows:
                child = CGRect(x: rect.minX, y: rect.minY + offset * rect.height, width: rect.width, height: share.fraction * rect.height)
            }
            offset += share.fraction
            walk(share.node, child, path: path + [index], visit)
        }
    }

    private static func updating(_ node: PaneNode, at path: ArraySlice<Int>, _ change: (PaneNode) -> PaneNode) -> PaneNode {
        guard let step = path.first else { return change(node) }
        guard case .split(let axis, var shares) = node, shares.indices.contains(step) else { return node }
        shares[step].node = updating(shares[step].node, at: path.dropFirst(), change)
        return .split(axis, shares)
    }
}

public struct WorkspaceTab: Equatable, Identifiable {
    public let id: UUID
    public var layout: PaneLayout
    public var focusedPane: UUID
    public var isMaximized: Bool

    public init(id: UUID, pane: UUID) {
        self.id = id
        self.layout = PaneLayout(pane: pane)
        self.focusedPane = pane
        self.isMaximized = false
    }

    public init(id: UUID, layout: PaneLayout, focusedPane: UUID, isMaximized: Bool = false) {
        self.id = id
        self.layout = layout
        self.focusedPane = layout.contains(focusedPane) ? focusedPane : layout.paneIds[0]
        self.isMaximized = isMaximized && layout.paneIds.count > 1
    }
}

public enum PaneRefusal: Equatable {
    case gridLimit(PaneAxis)
    case noRoom
}

public struct WorkspaceLayout: Equatable {
    public private(set) var tabs: [WorkspaceTab]
    public private(set) var activeIndex: Int

    public init(tab: UUID, pane: UUID) {
        self.tabs = [WorkspaceTab(id: tab, pane: pane)]
        self.activeIndex = 0
    }

    public init?(tabs: [WorkspaceTab], activeIndex: Int) {
        guard !tabs.isEmpty else { return nil }
        self.tabs = tabs
        self.activeIndex = min(max(0, activeIndex), tabs.count - 1)
    }

    public var activeTab: WorkspaceTab {
        tabs[activeIndex]
    }

    public var focusedPane: UUID {
        activeTab.focusedPane
    }

    public var paneIds: [UUID] {
        tabs.flatMap(\.layout.paneIds)
    }

    public var isSinglePane: Bool {
        tabs.count == 1 && tabs[0].layout.paneIds.count == 1
    }

    public mutating func addTab(id: UUID, pane: UUID) {
        tabs.insert(WorkspaceTab(id: id, pane: pane), at: activeIndex + 1)
        activeIndex += 1
    }

    public mutating func selectTab(at index: Int) {
        guard tabs.indices.contains(index) else { return }
        activeIndex = index
    }

    public mutating func cycleTab(by delta: Int) {
        let count = tabs.count
        activeIndex = ((activeIndex + delta) % count + count) % count
    }

    @discardableResult
    public mutating func closeTab(at index: Int) -> [UUID] {
        guard tabs.count > 1, tabs.indices.contains(index) else { return [] }
        let closed = tabs.remove(at: index).layout.paneIds
        if index < activeIndex || activeIndex == tabs.count {
            activeIndex -= 1
        }
        return closed
    }

    @discardableResult
    public mutating func closeOtherTabs(keeping index: Int) -> [UUID] {
        guard tabs.indices.contains(index), tabs.count > 1 else { return [] }
        let kept = tabs[index]
        let closed = tabs.filter { $0.id != kept.id }.flatMap(\.layout.paneIds)
        tabs = [kept]
        activeIndex = 0
        return closed
    }

    public mutating func moveTab(from source: Int, to destination: Int) {
        guard tabs.indices.contains(source), tabs.indices.contains(destination), source != destination else { return }
        let active = activeTab.id
        tabs.insert(tabs.remove(at: source), at: destination)
        activeIndex = tabs.firstIndex { $0.id == active } ?? 0
    }

    public mutating func dock(tabAt index: Int, toward direction: PaneDirection, in size: CGSize) -> PaneRefusal? {
        guard tabs.indices.contains(index), index != activeIndex else { return nil }
        let source = tabs[index]
        guard let next = activeTab.layout.docking(source.layout, toward: direction) else {
            return .gridLimit(direction.axis)
        }
        guard next.fits(in: size) else { return .noRoom }
        let active = activeTab.id
        tabs[activeIndex].layout = next
        tabs[activeIndex].focusedPane = source.focusedPane
        tabs[activeIndex].isMaximized = false
        tabs.remove(at: index)
        activeIndex = tabs.firstIndex { $0.id == active } ?? 0
        return nil
    }

    public mutating func dock(tabAt index: Int, replacing pane: UUID, in size: CGSize) -> PaneRefusal? {
        guard tabs.indices.contains(index), index != activeIndex, activeTab.layout.contains(pane) else { return nil }
        let source = tabs[index]
        guard let next = activeTab.layout.replacing(pane, with: source.layout) else { return .gridLimit(.columns) }
        guard next.fits(in: size) else { return .noRoom }
        let active = activeTab.id
        tabs[activeIndex].layout = next
        tabs[activeIndex].focusedPane = source.focusedPane
        tabs[activeIndex].isMaximized = false
        tabs.remove(at: index)
        activeIndex = tabs.firstIndex { $0.id == active } ?? 0
        return nil
    }

    @discardableResult
    public mutating func detachPane(_ pane: UUID) -> Bool {
        guard let tabIndex = tabs.firstIndex(where: { $0.layout.contains(pane) }),
              let remaining = tabs[tabIndex].layout.closing(pane) else {
            return false
        }
        tabs[tabIndex].layout = remaining
        if tabs[tabIndex].focusedPane == pane, let fallback = remaining.paneIds.first {
            tabs[tabIndex].focusedPane = fallback
        }
        if remaining.paneIds.count == 1 {
            tabs[tabIndex].isMaximized = false
        }
        let detached = WorkspaceTab(id: UUID(), pane: pane)
        let insertAt = tabIndex + 1
        tabs.insert(detached, at: insertAt)
        activeIndex = insertAt
        return true
    }

    @discardableResult
    public mutating func unsplitTab(at index: Int) -> Bool {
        guard tabs.indices.contains(index) else { return false }
        let panes = tabs[index].layout.paneIds
        guard panes.count > 1 else { return false }
        let focused = tabs[index].focusedPane
        let wasActive = index == activeIndex
        let activeTabId = activeTab.id
        let replacement = panes.map { pane in
            WorkspaceTab(id: pane == focused ? tabs[index].id : UUID(), pane: pane)
        }
        tabs.replaceSubrange(index...index, with: replacement)
        if wasActive {
            let offset = panes.firstIndex(of: focused) ?? 0
            activeIndex = index + offset
        } else {
            activeIndex = tabs.firstIndex { $0.id == activeTabId } ?? 0
        }
        return true
    }

    public mutating func focus(_ pane: UUID) {
        guard let index = tabs.firstIndex(where: { $0.layout.contains(pane) }) else { return }
        activeIndex = index
        tabs[index].focusedPane = pane
    }

    @discardableResult
    public mutating func focus(toward direction: PaneDirection) -> Bool {
        guard !activeTab.isMaximized,
              let next = activeTab.layout.neighbor(of: focusedPane, toward: direction) else { return false }
        tabs[activeIndex].focusedPane = next
        return true
    }

    public mutating func split(
        toward direction: PaneDirection,
        adding newPane: UUID,
        in size: CGSize
    ) -> PaneRefusal? {
        let candidates = [PaneSplitSharing.evenly, .halvingTarget].compactMap {
            activeTab.layout.splitting(focusedPane, toward: direction, adding: newPane, sharing: $0)
        }
        guard !candidates.isEmpty else { return .gridLimit(direction.axis) }
        guard let next = candidates.first(where: { $0.fits(in: size) }) else { return .noRoom }
        tabs[activeIndex].layout = next
        tabs[activeIndex].focusedPane = newPane
        tabs[activeIndex].isMaximized = false
        return nil
    }

    @discardableResult
    public mutating func closeFocusedPane() -> [UUID] {
        let closing = focusedPane
        let layout = activeTab.layout
        guard let next = layout.closing(closing) else {
            return closeTab(at: activeIndex)
        }
        let heir = [PaneDirection.up, .left, .down, .right].lazy
            .compactMap { layout.neighbor(of: closing, toward: $0) }
            .first
        tabs[activeIndex].layout = next
        tabs[activeIndex].focusedPane = heir ?? next.paneIds[0]
        tabs[activeIndex].isMaximized = false
        return [closing]
    }

    public mutating func toggleMaximized() {
        guard activeTab.layout.paneIds.count > 1 else { return }
        tabs[activeIndex].isMaximized.toggle()
    }

    public mutating func moveDivider(_ divider: PaneDivider, to position: CGFloat) {
        tabs[activeIndex].layout = activeTab.layout.movingDivider(divider, to: position)
    }

    public mutating func equalize(_ divider: PaneDivider) {
        tabs[activeIndex].layout = activeTab.layout.equalizing(divider)
    }
}
