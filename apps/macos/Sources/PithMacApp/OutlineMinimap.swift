import PithMacCore
import SwiftUI

struct OutlineMinimapItem: Equatable, Identifiable {
    let id: String
    let level: UInt8
    let title: String
}

struct OutlineMinimap: View {
    let items: [OutlineMinimapItem]
    let activeIndex: Int
    @Binding var isPinnedOpen: Bool
    let onSelect: (Int) -> Void

    @State private var isHovered = false
    @State private var hoveredRow: Int?

    private static let railWidth: CGFloat = 192
    private static let collapsedWidth: CGFloat = 24
    private static let verticalPadding: CGFloat = 8

    private var minimumLevel: UInt8 {
        items.map(\.level).min() ?? 1
    }

    private var showsRail: Bool {
        isHovered || isPinnedOpen
    }

    private var indents: [Int] {
        let minLevel = minimumLevel
        return items.map { MarkdownOutline.indentLevel(for: $0.level, minimumLevel: minLevel) }
    }

    private func fit(height: CGFloat) -> OutlineFit {
        MarkdownOutline.fit(
            indents: indents,
            active: activeIndex,
            height: height - 2 * Self.verticalPadding,
            rows: showsRail ? MarkdownOutline.railRows : MarkdownOutline.tickRows,
            minimumScale: showsRail ? 1 : MarkdownOutline.minimumTickScale
        )
    }

    var body: some View {
        GeometryReader { proxy in
            rail(fit: fit(height: proxy.size.height - 2 * EditorLayout.contentTop))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
    }

    private func rail(fit: OutlineFit) -> some View {
        let rows = showsRail ? MarkdownOutline.railRows : MarkdownOutline.tickRows
        let indents = self.indents
        let visibleIndents = fit.indices.map { indents[$0] }
        let height = rows.height(of: visibleIndents) * fit.scale + 2 * Self.verticalPadding
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(fit.indices.enumerated()), id: \.element) { position, index in
                let item = items[index]
                let indent = indents[index]
                let isActive = index == activeIndex
                let isRowHovered = hoveredRow == index
                Button {
                    onSelect(index)
                } label: {
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(isActive ? Theme.accent : Theme.textTertiary)
                            .opacity(showsRail ? (isActive ? 1 : 0) : (isActive ? 0.85 : 0.22))
                            .frame(
                                width: showsRail ? 2 : MarkdownOutline.tickWidth(indent: indent, isActive: isActive),
                                height: showsRail ? (isActive ? 12 : 1.5) : 1.5
                            )

                        Text(item.title)
                            .font(Typography.ui(indent == 0 ? TypeScale.meta : TypeScale.label, isActive ? .medium : .regular))
                            .foregroundColor(
                                isActive
                                    ? Theme.textStrong
                                    : (isRowHovered ? Theme.textPrimary : (indent == 0 ? Theme.textSecondary : Theme.textTertiary))
                            )
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .frame(width: Self.railWidth - 20, alignment: .leading)
                            .padding(.leading, 12 + CGFloat(indent) * 10)
                            .mask(alignment: .leading) {
                                Rectangle()
                                    .frame(width: showsRail ? Self.railWidth : 0)
                            }
                            .opacity(showsRail ? 1 : 0)
                            .allowsHitTesting(showsRail)
                    }
                    .frame(
                        width: showsRail ? Self.railWidth - 8 : Self.collapsedWidth - 8,
                        height: rows.row(indent: indent) * fit.scale,
                        alignment: .leading
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .cursor(.pointingHand)
                .padding(.top, rows.gap(indent: indent, isFirst: position == 0) * fit.scale)
                .onHover { inside in
                    if inside, showsRail {
                        hoveredRow = index
                    } else if hoveredRow == index {
                        hoveredRow = nil
                    }
                }
            }
        }
        .overlay(alignment: .leading) {
            Rectangle()
                .fill(Theme.divider)
                .frame(width: 1)
                .padding(.leading, 0.5)
                .opacity(showsRail ? 1 : 0)
        }
        .padding(.vertical, Self.verticalPadding)
        .padding(.horizontal, 4)
        .frame(width: showsRail ? Self.railWidth : Self.collapsedWidth, height: height, alignment: .topLeading)
        .clipped()
        .contentShape(Rectangle())
        .animation(Motion.drawer, value: showsRail)
        .animation(Motion.fast, value: activeIndex)
        .onHover { inside in
            isHovered = inside
            if !inside {
                hoveredRow = nil
            }
        }
        .keyScope(.screen, whileEditingText: true, isActive: isPinnedOpen) { stroke in
            guard isPinnedOpen, case (.escape, []) = (stroke.key, stroke.modifiers) else { return false }
            isPinnedOpen = false
            return true
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Table of contents")
    }
}
