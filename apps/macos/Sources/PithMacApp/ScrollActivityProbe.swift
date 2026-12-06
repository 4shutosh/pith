import AppKit
import PithMacCore
import SwiftUI

struct ScrollActivityProbe: NSViewRepresentable {
    var settleDelay: TimeInterval = 0
    let onScroll: () -> Void
    var onPointerMove: ((NSPoint) -> Void)? = nil
    var onSettle: ((NSPoint) -> Void)? = nil

    func makeNSView(context: Context) -> ScrollActivityView {
        let view = ScrollActivityView()
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ nsView: ScrollActivityView, context: Context) {
        nsView.settleDelay = settleDelay
        nsView.onScroll = onScroll
        nsView.onPointerMove = onPointerMove
        nsView.onSettle = onSettle
    }
}

final class ScrollActivityView: NSView {
    var settleDelay: TimeInterval = 0
    var onScroll: (() -> Void)?
    var onPointerMove: ((NSPoint) -> Void)?
    var onSettle: ((NSPoint) -> Void)?
    var pointerInWindow: (NSWindow) -> NSPoint = { $0.mouseLocationOutsideOfEventStream }
    private weak var observedClip: NSClipView?
    private var observer: NSObjectProtocol?
    private var settle: DispatchWorkItem?
    private var lastOrigin: NSPoint?

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        observe(window == nil ? nil : enclosingScrollView?.contentView)
        if window == nil {
            settle?.cancel()
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(
            rect: .zero,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        ))
    }

    override func mouseEntered(with event: NSEvent) {
        pointerMoved(to: event.locationInWindow)
    }

    override func mouseMoved(with event: NSEvent) {
        pointerMoved(to: event.locationInWindow)
    }

    private func pointerMoved(to point: NSPoint) {
        guard isPointerOverScroll(point) else { return }
        onPointerMove?(point)
    }

    private func isPointerOverScroll(_ point: NSPoint) -> Bool {
        enclosingScrollView?.isUncovered(atWindowPoint: point) ?? false
    }

    private func observe(_ clip: NSClipView?) {
        guard clip !== observedClip else { return }
        if let observer {
            NotificationCenter.default.removeObserver(observer)
        }
        observer = nil
        observedClip = clip
        lastOrigin = clip?.bounds.origin
        guard let clip else { return }
        clip.postsBoundsChangedNotifications = true
        observer = NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification,
            object: clip,
            queue: .main
        ) { [weak self, weak clip] _ in
            guard let self, let origin = clip?.bounds.origin, origin != self.lastOrigin else { return }
            self.lastOrigin = origin
            FlightRecorder.shared.note(
                "scroll",
                "y=\(Int(origin.y)) of \(Int(clip?.documentView?.frame.height ?? 0)) width=\(clip?.bounds.width ?? 0)"
            )
            self.scrolled()
        }
    }

    private func scrolled() {
        onScroll?()
        guard onSettle != nil else { return }
        settle?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.settled()
        }
        settle = item
        DispatchQueue.main.asyncAfter(deadline: .now() + settleDelay, execute: item)
    }

    private func settled() {
        guard let window, window.isVisible, let clip = observedClip else { return }
        let point = pointerInWindow(window)
        guard clip.bounds.contains(clip.convert(point, from: nil)), isPointerOverScroll(point) else { return }
        onSettle?(point)
    }

    deinit {
        settle?.cancel()
        if let observer {
            NotificationCenter.default.removeObserver(observer)
        }
    }
}
