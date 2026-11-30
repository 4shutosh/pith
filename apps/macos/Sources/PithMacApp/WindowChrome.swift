import AppKit
import SwiftUI

struct WindowChromeArea: NSViewRepresentable {
    @Binding var trafficLightCenterY: CGFloat
    @Binding var controlsLeadingX: CGFloat
    var onWindow: ((NSWindow) -> Void)? = nil

    func makeNSView(context: Context) -> WindowChromeView {
        let view = WindowChromeView()
        view.onMetrics = { center, leading in
            if abs(trafficLightCenterY - center) > 0.5 {
                trafficLightCenterY = center
            }
            if abs(controlsLeadingX - leading) > 0.5 {
                controlsLeadingX = leading
            }
        }
        view.onWindow = onWindow
        return view
    }

    func updateNSView(_ nsView: WindowChromeView, context: Context) {
        nsView.onWindow = onWindow
    }
}

final class WindowChromeView: NSView {
    var onMetrics: ((CGFloat, CGFloat) -> Void)?
    var onWindow: ((NSWindow) -> Void)?

    override var mouseDownCanMoveWindow: Bool {
        true
    }

    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        if event.clickCount == 2 {
            performSystemDoubleClickAction(on: window)
        } else {
            window.performDrag(with: event)
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let window {
            onWindow?(window)
        }
        reportTrafficLights()
    }

    override func layout() {
        super.layout()
        reportTrafficLights()
    }

    private func reportTrafficLights() {
        guard let window else { return }
        if window.styleMask.contains(.fullScreen) {
            DispatchQueue.main.async { [weak self] in
                self?.onMetrics?(16, 12)
            }
            return
        }
        guard let close = window.standardWindowButton(.closeButton),
              let container = close.superview else { return }
        let closeFrame = container.convert(close.frame, to: nil)
        let centerFromTop = window.frame.height - closeFrame.midY
        let leading: CGFloat
        if let zoom = window.standardWindowButton(.zoomButton),
           !zoom.isHidden,
           let zoomContainer = zoom.superview {
            let zoomFrame = zoomContainer.convert(zoom.frame, to: nil)
            leading = max(12, zoomFrame.maxX + 12)
        } else {
            leading = 78
        }
        DispatchQueue.main.async { [weak self] in
            self?.onMetrics?(centerFromTop, leading)
        }
    }

    private func performSystemDoubleClickAction(on window: NSWindow) {
        switch UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") {
        case "Minimize":
            window.performMiniaturize(nil)
        case "None":
            break
        default:
            window.performZoom(nil)
        }
    }
}
