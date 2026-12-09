import AppKit
import PithCore
import PithMacCore
import SwiftUI

class EditorTextView: NSTextView {
    static let hoverPreviewDelay: TimeInterval = 0.11

    var onOpenPage: ((String) -> Void)?
    var onRestoreDeletedPage: ((String, String) -> Void)?
    var onOpenBlockRef: ((String) -> Void)?
    var onHoverPreview: ((HoverPreviewTarget) -> FfiLinkPreview?)?
    var onOpenExternal: ((String) -> Void)?

    private var previewTimer: DispatchWorkItem?
    private var previewPopover: NSPopover?
    private var activePreviewTarget: HoverPreviewTarget?
    private var hoverTrackingArea: NSTrackingArea?

    func caretRectInView() -> NSRect {
        guard let layout = layoutManager, let container = textContainer else { return .zero }
        let length = (string as NSString).length
        let location = min(selectedRange().location, length)
        let glyphRange = layout.glyphRange(forCharacterRange: NSRange(location: location, length: 0), actualCharacterRange: nil)
        var rect = layout.boundingRect(forGlyphRange: glyphRange, in: container)
        if length == 0 || location >= length, !layout.extraLineFragmentRect.isEmpty, string.hasSuffix("\n") || length == 0 {
            rect = layout.extraLineFragmentRect
        }
        rect.origin.x += textContainerOrigin.x
        rect.origin.y += textContainerOrigin.y
        rect.size.width = max(rect.size.width, 1)
        return rect
    }

    override func drawInsertionPoint(in rect: NSRect, color: NSColor, turnedOn flag: Bool) {
        let height = max(BlockStyle.glyphHeight, min(rect.height, BlockStyle.maximumCaretHeight))
        let caret = NSRect(x: rect.minX, y: rect.midY - height / 2, width: BlockStyle.caretWidth, height: height)
        super.drawInsertionPoint(in: caret, color: color, turnedOn: flag)
    }

    override func setNeedsDisplay(_ rect: NSRect, avoidAdditionalLayout flag: Bool) {
        super.setNeedsDisplay(rect.insetBy(dx: -BlockStyle.caretWidth, dy: 0), avoidAdditionalLayout: flag)
    }

    func linksActive(at point: NSPoint) -> Bool {
        !isEditable
    }

    func openLink(at point: NSPoint) -> Bool {
        if let pageId = attribute(.pithPageId, at: point) as? String {
            if let deletedTitle = attribute(.pithDeletedPageTitle, at: point) as? String {
                onRestoreDeletedPage?(pageId, deletedTitle)
            } else {
                onOpenPage?(pageId)
            }
            return true
        }
        if let blockRefId = attribute(.pithBlockRefId, at: point) as? String {
            onOpenBlockRef?(blockRefId)
            return true
        }
        if let rawURL = attribute(.pithExternalURL, at: point) as? String {
            if let onOpenExternal {
                onOpenExternal(rawURL)
                return true
            }
            if let url = URL(string: rawURL) {
                NSWorkspace.shared.open(url)
                return true
            }
        }
        return false
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        previewPopover?.appearance = effectiveAppearance
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.invalidateCursorRects(for: self)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = hoverTrackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .cursorUpdate, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        hoverTrackingArea = area
    }

    override func cursorUpdate(with event: NSEvent) {
        guard isUncovered(atWindowPoint: event.locationInWindow) else { return }
        applyHoverCursor(for: event)
    }

    override func mouseMoved(with event: NSEvent) {
        guard isUncovered(atWindowPoint: event.locationInWindow) else {
            dismissHoverPreview()
            return
        }
        applyHoverCursor(for: event)
        updateHoverPreview(for: event)
    }

    override func mouseExited(with event: NSEvent) {
        NSCursor.arrow.set()
        dismissHoverPreview()
    }

    func dismissHoverPreview() {
        previewTimer?.cancel()
        previewTimer = nil
        activePreviewTarget = nil
        previewPopover?.close()
        previewPopover = nil
    }

    private func updateHoverPreview(for event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard onHoverPreview != nil, bounds.contains(point), linksActive(at: point) else {
            dismissHoverPreview()
            return
        }
        let target: HoverPreviewTarget?
        if let pageId = attribute(.pithPageId, at: point) as? String {
            target = .page(pageId)
        } else if let blockId = attribute(.pithBlockRefId, at: point) as? String {
            target = .block(blockId)
        } else {
            target = nil
        }
        guard let target else {
            dismissHoverPreview()
            return
        }
        if target == activePreviewTarget {
            return
        }
        let wasShowing = previewPopover?.isShown == true
        previewTimer?.cancel()
        previewTimer = nil
        activePreviewTarget = target
        let anchorRect = spanBoundingRect(at: point) ?? NSRect(x: point.x - 4, y: point.y - 4, width: 8, height: 8)
        let present: () -> Void = { [weak self] in
            guard let self, self.window != nil, self.linksActive(at: point),
                  self.activePreviewTarget == target,
                  let preview = self.onHoverPreview?(target) else { return }
            if let existing = self.previewPopover, existing.isShown,
               let host = existing.contentViewController as? NSHostingController<HoverPreviewView> {
                host.rootView = HoverPreviewView(preview: preview)
                existing.positioningRect = anchorRect
                return
            }
            let popover = NSPopover()
            popover.behavior = .transient
            popover.animates = false
            popover.appearance = self.effectiveAppearance
            popover.contentViewController = NSHostingController(rootView: HoverPreviewView(preview: preview))
            popover.show(relativeTo: anchorRect, of: self, preferredEdge: .maxY)
            self.previewPopover = popover
        }
        if wasShowing {
            present()
        } else {
            let work = DispatchWorkItem(block: present)
            previewTimer = work
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.hoverPreviewDelay, execute: work)
        }
    }

    static func linePiece(containing point: NSPoint, in pieces: [NSRect]) -> NSRect? {
        pieces.first { $0.minY <= point.y && point.y <= $0.maxY }
            ?? pieces.min { abs($0.midY - point.y) < abs($1.midY - point.y) }
    }

    private func spanBoundingRect(at point: NSPoint) -> NSRect? {
        guard let layout = layoutManager, let container = textContainer, let storage = textStorage,
              storage.length > 0 else { return nil }
        let containerPoint = NSPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)
        let glyph = layout.glyphIndex(for: containerPoint, in: container)
        let index = layout.characterIndexForGlyph(at: glyph)
        guard index < storage.length else { return nil }
        var effectiveRange = NSRange(location: 0, length: 0)
        let hasAttr = storage.attribute(.pithPageId, at: index, effectiveRange: &effectiveRange) != nil
            || storage.attribute(.pithBlockRefId, at: index, effectiveRange: &effectiveRange) != nil
        guard hasAttr, effectiveRange.length > 0 else { return nil }
        let glyphRange = layout.glyphRange(forCharacterRange: effectiveRange, actualCharacterRange: nil)
        var pieces: [NSRect] = []
        layout.enumerateEnclosingRects(
            forGlyphRange: glyphRange,
            withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0),
            in: container
        ) { rect, _ in
            pieces.append(rect.offsetBy(dx: self.textContainerOrigin.x, dy: self.textContainerOrigin.y))
        }
        return Self.linePiece(containing: point, in: pieces)
    }

    private func applyHoverCursor(for event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard bounds.contains(point) else { return }
        let onLink = attribute(.pithPageId, at: point) != nil
            || attribute(.pithBlockRefId, at: point) != nil
            || attribute(.pithExternalURL, at: point) != nil
        if (onLink && linksActive(at: point)) || opensOnClick(at: point) {
            NSCursor.pointingHand.set()
        } else {
            NSCursor.iBeam.set()
        }
    }

    func opensOnClick(at point: NSPoint) -> Bool {
        false
    }

    func attribute(_ key: NSAttributedString.Key, at point: NSPoint) -> Any? {
        guard let layout = layoutManager, let container = textContainer, let storage = textStorage,
              storage.length > 0 else { return nil }
        let containerPoint = NSPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)
        let glyph = layout.glyphIndex(for: containerPoint, in: container)
        let glyphRect = layout.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container)
        guard glyphRect.contains(containerPoint) else { return nil }
        let index = layout.characterIndexForGlyph(at: glyph)
        guard index < storage.length else { return nil }
        return storage.attribute(key, at: index, effectiveRange: nil)
    }
}
