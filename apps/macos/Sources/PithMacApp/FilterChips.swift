import PithMacCore
import SwiftUI

struct FilterChip: View {
    static let underline: CGFloat = 1.5

    let title: String
    let count: Int?
    let isSelected: Bool
    let namespace: Namespace.ID
    let selectionId: String
    let action: () -> Void
    @State private var isHovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Text(title)
                    .font(Typography.ui(TypeScale.meta, isSelected ? .medium : .regular))
                    .foregroundColor(isSelected || isHovered ? Theme.textStrong : Theme.textSecondary)
                if let count {
                    Text("\(count)")
                        .font(Typography.ui(TypeScale.label).monospacedDigit())
                        .foregroundColor(Theme.textTertiary)
                        .contentTransition(reduceMotion ? .identity : .numericText())
                }
            }
            .fixedSize()
            .frame(height: 24)
            .overlay(alignment: .bottom) {
                if isSelected {
                    Capsule()
                        .fill(Theme.textTertiary)
                        .frame(height: Self.underline)
                        .matchedGeometryEffect(id: selectionId, in: namespace)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .cursor(.pointingHand)
        .animation(Motion.hover, value: isHovered)
        .onHover { isHovered = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

struct ChipRow<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 18) {
                content()
            }
        }
        .mask(
            HStack(spacing: 0) {
                Rectangle()
                LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                    .frame(width: 24)
            }
        )
    }
}
