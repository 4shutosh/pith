import AppKit
import PithCore
import PithMacCore
import SwiftUI

enum RootSpace {
    static let name = "pithRoot"
}

private final class AnchorBox: @unchecked Sendable {
    weak var view: NSView?

    func rootFrame() -> CGRect {
        guard let view, let window = view.window else { return .zero }
        let inWindow = view.convert(view.bounds, to: nil)
        let rootHeight = window.contentView?.bounds.height ?? window.frame.height
        return CGRect(
            x: inWindow.minX,
            y: rootHeight - inWindow.maxY,
            width: inWindow.width,
            height: inWindow.height
        )
    }
}

private struct AnchorView: NSViewRepresentable {
    let box: AnchorBox

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        box.view = view
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        box.view = nsView
    }
}

struct TaskStatusButton: View {
    let status: TaskStatus
    let progress: Double
    let style: TaskMarkStyle
    let height: CGFloat
    let onOpenMenu: (CGRect) -> Void
    let onToggleDone: () -> Void
    var onZoomIn: (() -> Void)? = nil
    @State private var anchor = AnchorBox()

    var body: some View {
        Button {
            switch TaskMarkClick.resolve(NSEvent.modifierFlags, canZoom: onZoomIn != nil) {
            case .toggleDone: onToggleDone()
            case .zoomIn: onZoomIn?()
            case .openMenu: onOpenMenu(anchor.rootFrame())
            }
        } label: {
            StatusIcon(status: status, progress: progress, style: style)
                .frame(width: 18, height: height)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressButtonStyle(scale: 0.88))
        .cursor(.pointingHand)
        .help(TaskMarkClick.help(canZoom: onZoomIn != nil))
        .accessibilityHint(onZoomIn == nil ? "Option-click to mark done" : "Option-click to mark done, Command-click to zoom in")
        .background(AnchorView(box: anchor).allowsHitTesting(false))
    }
}

struct TaskStatusMenu: View {
    let current: TaskStatus
    let style: TaskMarkStyle
    let onPick: (FfiTaskState?) -> Void
    let onDismiss: () -> Void
    @State private var highlighted: Int

    static let size = CGSize(width: 208, height: 232)

    init(current: TaskStatus, style: TaskMarkStyle, onPick: @escaping (FfiTaskState?) -> Void, onDismiss: @escaping () -> Void) {
        self.current = current
        self.style = style
        self.onPick = onPick
        self.onDismiss = onDismiss
        _highlighted = State(initialValue: TaskStatusOption.initialIndex(current))
    }

    private var options: [TaskStatusOption] {
        TaskStatusOption.all
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text("Set status")
                .font(Typography.ui(TypeScale.label, .medium))
                .tracking(0.3)
                .foregroundColor(Theme.textTertiary)
                .padding(.horizontal, 8)
                .frame(height: 26, alignment: .bottomLeading)
                .padding(.bottom, 2)
            ForEach(Array(options.enumerated()), id: \.offset) { index, option in
                if option.state == nil {
                    Rectangle()
                        .fill(Theme.divider)
                        .frame(height: 1)
                        .padding(.vertical, 4)
                        .padding(.horizontal, 4)
                }
                row(option, index: index)
            }
        }
        .padding(5)
        .frame(width: Self.size.width, height: Self.size.height, alignment: .top)
        .background(Theme.elevated)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.elevatedBorder, lineWidth: 1))
        .shadow(color: Theme.shadow, radius: 18, y: 8)
        .keyScope(.overlay, whileEditingText: true) { handleKey($0) }
    }

    private func row(_ option: TaskStatusOption, index: Int) -> some View {
        let isCurrent = option.state == TaskStatusOption.current(current)
        return Button {
            onPick(option.state)
        } label: {
            HStack(spacing: 10) {
                Group {
                    if let state = option.state {
                        StatusIcon(status: TaskStatus(state), progress: state == .doing ? 0.5 : 0, style: style)
                    } else {
                        ClearIcon()
                            .foregroundColor(Theme.textTertiary)
                    }
                }
                .frame(width: 16, height: 16)
                Text(option.title)
                    .font(Typography.ui(TypeScale.ui, isCurrent ? .medium : .regular))
                    .foregroundColor(index == highlighted ? Theme.textStrong : Theme.textPrimary)
                Spacer(minLength: 0)
                if isCurrent {
                    CheckIcon()
                        .foregroundColor(Theme.textSecondary)
                } else {
                    Text(option.key)
                        .font(Typography.ui(TypeScale.label))
                        .monospacedDigit()
                        .foregroundColor(Theme.textTertiary)
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 30)
            .background(RoundedRectangle(cornerRadius: 6).fill(index == highlighted ? Theme.rowSelected : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .cursor(.pointingHand)
        .onHover { if $0 { highlighted = index } }
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }

    private func handleKey(_ stroke: KeyStroke) -> Bool {
        switch (stroke.key, stroke.modifiers) {
        case (.up, []):
            highlighted = (highlighted - 1 + options.count) % options.count
        case (.down, []):
            highlighted = (highlighted + 1) % options.count
        case (.returnKey, []):
            onPick(options[highlighted].state)
        case (.escape, []):
            onDismiss()
        case let (.character(key), []):
            guard let option = TaskStatusOption.option(forKey: key) else { return true }
            onPick(option.state)
        default:
            break
        }
        return true
    }
}
