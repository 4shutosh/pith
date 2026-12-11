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
    private static let maxHeight: CGFloat = 380

    private var minimumLevel: UInt8 {
        items.map(\.level).min() ?? 1
    }

    private var showsRail: Bool {
        isHovered || isPinnedOpen
    }

    private func rowHeight(indent: Int) -> CGFloat {
        if showsRail {
            return indent == 0 ? 23 : 20
        }
        return indent == 0 ? 11 : 9
    }

    private func topGap(index: Int, indent: Int) -> CGFloat {
        guard index > 0 else { return 0 }
        if showsRail {
            return indent == 0 ? 10 : 2
        }
        return indent == 0 ? 7 : 1
    }

    private var targetHeight: CGFloat {
        let minLevel = minimumLevel
        var total: CGFloat = 16
        for (index, item) in items.enumerated() {
            let indent = MarkdownOutline.indentLevel(for: item.level, minimumLevel: minLevel)
            total += rowHeight(indent: indent) + topGap(index: index, indent: indent)
        }
        return min(total, Self.maxHeight)
    }

    var body: some View {
        let minLevel = minimumLevel
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    let indent = MarkdownOutline.indentLevel(for: item.level, minimumLevel: minLevel)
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
                            height: rowHeight(indent: indent),
                            alignment: .leading
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .cursor(.pointingHand)
                    .padding(.top, topGap(index: index, indent: indent))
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
            .padding(.vertical, 8)
            .padding(.horizontal, 4)
        }
        .frame(width: showsRail ? Self.railWidth : Self.collapsedWidth, height: targetHeight, alignment: .leading)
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
