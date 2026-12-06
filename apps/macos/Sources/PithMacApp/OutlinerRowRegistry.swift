import AppKit
import PithCore
import PithMacCore
import SwiftUI

@MainActor
final class OutlinerRowRegistry {
    private struct Entry {
        weak var view: NSView?
    }

    private var views: [String: Entry] = [:]
    private var frames: [String: CGRect] = [:]
    weak var containerView: NSView?

    func register(_ view: NSView, for blockId: String) {
        views[blockId] = Entry(view: view)
    }

    func unregister(_ view: NSView, for blockId: String) {
        if views[blockId]?.view === view {
            views.removeValue(forKey: blockId)
        }
    }

    func registerFrame(_ rect: CGRect, for blockId: String) {
        frames[blockId] = rect
    }

    func clearFrames() {
        frames.removeAll(keepingCapacity: true)
    }

    static let revealMargin: CGFloat = 12

    func reveal(_ blockId: String) -> Bool {
        guard let view = views[blockId]?.view, view.window != nil, view.enclosingScrollView != nil else { return false }
        view.scrollToVisible(view.bounds.insetBy(dx: 0, dy: -Self.revealMargin))
        return true
    }

    func blockId(atWindowPoint point: NSPoint, rows: [FfiFlatBlockRow]) -> String? {
        guard let container = containerView else { return nil }
        let local = container.convert(point, from: nil)
        var best: (id: String, distance: CGFloat)?
        for row in rows {
            let rect: CGRect
            if let view = views[row.id]?.view, view.window != nil {
                rect = container.convert(view.bounds, from: view)
            } else if let frame = frames[row.id] {
                rect = frame
            } else {
                continue
            }
            if local.y >= rect.minY && local.y <= rect.maxY {
                return row.id
            }
            let distance = min(abs(local.y - rect.minY), abs(local.y - rect.maxY))
            if best == nil || distance < best!.distance {
                best = (row.id, distance)
            }
        }
        return best?.id
    }

    func geometries(for rows: [FfiFlatBlockRow]) -> [DropRowGeometry] {
        guard let container = containerView else { return [] }
        var result: [DropRowGeometry] = []
        result.reserveCapacity(max(views.count, frames.count))
        for row in rows {
            let rect: CGRect
            if let view = views[row.id]?.view, view.window != nil {
                rect = container.convert(view.bounds, from: view)
            } else if let frame = frames[row.id] {
                rect = frame
            } else {
                continue
            }
            result.append(DropRowGeometry(
                id: row.id,
                pageId: row.pageId,
                parentId: row.parentId,
                depth: row.depth,
                hasChildren: row.hasChildren,
                collapsed: row.collapsed,
                minY: rect.minY,
                maxY: rect.maxY
            ))
        }
        return result
    }

    func containerPoint(fromWindowPoint point: NSPoint) -> CGPoint? {
        guard let container = containerView else { return nil }
        return container.convert(point, from: nil)
    }

    func autoscroll(with event: NSEvent) {
        let scrollView = containerView?.enclosingScrollView
            ?? views.values.compactMap { $0.view?.enclosingScrollView }.first
        scrollView?.documentView?.autoscroll(with: event)
    }
}

final class FlippedAnchorView: NSView {
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

struct OutlinerContainerAnchor: NSViewRepresentable {
    let registry: OutlinerRowRegistry

    func makeNSView(context: Context) -> FlippedAnchorView {
        let view = FlippedAnchorView()
        registry.containerView = view
        return view
    }

    func updateNSView(_ nsView: FlippedAnchorView, context: Context) {
        registry.containerView = nsView
    }
}
