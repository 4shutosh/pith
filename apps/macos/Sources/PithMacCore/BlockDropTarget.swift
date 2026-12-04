import CoreGraphics
import Foundation
import PithCore

public struct DropRowGeometry: Equatable {
    public let id: String
    public let pageId: String
    public let parentId: String?
    public let depth: UInt32
    public let hasChildren: Bool
    public let collapsed: Bool
    public let minY: CGFloat
    public let maxY: CGFloat

    public init(
        id: String,
        pageId: String,
        parentId: String?,
        depth: UInt32,
        hasChildren: Bool,
        collapsed: Bool,
        minY: CGFloat,
        maxY: CGFloat
    ) {
        self.id = id
        self.pageId = pageId
        self.parentId = parentId
        self.depth = depth
        self.hasChildren = hasChildren
        self.collapsed = collapsed
        self.minY = minY
        self.maxY = maxY
    }

    public var midY: CGFloat {
        (minY + maxY) / 2
    }
}

public enum DropIndicatorEdge: Equatable {
    case top
    case bottom
}

public struct DropTarget: Equatable {
    public let targetId: String
    public let placement: FfiDropPlacement
    public let indicatorRowId: String
    public let indicatorEdge: DropIndicatorEdge
    public let indicatorDepth: UInt32
    public let indicatorY: CGFloat

    public init(
        targetId: String,
        placement: FfiDropPlacement,
        indicatorRowId: String,
        indicatorEdge: DropIndicatorEdge,
        indicatorDepth: UInt32,
        indicatorY: CGFloat
    ) {
        self.targetId = targetId
        self.placement = placement
        self.indicatorRowId = indicatorRowId
        self.indicatorEdge = indicatorEdge
        self.indicatorDepth = indicatorDepth
        self.indicatorY = indicatorY
    }
}

public struct DropTreeRow: Equatable {
    public let id: String
    public let pageId: String
    public let parentId: String?
    public let depth: UInt32
    public let collapsed: Bool

    public init(id: String, pageId: String, parentId: String?, depth: UInt32, collapsed: Bool) {
        self.id = id
        self.pageId = pageId
        self.parentId = parentId
        self.depth = depth
        self.collapsed = collapsed
    }

    public init(_ row: FfiFlatBlockRow) {
        self.id = row.id
        self.pageId = row.pageId
        self.parentId = row.parentId
        self.depth = row.depth
        self.collapsed = row.collapsed
    }

    public init(_ row: DropRowGeometry) {
        self.id = row.id
        self.pageId = row.pageId
        self.parentId = row.parentId
        self.depth = row.depth
        self.collapsed = row.collapsed
    }
}

public enum BlockDropResolver {
    public static func resolve(
        pointerY: CGFloat,
        pointerX: CGFloat,
        rows: [DropRowGeometry],
        draggedIds: Set<String>,
        contentLeadingX: CGFloat,
        indentStep: CGFloat,
        compactIndent: Bool,
        allRows: [DropTreeRow]? = nil,
        zoomedRootId: String? = nil
    ) -> DropTarget? {
        guard !rows.isEmpty, !draggedIds.isEmpty else { return nil }

        let tree = allRows ?? rows.map(DropTreeRow.init)
        let excluded = subtreeIds(of: draggedIds, in: tree)
        let idx = rowIndex(at: pointerY, in: rows)
        let row = rows[idx]
        let treeIdx = tree.firstIndex(where: { $0.id == row.id })

        let candidate: DropTarget
        if pointerY < row.midY {
            candidate = DropTarget(
                targetId: row.id,
                placement: .before,
                indicatorRowId: row.id,
                indicatorEdge: .top,
                indicatorDepth: row.depth,
                indicatorY: row.minY
            )
        } else if row.hasChildren && !row.collapsed {
            candidate = DropTarget(
                targetId: row.id,
                placement: .inside,
                indicatorRowId: row.id,
                indicatorEdge: .bottom,
                indicatorDepth: row.depth + 1,
                indicatorY: row.maxY
            )
        } else {
            let visualDepth = compactIndent ? min(row.depth, 5) : row.depth
            let rowBulletX = contentLeadingX + CGFloat(visualDepth) * indentStep
            if pointerX >= rowBulletX + indentStep {
                candidate = DropTarget(
                    targetId: row.id,
                    placement: .inside,
                    indicatorRowId: row.id,
                    indicatorEdge: .bottom,
                    indicatorDepth: row.depth + 1,
                    indicatorY: row.maxY
                )
            } else {
                let nextSamePageDepth: UInt32
                if let treeIdx, treeIdx + 1 < tree.count, tree[treeIdx + 1].pageId == row.pageId {
                    nextSamePageDepth = tree[treeIdx + 1].depth
                } else {
                    nextSamePageDepth = 0
                }
                let minDepth: UInt32 = zoomedRootId != nil ? 1 : 0
                let desiredDepth: UInt32 = pointerX <= contentLeadingX
                    ? minDepth
                    : UInt32(max(Int(minDepth), Int(((pointerX - contentLeadingX) / indentStep).rounded(.down))))
                let targetDepth = min(row.depth, max(minDepth, max(nextSamePageDepth, desiredDepth)))
                let targetRow = treeIdx.map { ancestor(of: $0, atDepth: targetDepth, in: tree) } ?? DropTreeRow(row)
                candidate = DropTarget(
                    targetId: targetRow.id,
                    placement: .after,
                    indicatorRowId: row.id,
                    indicatorEdge: .bottom,
                    indicatorDepth: targetRow.depth,
                    indicatorY: row.maxY
                )
            }
        }

        if let zoomedRootId, candidate.targetId == zoomedRootId, candidate.placement != .inside {
            return nil
        }
        if excluded.contains(candidate.targetId) {
            return nil
        }
        if isNoOp(candidate: candidate, in: tree, draggedIds: draggedIds, excluded: excluded) {
            return nil
        }
        return candidate
    }

    private static func subtreeIds(of roots: Set<String>, in rows: [DropTreeRow]) -> Set<String> {
        var included = roots
        for row in rows where row.parentId.map(included.contains) == true {
            included.insert(row.id)
        }
        return included
    }

    private static func rowIndex(at pointerY: CGFloat, in rows: [DropRowGeometry]) -> Int {
        if pointerY <= rows[0].minY {
            return 0
        }
        if pointerY >= rows[rows.count - 1].maxY {
            return rows.count - 1
        }
        for (index, row) in rows.enumerated() where pointerY < row.maxY {
            return index
        }
        return rows.count - 1
    }

    private static func ancestor(of index: Int, atDepth depth: UInt32, in rows: [DropTreeRow]) -> DropTreeRow {
        let start = rows[index]
        guard depth < start.depth else { return start }
        for i in stride(from: index - 1, through: 0, by: -1) {
            let candidate = rows[i]
            if candidate.pageId != start.pageId {
                break
            }
            if candidate.depth == depth {
                return candidate
            }
        }
        return start
    }

    private static func isNoOp(
        candidate: DropTarget,
        in rows: [DropTreeRow],
        draggedIds: Set<String>,
        excluded: Set<String>
    ) -> Bool {
        guard let targetIdx = rows.firstIndex(where: { $0.id == candidate.targetId }) else {
            return false
        }
        let target = rows[targetIdx]
        let draggedRoots = rows.filter { row in
            draggedIds.contains(row.id) && !(row.parentId.map(excluded.contains) ?? false)
        }
        guard !draggedRoots.isEmpty else { return true }

        switch candidate.placement {
        case .before:
            let siblings = rows.filter { $0.pageId == target.pageId && $0.parentId == target.parentId }
            guard let pos = siblings.firstIndex(where: { $0.id == target.id }), pos >= draggedRoots.count else {
                return false
            }
            return zip(siblings[(pos - draggedRoots.count)..<pos], draggedRoots).allSatisfy { $0.id == $1.id }
        case .after:
            let siblings = rows.filter { $0.pageId == target.pageId && $0.parentId == target.parentId }
            guard let pos = siblings.firstIndex(where: { $0.id == target.id }),
                  pos + 1 + draggedRoots.count <= siblings.count else {
                return false
            }
            return zip(siblings[(pos + 1)..<(pos + 1 + draggedRoots.count)], draggedRoots).allSatisfy { $0.id == $1.id }
        case .inside:
            guard !target.collapsed else { return false }
            let children = rows.filter { $0.pageId == target.pageId && $0.parentId == target.id }
            guard children.count >= draggedRoots.count else { return false }
            return zip(children[..<draggedRoots.count], draggedRoots).allSatisfy { $0.id == $1.id }
        }
    }
}

@MainActor
public final class BlockDragState: ObservableObject {
    @Published public var draggedIds: Set<String> = []
    @Published public var dropTarget: DropTarget?
    @Published public var pointerInContainer: CGPoint = .zero
    @Published public var previewTitle: String = ""
    @Published public var draggedCount: Int = 0

    public init() {}

    public var isDragging: Bool {
        !draggedIds.isEmpty
    }

    public func begin(ids: [String], previewTitle: String, at point: CGPoint) {
        draggedIds = Set(ids)
        draggedCount = ids.count
        self.previewTitle = previewTitle
        pointerInContainer = point
        dropTarget = nil
    }

    public func update(target: DropTarget?, at point: CGPoint) {
        if dropTarget != target {
            dropTarget = target
        }
        pointerInContainer = point
    }

    public func reset() {
        draggedIds = []
        dropTarget = nil
        pointerInContainer = .zero
        previewTitle = ""
        draggedCount = 0
    }
}
