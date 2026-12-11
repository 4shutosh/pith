import Foundation

public enum PageActionIcon: Equatable {
    case star(filled: Bool)
    case document
    case outline
    case tag
    case linkedRefs
    case unlinkedRefs
    case tableOfContents
    case collapseAll
    case search
    case rename
    case copyLink
    case export
    case delete
}

public struct PageActionMenuItem: Equatable, Identifiable {
    public let action: AppAction
    public let title: String
    public let icon: PageActionIcon
    public let isEnabled: Bool
    public let isChecked: Bool
    public let badgeCount: Int?
    public let isDestructive: Bool
    public let keepsMenuOpen: Bool

    public var id: AppAction { action }

    public init(
        action: AppAction,
        title: String,
        icon: PageActionIcon,
        isEnabled: Bool,
        isChecked: Bool = false,
        badgeCount: Int? = nil,
        isDestructive: Bool = false,
        keepsMenuOpen: Bool = false
    ) {
        self.action = action
        self.title = title
        self.icon = icon
        self.isEnabled = isEnabled
        self.isChecked = isChecked
        self.badgeCount = badgeCount
        self.isDestructive = isDestructive
        self.keepsMenuOpen = keepsMenuOpen
    }
}

public struct PageActionMenuSection: Equatable, Identifiable {
    public let id: Int
    public let items: [PageActionMenuItem]

    public init(id: Int, items: [PageActionMenuItem]) {
        self.id = id
        self.items = items
    }
}

public enum PageActionMenuBuilder {
    @MainActor
    public static func sections(
        controller: OutlinerController,
        showTableOfContents: Bool = true
    ) -> [PageActionMenuSection] {
        if controller.listScreen?.filePath != nil {
            return [
                PageActionMenuSection(
                    id: 0,
                    items: [
                        PageActionMenuItem(
                            action: .findInPage,
                            title: "Find in File",
                            icon: .search,
                            isEnabled: controller.isAvailable(.findInPage)
                        ),
                    ]
                ),
                PageActionMenuSection(
                    id: 1,
                    items: [
                        PageActionMenuItem(
                            action: .revealFileInFinder,
                            title: "Reveal in Finder",
                            icon: .document,
                            isEnabled: controller.isAvailable(.revealFileInFinder)
                        ),
                        PageActionMenuItem(
                            action: .copyFilePath,
                            title: AppAction.copyFilePath.title,
                            icon: .copyLink,
                            isEnabled: controller.isAvailable(.copyFilePath)
                        ),
                    ]
                ),
                PageActionMenuSection(
                    id: 2,
                    items: [
                        PageActionMenuItem(
                            action: .openMarkdownFile,
                            title: AppAction.openMarkdownFile.title,
                            icon: .export,
                            isEnabled: controller.isAvailable(.openMarkdownFile)
                        ),
                    ]
                ),
            ]
        }

        let page = controller.currentPage
        let isFavorite = page?.favorite ?? false
        let isDocument = page?.documentMode ?? false
        let isTracked = page?.tracked ?? false
        let modeAction: AppAction = isDocument ? .convertToOutline : .convertToDocument

        let linkedCount = controller.linkedReferenceCount
        let unlinkedCount: Int = {
            guard let pageId = controller.selectedPageId else { return 0 }
            return controller.unlinked.refs(for: pageId).count
        }()

        let hasExpandable = controller.rows.contains(where: \.hasChildren)
        let allCollapsed = hasExpandable && !controller.rows.contains { $0.hasChildren && !$0.collapsed }
        let foldAction: AppAction = allCollapsed ? .expandAll : .collapseAll

        let canToggleLinked = controller.isAvailable(.toggleLinkedReferences)
        let canToggleUnlinked = controller.isAvailable(.toggleUnlinkedReferences)
        let canToggleToc = controller.isAvailable(.toggleTableOfContents)
        let showLinked = page?.showLinkedRefs ?? true
        let showUnlinked = page?.showUnlinkedRefs ?? true

        let stateSection = PageActionMenuSection(
            id: 0,
            items: [
                PageActionMenuItem(
                    action: .toggleFavorite,
                    title: isFavorite ? "Remove from Favorites" : "Add to Favorites",
                    icon: .star(filled: isFavorite),
                    isEnabled: controller.isAvailable(.toggleFavorite)
                ),
                PageActionMenuItem(
                    action: modeAction,
                    title: isDocument ? "Convert to Outline" : "Convert to Document",
                    icon: isDocument ? .outline : .document,
                    isEnabled: controller.isAvailable(modeAction)
                ),
                PageActionMenuItem(
                    action: .toggleTrackedTag,
                    title: isTracked ? "Untrack Tag" : "Track as Tag",
                    icon: .tag,
                    isEnabled: controller.isAvailable(.toggleTrackedTag),
                    isChecked: isTracked
                ),
            ]
        )

        let viewSection = PageActionMenuSection(
            id: 1,
            items: [
                PageActionMenuItem(
                    action: .toggleLinkedReferences,
                    title: "Show Linked References",
                    icon: .linkedRefs,
                    isEnabled: canToggleLinked,
                    isChecked: showLinked && canToggleLinked,
                    badgeCount: linkedCount > 0 && canToggleLinked ? linkedCount : nil,
                    keepsMenuOpen: true
                ),
                PageActionMenuItem(
                    action: .toggleUnlinkedReferences,
                    title: "Show Unlinked References",
                    icon: .unlinkedRefs,
                    isEnabled: canToggleUnlinked,
                    isChecked: showUnlinked && canToggleUnlinked,
                    badgeCount: unlinkedCount > 0 && canToggleUnlinked ? unlinkedCount : nil,
                    keepsMenuOpen: true
                ),
                PageActionMenuItem(
                    action: .toggleTableOfContents,
                    title: "Show Table of Contents",
                    icon: .tableOfContents,
                    isEnabled: canToggleToc,
                    isChecked: showTableOfContents && canToggleToc,
                    keepsMenuOpen: true
                ),
                PageActionMenuItem(
                    action: foldAction,
                    title: allCollapsed ? "Expand All Blocks" : "Collapse All Blocks",
                    icon: .collapseAll,
                    isEnabled: controller.isAvailable(foldAction)
                ),
                PageActionMenuItem(
                    action: .findInPage,
                    title: AppAction.findInPage.title,
                    icon: .search,
                    isEnabled: controller.isAvailable(.findInPage)
                ),
            ]
        )

        let pageSection = PageActionMenuSection(
            id: 2,
            items: [
                PageActionMenuItem(
                    action: .renamePage,
                    title: AppAction.renamePage.title,
                    icon: .rename,
                    isEnabled: controller.isAvailable(.renamePage)
                ),
                PageActionMenuItem(
                    action: .copyPageLink,
                    title: AppAction.copyPageLink.title,
                    icon: .copyLink,
                    isEnabled: controller.isAvailable(.copyPageLink)
                ),
                PageActionMenuItem(
                    action: .exportMarkdown,
                    title: AppAction.exportMarkdown.title,
                    icon: .export,
                    isEnabled: controller.isAvailable(.exportMarkdown)
                ),
            ]
        )

        let destructiveSection = PageActionMenuSection(
            id: 3,
            items: [
                PageActionMenuItem(
                    action: .deletePage,
                    title: AppAction.deletePage.title,
                    icon: .delete,
                    isEnabled: controller.isAvailable(.deletePage),
                    isDestructive: true
                ),
            ]
        )

        return [stateSection, viewSection, pageSection, destructiveSection]
    }

    public static func nextHighlight(
        current: AppAction?,
        delta: Int,
        sections: [PageActionMenuSection]
    ) -> AppAction? {
        let enabled = sections.flatMap(\.items).filter(\.isEnabled).map(\.action)
        guard !enabled.isEmpty else { return nil }
        guard let current, let index = enabled.firstIndex(of: current) else {
            return delta >= 0 ? enabled.first : enabled.last
        }
        let next = (index + delta + enabled.count) % enabled.count
        return enabled[next]
    }
}
