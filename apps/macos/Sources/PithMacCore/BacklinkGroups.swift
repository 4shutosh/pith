import PithCore

public struct BacklinkGroup: Equatable {
    public let pageId: String
    public let pageTitle: String
    public let backlinks: [FfiBacklink]
}

public struct UnlinkedRefGroup: Equatable {
    public let pageId: String
    public let pageTitle: String
    public let refs: [FfiUnlinkedRef]
}

public enum LinkedReferenceEntry: Equatable, Identifiable {
    case pageHeader(pageId: String, title: String, isJournal: Bool, isFirst: Bool)
    case ancestors(itemId: String, pageId: String, crumbs: [FfiCrumb], topGap: Bool)
    case block(row: FfiFlatBlockRow, pageId: String, itemId: String, isItemRoot: Bool, topGap: Bool)

    public var id: String {
        switch self {
        case let .pageHeader(pageId, _, _, _):
            return "page:\(pageId)"
        case let .ancestors(itemId, _, _, _):
            return "crumbs:\(itemId)"
        case let .block(row, _, itemId, _, _):
            return "row:\(itemId):\(row.id)"
        }
    }
}

public enum BacklinkGroups {
    public static func group(_ backlinks: [FfiBacklink]) -> [BacklinkGroup] {
        var order: [String] = []
        var byPage: [String: [FfiBacklink]] = [:]
        for backlink in backlinks {
            if byPage[backlink.pageId] == nil {
                order.append(backlink.pageId)
            }
            byPage[backlink.pageId, default: []].append(backlink)
        }
        return order.compactMap { pageId in
            guard let items = byPage[pageId], let first = items.first else { return nil }
            return BacklinkGroup(pageId: pageId, pageTitle: first.pageTitle, backlinks: items)
        }
    }

    public static func flatten(_ groups: [FfiLinkedReferenceGroup]) -> [LinkedReferenceEntry] {
        var out: [LinkedReferenceEntry] = []
        for (groupIndex, group) in groups.enumerated() {
            out.append(.pageHeader(
                pageId: group.pageId,
                title: group.pageTitle,
                isJournal: group.journalDay != nil,
                isFirst: groupIndex == 0
            ))
            for (itemIndex, item) in group.items.enumerated() {
                let needsSeparator = itemIndex > 0
                if !item.ancestors.isEmpty {
                    out.append(.ancestors(
                        itemId: item.blockId,
                        pageId: group.pageId,
                        crumbs: item.ancestors,
                        topGap: needsSeparator
                    ))
                }
                for (rowIndex, row) in item.rows.enumerated() {
                    let isRoot = rowIndex == 0
                    out.append(.block(
                        row: row,
                        pageId: group.pageId,
                        itemId: item.blockId,
                        isItemRoot: isRoot,
                        topGap: isRoot && needsSeparator && item.ancestors.isEmpty
                    ))
                }
            }
        }
        return out
    }

    public static func groupUnlinked(_ refs: [FfiUnlinkedRef]) -> [UnlinkedRefGroup] {
        var order: [String] = []
        var byPage: [String: [FfiUnlinkedRef]] = [:]
        for ref in refs {
            if byPage[ref.pageId] == nil {
                order.append(ref.pageId)
            }
            byPage[ref.pageId, default: []].append(ref)
        }
        return order.compactMap { pageId in
            guard let items = byPage[pageId], let first = items.first else { return nil }
            return UnlinkedRefGroup(pageId: pageId, pageTitle: first.pageTitle, refs: items)
        }
    }
}
