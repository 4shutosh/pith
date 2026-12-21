import Combine
import AppKit
import PithCore
import PithMacCore
import SwiftUI

final class DocumentTextView: EditorTextView {
    static let anchorMargin: CGFloat = 12

    var onEditingChange: ((Bool) -> Void)?
    var onInteract: (() -> Void)?

    func scrollToTop(ofScalar offset: Int) {
        guard let layout = layoutManager, let container = textContainer,
              let storage = textStorage, storage.length > 0 else { return }
        let location = min(TextOffsets.utf16(fromScalar: offset, in: storage.string), storage.length - 1)
        layout.ensureLayout(for: container)
        var rect = layout.lineFragmentRect(forGlyphAt: layout.glyphIndexForCharacter(at: location), effectiveRange: nil)
        rect.origin.y += textContainerOrigin.y - Self.anchorMargin
        rect.size.height = max(enclosingScrollView?.contentView.bounds.height ?? rect.height, rect.height)
        scrollToVisible(rect)
    }

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted {
            onInteract?()
            onEditingChange?(true)
        }
        return accepted
    }

    override func resignFirstResponder() -> Bool {
        let accepted = super.resignFirstResponder()
        if accepted {
            onEditingChange?(false)
        }
        return accepted
    }

    var onCompletionKey: ((KeyStroke) -> Bool)?
    var onOpenDiagram: ((Int) -> Void)?
    var onHierarchyChanged: (() -> Void)?
    var onStyleActiveParagraph: (() -> Void)?
    var onReturnInsertion: (() -> String?)?
    var onEscape: (() -> Void)?
    var onListIndent: ((_ outdent: Bool) -> Bool)?
    struct MarkedBase {
        let text: String
        let start: Int
        let end: Int
    }

    var onGapInsertion: ((NSRange) -> Bool)?
    private(set) var isComposingMarkedText = false
    private(set) var markedBase: MarkedBase?
    var shortcuts: ShortcutStore?
    var activeLineRange: NSRange = NSRange(location: NSNotFound, length: 0)
    private let hiddenGlyphs = HiddenGlyphs()

    override init(frame frameRect: NSRect, textContainer container: NSTextContainer?) {
        super.init(frame: frameRect, textContainer: container)
        layoutManager?.delegate = hiddenGlyphs
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        layoutManager?.delegate = hiddenGlyphs
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        layoutManager?.delegate = hiddenGlyphs
    }


    override var intrinsicContentSize: NSSize {
        guard let layout = layoutManager, let container = textContainer else {
            return NSSize(width: NSView.noIntrinsicMetric, height: BlockStyle.lineHeight)
        }
        layout.ensureLayout(for: container)
        let used = layout.usedRect(for: container)
        let height = max(ceil(used.height), BlockStyle.lineHeight * DocumentLayout.minimumLines)
        return NSSize(width: NSView.noIntrinsicMetric, height: height)
    }

    override func cancelOperation(_ sender: Any?) {
        onEscape?()
    }

    override func insertTab(_ sender: Any?) {
        if !hasMarkedText(), onListIndent?(false) == true {
            return
        }
        super.insertTab(sender)
    }

    override func insertBacktab(_ sender: Any?) {
        if !hasMarkedText(), onListIndent?(true) == true {
            return
        }
        super.insertBacktab(sender)
    }

    func indentListLines(in paragraph: NSRange, outdent: Bool) -> Bool {
        let selection = selectedRange()
        let ns = string as NSString
        guard NSMaxRange(paragraph) <= ns.length else { return false }
        let lines = Lines(range: paragraph, text: ns.substring(with: paragraph))
        let start = max(selection.location, paragraph.location)
        let end = min(max(NSMaxRange(selection), start), NSMaxRange(paragraph))
        guard let edit = documentListIndent(
            paragraph: lines.text,
            start: UInt32(lines.scalar(start)),
            end: UInt32(lines.scalar(end)),
            outdent: outdent
        ) else { return false }
        if replaceLines(lines, with: edit.text) {
            let offsets = TextOffsets.utf16(fromAscendingScalars: [Int(edit.start), Int(edit.end)], in: edit.text)
            setSelectedRange(NSRange(location: paragraph.location + offsets[0], length: offsets[1] - offsets[0]))
        }
        return true
    }

    override func didChangeText() {
        super.didChangeText()
        invalidateIntrinsicContentSize()
    }

    override func keyDown(with event: NSEvent) {
        guard isEditable, !hasMarkedText() else {
            super.keyDown(with: event)
            return
        }
        let stroke = KeyStroke(event: event, isEditingText: true)
        if onCompletionKey?(stroke) == true {
            return
        }
        if stroke.key == .returnKey, stroke.modifiers.isEmpty || stroke.modifiers == [.shift] {
            let insertion = stroke.modifiers.isEmpty ? onReturnInsertion?() ?? "\n" : "\n"
            insertText(insertion, replacementRange: selectedRange())
            return
        }
        if let action = shortcuts?.action(matching: stroke, in: .editor) {
            switch action {
            case .bold:
                applyInlineFormat(.bold)
                return
            case .italic:
                applyInlineFormat(.italic)
                return
            case .strikethrough:
                applyInlineFormat(.strike)
                return
            case .highlight:
                applyInlineFormat(.highlight)
                return
            default:
                break
            }
        }
        super.keyDown(with: event)
    }

    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        if !hasMarkedText() {
            let baseText = self.string
            let target = replacementRange.location != NSNotFound ? replacementRange : self.selectedRange()
            let start = TextOffsets.scalar(fromUTF16: target.location, in: baseText)
            let end = TextOffsets.scalar(fromUTF16: NSMaxRange(target), in: baseText)
            markedBase = MarkedBase(text: baseText, start: start, end: end)
        }
        isComposingMarkedText = true
        super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
        isComposingMarkedText = false
        if !hasMarkedText() {
            markedBase = nil
        }
    }

    override func unmarkText() {
        super.unmarkText()
        markedBase = nil
    }

    func clearMarkedBase() {
        markedBase = nil
    }

    override func insertText(_ insertString: Any, replacementRange: NSRange) {
        if insertIntoGap(insertString, replacementRange: replacementRange) {
            return
        }
        super.insertText(insertString, replacementRange: replacementRange)
        guard !hasMarkedText(), let inserted = insertString as? String, inserted.count == 1 else {
            return
        }
        let sel = selectedRange()
        guard sel.length == 0, let line = linesAround(sel) else { return }
        let caret = line.scalar(sel.location)
        if inserted == ":",
           let expanded = expandEmojiShortcode(text: line.text, caret: UInt32(caret)),
           replaceLines(line, with: expanded.text) {
            let offset = TextOffsets.utf16(fromScalar: Int(expanded.caret), in: expanded.text)
            setSelectedRange(NSRange(location: line.range.location + offset, length: 0))
            return
        }
        guard let paired = autoPair(text: line.text, caret: UInt32(caret)), replaceLines(line, with: paired) else { return }
        let offset = TextOffsets.utf16(fromAscendingScalars: [caret], in: paired)[0]
        setSelectedRange(NSRange(location: line.range.location + offset, length: 0))
    }

    override func paste(_ sender: Any?) {
        if let text = NSPasteboard.general.string(forType: .string),
           insertIntoGap(text, replacementRange: selectedRange()) {
            return
        }
        super.paste(sender)
    }

    private func insertIntoGap(_ insertString: Any, replacementRange: NSRange) -> Bool {
        guard let typed = (insertString as? String) ?? (insertString as? NSAttributedString)?.string else { return false }
        let target = replacementRange.location != NSNotFound
            ? replacementRange
            : (hasMarkedText() ? markedRange() : selectedRange())
        guard onGapInsertion?(target) == true else { return false }
        super.insertText(documentGapInsertion(typed: typed), replacementRange: target)
        return true
    }

    private func applyInlineFormat(_ format: FfiInlineFormat) {
        let selection = selectedRange()
        guard let line = linesAround(selection) else { return }
        let edited = toggleInlineFormat(
            text: line.text,
            start: UInt32(line.scalar(selection.location)),
            end: UInt32(line.scalar(NSMaxRange(selection))),
            format: format
        )
        guard replaceLines(line, with: edited.text) else { return }
        let offsets = TextOffsets.utf16(fromAscendingScalars: [Int(edited.start), Int(edited.end)], in: edited.text)
        setSelectedRange(NSRange(location: line.range.location + offsets[0], length: offsets[1] - offsets[0]))
        onStyleActiveParagraph?()
    }

    struct Lines {
        let range: NSRange
        let text: String

        func scalar(_ utf16Location: Int) -> Int {
            TextOffsets.scalar(fromUTF16: utf16Location - range.location, in: text)
        }
    }

    func linesAround(_ selection: NSRange) -> Lines? {
        let ns = string as NSString
        guard selection.location <= ns.length else { return nil }
        var range = ns.lineRange(for: selection)
        if range.length > 0, NSMaxRange(range) > selection.location + selection.length, ns.character(at: NSMaxRange(range) - 1) == 0x0A {
            range.length -= 1
        }
        return Lines(range: range, text: ns.substring(with: range))
    }

    @discardableResult
    func replaceLines(_ lines: Lines, with newText: String) -> Bool {
        guard let edit = DocumentEdit.between(lines.text, newText) else { return false }
        let offsets = TextOffsets.utf16(fromAscendingScalars: [edit.start, edit.end], in: lines.text)
        let range = NSRange(location: lines.range.location + offsets[0], length: offsets[1] - offsets[0])
        guard shouldChangeText(in: range, replacementString: edit.replacement) else { return false }
        textStorage?.replaceCharacters(in: range, with: edit.replacement)
        didChangeText()
        return true
    }

    private func lineFragment(ofLineAt location: Int) -> NSRect {
        guard let layout = layoutManager, let storage = textStorage, storage.length > 0 else { return .null }
        let line = (storage.string as NSString).lineRange(for: NSRange(location: min(location, storage.length - 1), length: 0))
        let lastCharacter = max(NSMaxRange(line) - 1, line.location)
        return layout.lineFragmentRect(forGlyphAt: layout.glyphIndexForCharacter(at: lastCharacter), effectiveRange: nil)
    }

    private func lineFragments(covering range: NSRange) -> NSRect {
        guard let storage = textStorage else { return .null }
        let text = storage.string as NSString
        var bounds = NSRect.null
        var location = range.location
        while location < NSMaxRange(range) {
            bounds = bounds.union(lineFragment(ofLineAt: location))
            location = NSMaxRange(text.lineRange(for: NSRange(location: location, length: 0)))
        }
        return bounds
    }

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        guard let layout = layoutManager, let container = textContainer, let storage = textStorage, storage.length > 0 else {
            return
        }
        let visibleGlyphs = layout.glyphRange(forBoundingRect: rect, in: container)
        let visibleChars = layout.characterRange(forGlyphRange: visibleGlyphs, actualGlyphRange: nil)
        let origin = textContainerOrigin
        let width = container.containerSize.width
        storage.enumerateAttribute(.pithBlockDecoration, in: visibleChars) { value, range, _ in
            guard let raw = value as? String, let decoration = BlockDecoration(rawValue: raw) else { return }
            var effective = range
            _ = storage.attribute(.pithBlockDecoration, at: range.location, longestEffectiveRange: &effective, in: NSRange(location: 0, length: storage.length))
            let bounds = lineFragments(covering: effective)
            guard !bounds.isNull else { return }
            let indent = (storage.attribute(.paragraphStyle, at: effective.location, effectiveRange: nil) as? NSParagraphStyle)?.firstLineHeadIndent ?? 0
            switch decoration {
            case .code:
                let left = max(indent - DocumentLayout.codeInset, 0)
                let spacingBefore = (storage.attribute(.paragraphStyle, at: effective.location, effectiveRange: nil) as? NSParagraphStyle)?.paragraphSpacingBefore ?? 0
                let top = bounds.minY + spacingBefore
                let height = max(bounds.height - spacingBefore, 0)
                let panel = NSRect(
                    x: origin.x + left,
                    y: origin.y + top - DocumentLayout.codeBlockVerticalPadding,
                    width: width - left,
                    height: height + DocumentLayout.codeBlockVerticalPadding * 2
                )
                let rounded = NSBezierPath(roundedRect: panel, xRadius: DocumentLayout.codePanelRadius, yRadius: DocumentLayout.codePanelRadius)
                Theme.nsCodeBg.setFill()
                rounded.fill()
                Theme.nsDivider.setStroke()
                rounded.lineWidth = 1
                rounded.stroke()
                if let language = storage.attribute(.pithCodeLanguage, at: effective.location, effectiveRange: nil) as? String,
                   !language.isEmpty {
                    let attrs: [NSAttributedString.Key: Any] = [
                        .font: Typography.nsSans(TypeScale.label),
                        .foregroundColor: Theme.nsTextTertiary,
                    ]
                    let labelSize = (language as NSString).size(withAttributes: attrs)
                    let labelOrigin = NSPoint(
                        x: panel.maxX - labelSize.width - DocumentLayout.codeInset,
                        y: panel.minY + 6
                    )
                    if labelOrigin.x > panel.minX + DocumentLayout.codeInset {
                        (language as NSString).draw(at: labelOrigin, withAttributes: attrs)
                    }
                }
            case .quote:
                let bar = NSRect(
                    x: origin.x + max(indent - DocumentLayout.quoteInset, 0),
                    y: origin.y + bounds.minY + DocumentLayout.codePanelPadding / 2,
                    width: DocumentLayout.quoteBarWidth,
                    height: bounds.height - DocumentLayout.codePanelPadding
                )
                Theme.nsBullet.setFill()
                NSBezierPath(roundedRect: bar, xRadius: DocumentLayout.quoteBarWidth / 2, yRadius: DocumentLayout.quoteBarWidth / 2).fill()
            case .divider:
                let y = origin.y + bounds.midY
                Theme.nsDivider.setStroke()
                let rule = NSBezierPath()
                rule.lineWidth = 1
                rule.move(to: NSPoint(x: origin.x + indent, y: y))
                rule.line(to: NSPoint(x: origin.x + width, y: y))
                rule.stroke()
            }
        }
        var drawn = Set<ObjectIdentifier>()
        storage.enumerateAttribute(.pithReplacement, in: visibleChars) { value, range, _ in
            guard let replacement = value as? BlockReplacement, drawn.insert(ObjectIdentifier(replacement)).inserted else { return }
            var full = NSRange(location: 0, length: 0)
            _ = storage.attribute(.pithReplacement, at: range.location, longestEffectiveRange: &full, in: NSRange(location: 0, length: storage.length))
            var line = lineFragment(ofLineAt: full.location)
            line.origin.x = origin.x
            line.origin.y += origin.y
            line.size.width = width
            guard line.intersects(rect) else { return }
            switch replacement.content {
            case let .table(table, naturalWidths, rowHeights):
                TableLayout.draw(table, naturalWidths: naturalWidths, rowHeights: rowHeights, in: line)
            case let .diagram(image):
                let scale = min(1, width / max(image.size.width, 1))
                let size = NSSize(width: image.size.width * scale, height: image.size.height * scale)
                image.draw(
                    in: NSRect(x: line.minX, y: line.minY + DocumentLayout.codePanelPadding, width: size.width, height: size.height),
                    from: .zero,
                    operation: .sourceOver,
                    fraction: 1,
                    respectFlipped: true,
                    hints: nil
                )
            case let .diagramError(message):
                let attributes: [NSAttributedString.Key: Any] = [
                    .font: BlockStyle.codeAttributes[.font] ?? BlockStyle.font,
                    .foregroundColor: Theme.nsDanger,
                ]
                ("Mermaid: " + message as NSString).draw(
                    with: line.insetBy(dx: DocumentLayout.codeInset, dy: DocumentLayout.codePanelPadding * 2),
                    options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                    attributes: attributes
                )
            case let .image(image):
                let scale = min(1, width / max(image.size.width, 1))
                let size = NSSize(width: image.size.width * scale, height: image.size.height * scale)
                let frame = NSRect(x: line.minX, y: line.minY + DocumentLayout.codePanelPadding, width: size.width, height: size.height)
                NSGraphicsContext.saveGraphicsState()
                NSBezierPath(roundedRect: frame, xRadius: DocumentLayout.codePanelRadius, yRadius: DocumentLayout.codePanelRadius).addClip()
                image.draw(
                    in: frame,
                    from: .zero,
                    operation: .sourceOver,
                    fraction: 1,
                    respectFlipped: true,
                    hints: nil
                )
                NSGraphicsContext.restoreGraphicsState()
            case let .imageAlt(alt):
                let card = NSRect(
                    x: line.minX,
                    y: line.minY + DocumentLayout.codePanelPadding,
                    width: width,
                    height: line.height - DocumentLayout.codePanelPadding * 2
                )
                Theme.nsCodeBg.setFill()
                let path = NSBezierPath(roundedRect: card, xRadius: DocumentLayout.codePanelRadius, yRadius: DocumentLayout.codePanelRadius)
                path.fill()
                Theme.nsDivider.setStroke()
                path.lineWidth = 1
                path.stroke()
                let attributes: [NSAttributedString.Key: Any] = [
                    .font: Typography.nsSans(TypeScale.meta),
                    .foregroundColor: Theme.nsTextTertiary,
                ]
                (alt as NSString).draw(
                    with: card.insetBy(dx: DocumentLayout.codeInset, dy: 8),
                    options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                    attributes: attributes
                )
            }
        }
        storage.enumerateAttribute(.pithBullet, in: visibleChars) { value, range, _ in
            guard let raw = value as? Int, let shape = BulletShape(rawValue: raw),
                  let context = NSGraphicsContext.current?.cgContext else { return }
            let glyphs = layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            let glyphRect = layout.boundingRect(forGlyphRange: glyphs, in: container)
            context.addPath(shape.path(centredAt: CGPoint(x: origin.x + glyphRect.midX, y: origin.y + glyphRect.midY)))
            if shape.isStroked {
                context.setStrokeColor(Theme.nsBullet.cgColor)
                context.setLineWidth(BulletShape.ringLineWidth)
                context.strokePath()
            } else {
                context.setFillColor(Theme.nsBullet.cgColor)
                context.fillPath()
            }
        }
        storage.enumerateAttribute(.pithCheckbox, in: visibleChars) { value, range, _ in
            guard let checked = value as? Bool, let context = NSGraphicsContext.current?.cgContext else { return }
            let glyphs = layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            let glyphRect = layout.boundingRect(forGlyphRange: glyphs, in: container)
            let boxSize: CGFloat = 13
            let box = CGRect(
                x: origin.x + glyphRect.midX - boxSize / 2,
                y: origin.y + glyphRect.midY - boxSize / 2,
                width: boxSize,
                height: boxSize
            )
            let rounded = CGPath(roundedRect: box, cornerWidth: 3.5, cornerHeight: 3.5, transform: nil)
            if checked {
                context.addPath(rounded)
                context.setFillColor(Theme.nsDone.cgColor)
                context.fillPath()
                let check = CGMutablePath()
                check.move(to: CGPoint(x: box.minX + 3.2, y: box.midY + 0.3))
                check.addLine(to: CGPoint(x: box.minX + 5.6, y: box.minY + 9.2))
                check.addLine(to: CGPoint(x: box.maxX - 3.0, y: box.minY + 3.8))
                context.addPath(check)
                context.setStrokeColor(Theme.nsCanvas.cgColor)
                context.setLineWidth(1.5)
                context.setLineCap(.round)
                context.setLineJoin(.round)
                context.strokePath()
            } else {
                context.addPath(rounded)
                context.setStrokeColor(Theme.nsBullet.cgColor)
                context.setLineWidth(1.25)
                context.strokePath()
            }
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        onHierarchyChanged?()
    }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        onHierarchyChanged?()
    }

    override func mouseDown(with event: NSEvent) {
        onInteract?()
        dismissHoverPreview()
        let point = convert(event.locationInWindow, from: nil)
        if event.modifierFlags.contains(.command) || linksActive(at: point), openLink(at: point) {
            return
        }
        if let onOpenDiagram, let location = diagramLocation(at: point) {
            onOpenDiagram(location)
            return
        }
        super.mouseDown(with: event)
    }

    override func opensOnClick(at point: NSPoint) -> Bool {
        onOpenDiagram != nil && diagramLocation(at: point) != nil
    }

    func diagramLocation(at point: NSPoint) -> Int? {
        guard let layout = layoutManager, let container = textContainer, let storage = textStorage,
              storage.length > 0 else { return nil }
        let containerPoint = NSPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)
        let index = layout.characterIndexForGlyph(at: layout.glyphIndex(for: containerPoint, in: container))
        var full = NSRange(location: 0, length: 0)
        guard index < storage.length,
              let replacement = storage.attribute(
                  .pithReplacement, at: index, longestEffectiveRange: &full, in: NSRange(location: 0, length: storage.length)
              ) as? BlockReplacement,
              case .diagram = replacement.content else { return nil }
        let line = lineFragment(ofLineAt: full.location)
        return containerPoint.y >= line.minY && containerPoint.y <= line.maxY ? full.location : nil
    }

    override func linksActive(at point: NSPoint) -> Bool {
        guard let layout = layoutManager, let container = textContainer else { return true }
        let containerPoint = NSPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)
        let index = layout.characterIndexForGlyph(at: layout.glyphIndex(for: containerPoint, in: container))
        return !NSLocationInRange(index, activeLineRange)
    }

}

struct DocumentPage: View {
    let controller: OutlinerController
    @ObservedObject var session: DocumentSession
    let find: FindState
    let width: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let properties = session.view?.properties, !properties.isEmpty {
                PropertyChipsRow(props: properties, onEdit: nil)
            }
            DocumentEditorView(controller: controller, session: session, find: find, width: width)
        }
    }
}

struct DocumentEditorView: NSViewRepresentable {
    let controller: OutlinerController
    @ObservedObject var session: DocumentSession
    @ObservedObject var find: FindState
    let width: CGFloat
    @Environment(\.colorScheme) private var colorScheme

    func makeCoordinator() -> Coordinator {
        Coordinator(controller: controller)
    }

    func makeNSView(context: Context) -> DocumentTextView {
        let view = DocumentTextView()
        view.isEditable = true
        view.isSelectable = true
        view.isRichText = false
        view.allowsUndo = false
        view.drawsBackground = false
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.isAutomaticSpellingCorrectionEnabled = false
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = false
        view.textContainer?.containerSize = NSSize(width: max(width, 120), height: .greatestFiniteMagnitude)
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = false
        view.insertionPointColor = Theme.nsAccent
        view.selectedTextAttributes = [.backgroundColor: Theme.nsSelection]
        view.typingAttributes = BlockStyle.editingAttributes
        view.delegate = context.coordinator
        view.shortcuts = controller.shortcuts
        context.coordinator.textView = view
        context.coordinator.wire(view)
        return view
    }

    func updateNSView(_ view: DocumentTextView, context: Context) {
        context.coordinator.controller = controller
        view.shortcuts = controller.shortcuts
        view.insertionPointColor = Theme.nsAccent
        view.selectedTextAttributes = [.backgroundColor: Theme.nsSelection]

        let targetWidth = max(width, 120)
        if let container = view.textContainer, abs(container.containerSize.width - targetWidth) > 0.5 {
            let stepChanged = OutlineMetrics.indentStep(contentWidth: container.containerSize.width)
                != OutlineMetrics.indentStep(contentWidth: targetWidth)
            container.containerSize = NSSize(width: targetWidth, height: .greatestFiniteMagnitude)
            if stepChanged {
                context.coordinator.restyleAll(in: view, find: find)
            } else {
                context.coordinator.repaintDiagrams(in: view)
            }
        }

        let themeChanged = context.coordinator.lastColorScheme != colorScheme
        let findSig = FindSignature(
            query: find.query,
            matches: find.matches,
            activeIndex: find.activeIndex,
            revealSeq: find.revealRequest?.seq ?? 0
        )
        let findChanged = context.coordinator.lastFind != findSig

        let reloaded = context.coordinator.syncWithSession(in: view, find: find).reloaded
        if reloaded {
            context.coordinator.lastColorScheme = colorScheme
            context.coordinator.lastFind = findSig
        }
        if !reloaded, themeChanged || findChanged {
            context.coordinator.lastColorScheme = colorScheme
            context.coordinator.lastFind = findSig
            context.coordinator.restyleAll(in: view, find: find)
            if findChanged, let active = find.activeMatch, let range = context.coordinator.range(of: active, in: view.string) {
                view.scrollRangeToVisible(range)
            }
        }

        if context.coordinator.lastInsertTableSeq != controller.document.insertTableSeq {
            context.coordinator.lastInsertTableSeq = controller.document.insertTableSeq
            context.coordinator.insertTable(in: view)
        }

        if context.coordinator.lastFocusSeq != controller.document.focusRequestSeq {
            context.coordinator.lastFocusSeq = controller.document.focusRequestSeq
            view.window?.makeFirstResponder(view)
        }

        if context.coordinator.lastBlurSeq != controller.document.blurRequestSeq {
            context.coordinator.lastBlurSeq = controller.document.blurRequestSeq
            if view.window?.firstResponder === view {
                view.window?.makeFirstResponder(nil)
            }
        }

        if let request = controller.document.scrollRequest,
           context.coordinator.lastScrollSeq != request.seq {
            context.coordinator.lastScrollSeq = request.seq
            let location = TextOffsets.utf16(fromScalar: Int(request.offset), in: view.string)
            view.setSelectedRange(NSRange(location: min(location, (view.string as NSString).length), length: 0))
            DispatchQueue.main.async { [weak view] in
                view?.scrollToTop(ofScalar: Int(request.offset))
            }
        }
    }

    struct FindSignature: Equatable {
        let query: String
        let matches: [FfiPageMatch]
        let activeIndex: Int
        let revealSeq: UInt64
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var controller: OutlinerController
        weak var textView: DocumentTextView?
        var lastRevision: UInt64 = 0
        var lastMapRevision: UInt64 = 0
        private var looks: [String: DocumentLook] = [:]
        var lastFocusSeq: UInt64 = 0
        var lastBlurSeq: UInt64 = 0
        var lastInsertTableSeq: UInt64 = 0
        var lastScrollSeq: UInt64 = 0
        var lastColorScheme: ColorScheme?
        var lastFind: FindSignature?
        private var isApplyingProgrammatically = false
        private var activeSlot: ParagraphSlot?
        private var activeLineRange: NSRange?
        private var completionPopover: NSPopover?
        private var completionState: CompletionState?
        private var completionDismissal = CompletionDismissal()
        private var paragraphs = ParagraphMap()
        private var structuralEdits: [(before: String, edit: DocumentEdit)] = []

        init(controller: OutlinerController) {
            self.controller = controller
            lastInsertTableSeq = controller.document.insertTableSeq
        }

        private var renderSubscription: AnyCancellable?

        func wire(_ view: DocumentTextView) {
            renderSubscription = NotificationCenter.default
                .publisher(for: MermaidRenderer.didRender, object: MermaidRenderer.shared)
                .receive(on: RunLoop.main)
                .sink { [weak self] _ in
                    guard let self, let view = self.textView else { return }
                    self.repaintDiagrams(in: view)
                }
            view.onOpenPage = { [weak self] id in
                self?.controller.openPage(id: id)
            }
            view.onRestoreDeletedPage = { [weak self] id, title in
                self?.controller.pendingPageRestore = (id: id, title: title)
            }
            view.onOpenBlockRef = { [weak self] id in
                self?.controller.openBlock(id: id)
            }
            view.onHoverPreview = { [weak self] target in
                switch target {
                case let .page(id): return self?.controller.previewPage(id: id)
                case let .block(id): return self?.controller.previewBlock(id: id)
                }
            }
            view.onStyleActiveParagraph = { [weak self] in
                guard let self, let view = self.textView else { return }
                self.updateActive(in: view)
                if let slot = self.activeSlot {
                    self.restyle(slot, in: view)
                }
            }
            view.onCompletionKey = { [weak self] stroke in
                self?.handleCompletionKey(stroke) ?? false
            }
            view.onListIndent = { [weak self, weak view] outdent in
                guard let self, let view,
                      let slot = self.paragraphs.slot(containing: view.selectedRange().location) else { return false }
                if slot.depth > 0 {
                    let selection = view.selectedRange()
                    let caretInSlot = max(0, selection.location - slot.range.location)
                    if self.controller.indentDocumentBlock(slot.blockId, outdent: outdent),
                       let updated = self.paragraphs.slot(for: slot.blockId) {
                        let target = min(updated.range.location + caretInSlot, NSMaxRange(updated.range))
                        view.setSelectedRange(NSRange(location: target, length: 0))
                    }
                    return true
                }
                if view.indentListLines(in: slot.range, outdent: outdent) {
                    return true
                }
                return outdent
            }
            view.onGapInsertion = { [weak self] range in
                self?.paragraphs.isBetweenParagraphs(range) ?? false
            }
            view.onEditingChange = { [weak self] editing in
                self?.controller.document.noteEditing(editing)
            }
            view.onEscape = { [weak view] in
                guard let view else { return }
                view.window?.makeFirstResponder(nil)
            }
            view.onReturnInsertion = { [weak self] in
                guard let self, let view = self.textView else { return nil }
                let text = view.string
                let caret = view.selectedRange().location
                guard let paragraph = self.paragraphs.slot(containing: caret)?.range, caret >= paragraph.location else { return nil }
                let upToCaret = (text as NSString).substring(with: NSRange(location: paragraph.location, length: caret - paragraph.location))
                let segment = (text as NSString).substring(with: paragraph)
                return documentNewline(paragraph: segment, caret: UInt32(TextOffsets.length(upToCaret)))
            }
        }

        func insertTable(in view: DocumentTextView) {
            view.window?.makeFirstResponder(view)
            let text = view.string
            let caret = view.selectedRange().location
            let paragraph = paragraphs.slot(containing: caret)?.range ?? NSRange(location: caret, length: 0)
            let upToCaret = (text as NSString).substring(with: NSRange(location: paragraph.location, length: caret - paragraph.location))
            let segment = (text as NSString).substring(with: paragraph)
            let insertion = documentTableInsertion(paragraph: segment, caret: UInt32(TextOffsets.length(upToCaret)))
            view.insertText(insertion, replacementRange: view.selectedRange())
        }

        @discardableResult
        func syncWithSession(in view: DocumentTextView, find: FindState, caret: Int? = nil) -> (reloaded: Bool, styledActive: Bool) {
            let session = controller.document
            guard let doc = session.view else { return (false, false) }
            var reloaded = false
            var styledActive = false
            if lastRevision != session.revision {
                lastRevision = session.revision
                lastMapRevision = session.mapRevision
                loadDocument(doc, draft: session.draftText, into: view, find: find, caret: caret)
                reloaded = true
                styledActive = true
            } else {
                if let caret, view.string == doc.text {
                    let location = TextOffsets.utf16(fromScalar: caret, in: view.string)
                    isApplyingProgrammatically = true
                    view.setSelectedRange(NSRange(location: location, length: 0))
                    isApplyingProgrammatically = false
                }
                if lastMapRevision != session.mapRevision {
                    lastMapRevision = session.mapRevision
                    styledActive = adoptMap(doc, in: view)
                } else if caret != nil, view.string == doc.text {
                    updateActive(in: view)
                }
            }
            return (reloaded, styledActive)
        }

        private func loadDocument(_ doc: FfiDocumentView, draft: String, into view: DocumentTextView, find: FindState, caret: Int? = nil) {
            guard let storage = view.textStorage else { return }
            isApplyingProgrammatically = true
            defer { isApplyingProgrammatically = false }

            let restoredRange: NSRange
            if let caret, draft == doc.text {
                restoredRange = NSRange(location: TextOffsets.utf16(fromScalar: caret, in: draft), length: 0)
            } else {
                restoredRange = mappedSelection(view.selectedRange(), from: storage.string, to: draft)
            }
            storage.beginEditing()
            storage.replaceCharacters(in: NSRange(location: 0, length: storage.length), with: draft)
            paragraphs = ParagraphMap(doc)
            looks = Dictionary(doc.paragraphs.map { ($0.blockId, DocumentLook($0)) }, uniquingKeysWith: { _, last in last })
            let unchangedLengths = Dictionary(paragraphs.slots.map { ($0.blockId, $0.range.length) }, uniquingKeysWith: { _, last in last })
            shiftMap(from: doc.text, to: draft)
            storage.setAttributes(BlockStyle.editingAttributes, range: NSRange(location: 0, length: storage.length))
            let matches = computeFindMatches(find, in: draft)
            var edited: [ParagraphSlot] = []
            for slot in paragraphs.slots {
                if unchangedLengths[slot.blockId] == slot.range.length, let look = looks[slot.blockId] {
                    paint(look, slot: slot, in: view, selection: restoredRange, matches: matches)
                } else {
                    edited.append(slot)
                }
            }
            storage.endEditing()
            view.setSelectedRange(restoredRange)
            for slot in edited {
                restyle(slot, in: view, matches: matches)
            }
            updateActive(in: view)
            view.invalidateIntrinsicContentSize()
        }

        private func shiftMap(from stored: String, to draft: String) {
            guard let edit = DocumentEdit.between(stored, draft) else { return }
            let offsets = TextOffsets.utf16(fromAscendingScalars: [edit.start, edit.end], in: stored)
            paragraphs.shift(
                editing: NSRange(location: offsets[0], length: offsets[1] - offsets[0]),
                insertedLength: (edit.replacement as NSString).length
            )
        }

        func restyleAll(in view: DocumentTextView, find: FindState) {
            guard let storage = view.textStorage else { return }
            let matches = computeFindMatches(find, in: storage.string)
            isApplyingProgrammatically = true
            defer { isApplyingProgrammatically = false }
            storage.beginEditing()
            storage.setAttributes(BlockStyle.editingAttributes, range: NSRange(location: 0, length: storage.length))
            for slot in paragraphs.slots {
                if let look = looks[slot.blockId] {
                    paint(look, slot: slot, in: view, selection: view.selectedRange(), matches: matches)
                } else {
                    restyle(slot, in: view, matches: matches)
                }
            }
            storage.endEditing()
            view.invalidateIntrinsicContentSize()
        }

        func repaintDiagrams(in view: DocumentTextView) {
            guard let storage = view.textStorage else { return }
            let withDiagrams = paragraphs.slots.filter { looks[$0.blockId]?.diagrams.isEmpty == false }
            guard !withDiagrams.isEmpty else { return }
            let matches = computeFindMatches(controller.find, in: storage.string)
            isApplyingProgrammatically = true
            defer { isApplyingProgrammatically = false }
            storage.beginEditing()
            for slot in withDiagrams {
                if let look = looks[slot.blockId] {
                    paint(look, slot: slot, in: view, selection: view.selectedRange(), matches: matches)
                }
            }
            storage.endEditing()
            view.invalidateIntrinsicContentSize()
        }

        @discardableResult
        func adoptMap(_ doc: FfiDocumentView, in view: DocumentTextView) -> Bool {
            let previous = Dictionary(paragraphs.slots.map { ($0.blockId, $0.range.length) }, uniquingKeysWith: { _, last in last })
            let text = view.string
            paragraphs = ParagraphMap(doc)
            shiftMap(from: doc.text, to: text)
            let next = paragraphs.slots
            for para in doc.paragraphs where text == doc.text {
                looks[para.blockId] = DocumentLook(para)
            }
            let changed = next.filter { previous[$0.blockId] != $0.range.length }
            guard !changed.isEmpty, let storage = view.textStorage else { return false }
            let matches = computeFindMatches(controller.find, in: storage.string)
            isApplyingProgrammatically = true
            defer { isApplyingProgrammatically = false }
            storage.beginEditing()
            for slot in changed {
                if text == doc.text, let look = looks[slot.blockId] {
                    paint(look, slot: slot, in: view, selection: view.selectedRange(), matches: matches)
                } else {
                    restyle(slot, in: view, matches: matches)
                }
            }
            storage.endEditing()
            updateActive(in: view)
            view.invalidateIntrinsicContentSize()
            return activeSlot.map { slot in changed.contains { $0.blockId == slot.blockId } } ?? true
        }

        func textView(_ textView: NSTextView, shouldChangeTextIn range: NSRange, replacementString: String?) -> Bool {
            guard !isApplyingProgrammatically else { return true }
            let replacement = replacementString ?? ""
            let composing = (textView as? DocumentTextView)?.isComposingMarkedText ?? false
            if !composing, !isLocalEdit(range, replacement: replacement, in: textView.string) {
                structuralEdits.append(exactEdit(range, replacement: replacement, in: textView))
            }
            paragraphs.shift(editing: range, insertedLength: (replacement as NSString).length)
            return true
        }

        private func exactEdit(_ range: NSRange, replacement: String, in textView: NSTextView) -> (before: String, edit: DocumentEdit) {
            let text = textView.string
            if textView.hasMarkedText(), range == textView.markedRange(),
               let base = (textView as? DocumentTextView)?.markedBase {
                return (base.text, DocumentEdit(start: base.start, end: base.end, replacement: replacement))
            }
            let start = TextOffsets.scalar(fromUTF16: range.location, in: text)
            let end = TextOffsets.scalar(fromUTF16: NSMaxRange(range), in: text)
            return (text, DocumentEdit(start: start, end: end, replacement: replacement))
        }

        private func isLocalEdit(_ range: NSRange, replacement: String, in text: String) -> Bool {
            guard let slot = paragraphs.slot(containing: range.location),
                  slot.range.location <= range.location,
                  NSMaxRange(range) <= NSMaxRange(slot.range),
                  NSMaxRange(slot.range) <= (text as NSString).length else { return false }
            let segment = (text as NSString).substring(with: slot.range)
            let start = TextOffsets.scalar(fromUTF16: range.location - slot.range.location, in: segment)
            let end = TextOffsets.scalar(fromUTF16: NSMaxRange(range) - slot.range.location, in: segment)
            return documentEditIsLocal(segment: segment, depth: slot.depth, start: UInt32(start), end: UInt32(end), replacement: replacement)
        }

        func textDidChange(_ notification: Notification) {
            guard !isApplyingProgrammatically, let view = textView else { return }
            guard !view.hasMarkedText() else {
                structuralEdits = []
                controller.document.updateDraft(view.string, isComposing: true)
                return
            }
            view.clearMarkedBase()
            let edits = structuralEdits
            structuralEdits = []
            if edits.isEmpty {
                controller.document.updateDraft(view.string)
                updateActive(in: view)
                if let slot = activeSlot {
                    restyle(slot, in: view)
                }
            } else {
                let caret: Int?
                if let exact = DocumentEdit.compose(edits), exact.edit.applied(to: exact.before) == view.string {
                    caret = controller.document.commit(exact.edit, from: exact.before, to: view.string)
                } else {
                    caret = controller.document.updateDraft(view.string, immediate: true)
                }
                if !syncWithSession(in: view, find: controller.find, caret: caret).styledActive {
                    updateActive(in: view)
                    if let slot = activeSlot {
                        restyle(slot, in: view)
                    }
                }
            }
            view.needsDisplay = true
            updateCompletion(in: view)
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard !isApplyingProgrammatically, let view = textView else { return }
            let previous = activeSlot
            let previousLine = activeLineRange
            updateActive(in: view)
            guard previous?.range != activeSlot?.range || previousLine != activeLineRange else { return }
            if let previous, previous.range != activeSlot?.range {
                restyle(previous, in: view)
            }
            if let slot = activeSlot {
                restyle(slot, in: view)
            }
            dismissCompletion()
        }

        func textDidBeginEditing(_ notification: Notification) {
            guard let view = textView else { return }
            updateActive(in: view)
            if let slot = activeSlot {
                restyle(slot, in: view)
            }
        }

        func textDidEndEditing(_ notification: Notification) {
            if let view = textView, let slot = activeSlot {
                restyle(slot, in: view, editing: false)
            }
            dismissCompletion()
            controller.document.flush()
        }

        private func updateActive(in view: DocumentTextView) {
            let selection = view.selectedRange()
            activeSlot = paragraphs.slot(containing: selection.location)
            activeLineRange = isEditing(view) ? activeLine(for: selection, in: view.string) : nil
            view.activeLineRange = activeLineRange ?? NSRange(location: NSNotFound, length: 0)
        }

        private func restyle(
            _ slot: ParagraphSlot,
            in view: DocumentTextView,
            matches: [(startUTF16: Int, lengthUTF16: Int, isActive: Bool)]? = nil,
            editing: Bool? = nil
        ) {
            guard let storage = view.textStorage, slot.range.location + slot.range.length <= storage.length else { return }
            let segment = (storage.string as NSString).substring(with: slot.range)
            guard let style = controller.document.style(segment, depth: slot.depth) else { return }
            let look = DocumentLook(style)
            looks[slot.blockId] = look
            isApplyingProgrammatically = true
            defer { isApplyingProgrammatically = false }
            storage.beginEditing()
            paint(
                look,
                slot: slot,
                in: view,
                selection: view.selectedRange(),
                matches: matches ?? computeFindMatches(controller.find, in: storage.string),
                editing: editing
            )
            storage.endEditing()
        }

        private func paint(
            _ look: DocumentLook,
            slot: ParagraphSlot,
            in view: DocumentTextView,
            selection: NSRange,
            matches: [(startUTF16: Int, lengthUTF16: Int, isActive: Bool)],
            editing: Bool? = nil
        ) {
            guard let storage = view.textStorage else { return }
            let range = slot.range
            let isActive = (editing ?? isEditing(view)) && rangesOverlapOrTouch(range, selection)
            let appearance = view.effectiveAppearance
            DocumentStyle.applyParagraph(
                look,
                to: storage,
                paragraphRange: range,
                activeLine: isActive ? activeLine(for: selection, in: storage.string) : nil,
                findMatches: matches.filter {
                    $0.startUTF16 >= range.location && $0.startUTF16 + $0.lengthUTF16 <= range.location + range.length
                },
                rendering: DocumentRendering(width: view.textContainer?.containerSize.width ?? 0) { source in
                    MermaidRenderer.shared.outcome(for: source, appearance: appearance)
                }
            )
        }

        private func updateCompletion(in view: DocumentTextView) {
            let sel = view.selectedRange()
            guard sel.length == 0 else {
                dismissCompletion()
                return
            }
            let line = view.linesAround(sel)
            let context = line.flatMap { completionContext(text: $0.text, caret: UInt32($0.scalar(sel.location))) }
            guard completionDismissal.allows(context), let ctx = context else {
                dismissCompletion()
                return
            }
            let items: [CompletionItem]
            switch ctx.kind {
            case .page:
                items = controller.pageCompletionItems(query: ctx.query)
            case .tag:
                items = controller.tagCompletionItems(query: ctx.query)
            case .emoji:
                items = controller.emojiCompletionItems(query: ctx.query)
            case .slash, .block:
                items = []
            }
            guard !items.isEmpty else {
                dismissCompletion()
                return
            }
            let state = CompletionState(context: ctx, items: items, selected: 0)
            completionState = state
            presentCompletion(state, in: view)
        }

        private func presentCompletion(_ state: CompletionState, in view: DocumentTextView) {
            let anchor = view.caretRectInView()
            let content = CompletionList(
                state: state,
                onPick: { [weak self] index in
                    guard let items = self?.completionState?.items, index >= 0, index < items.count else { return }
                    self?.acceptCompletion(items[index])
                }
            )
            if let existing = completionPopover, existing.isShown,
               let host = existing.contentViewController as? NSHostingController<CompletionList> {
                host.rootView = content
                existing.positioningRect = anchor
                return
            }
            let popover = NSPopover()
            popover.behavior = .transient
            popover.animates = false
            popover.appearance = view.effectiveAppearance
            popover.contentViewController = NSHostingController(rootView: content)
            popover.show(relativeTo: anchor, of: view, preferredEdge: .maxY)
            completionPopover = popover
        }

        private func dismissCompletion() {
            completionState = nil
            completionPopover?.close()
            completionPopover = nil
        }

        private func handleCompletionKey(_ stroke: KeyStroke) -> Bool {
            guard var state = completionState, !state.items.isEmpty, let view = textView else {
                return false
            }
            switch (stroke.key, stroke.modifiers) {
            case (.down, []):
                state.selected = (state.selected + 1) % state.items.count
                completionState = state
                presentCompletion(state, in: view)
                return true
            case (.up, []):
                state.selected = (state.selected - 1 + state.items.count) % state.items.count
                completionState = state
                presentCompletion(state, in: view)
                return true
            case (.returnKey, []), (.tab, []):
                acceptCompletion(state.items[state.selected])
                return true
            case (.escape, []):
                completionDismissal.dismiss(state.context)
                dismissCompletion()
                return true
            default:
                return false
            }
        }

        private func acceptCompletion(_ item: CompletionItem) {
            guard let state = completionState, let view = textView,
                  let line = view.linesAround(view.selectedRange()) else { return }
            let edited = applyCompletion(text: line.text, context: state.context, value: item.value)
            view.replaceLines(line, with: edited.text)
            let caret = TextOffsets.utf16(fromScalar: Int(edited.caret), in: edited.text)
            view.setSelectedRange(NSRange(location: line.range.location + caret, length: 0))
            dismissCompletion()
        }

        private func computeFindMatches(_ find: FindState, in text: String) -> [(startUTF16: Int, lengthUTF16: Int, isActive: Bool)] {
            guard find.isOpen else { return [] }
            return find.matches.enumerated().compactMap { ordinal, match in
                range(of: match, in: text).map { (startUTF16: $0.location, lengthUTF16: $0.length, isActive: ordinal == find.activeIndex) }
            }
        }

        func range(of match: FfiPageMatch, in text: String) -> NSRange? {
            guard let slot = paragraphs.slot(for: match.blockId),
                  slot.range.location + slot.range.length <= (text as NSString).length else { return nil }
            let segment = (text as NSString).substring(with: slot.range)
            let start = TextOffsets.utf16(fromScalar: Int(match.start), in: segment)
            let end = TextOffsets.utf16(fromScalar: Int(match.start + match.len), in: segment)
            guard end > start, end <= slot.range.length else { return nil }
            return NSRange(location: slot.range.location + start, length: end - start)
        }

        private func mappedSelection(_ selection: NSRange, from old: String, to new: String) -> NSRange {
            let startScalar = TextOffsets.scalar(fromUTF16: selection.location, in: old)
            let endScalar = TextOffsets.scalar(fromUTF16: selection.location + selection.length, in: old)
            let start = TextOffsets.utf16(fromScalar: DocumentEdit.mapOffset(startScalar, from: old, to: new), in: new)
            let end = TextOffsets.utf16(fromScalar: DocumentEdit.mapOffset(endScalar, from: old, to: new), in: new)
            return NSRange(location: start, length: max(end - start, 0))
        }

        private func activeLine(for selection: NSRange, in text: String) -> NSRange {
            let first = DocumentStyle.caretLine(at: selection.location, in: text)
            let last = DocumentStyle.caretLine(at: selection.location + selection.length, in: text)
            return NSUnionRange(first, last)
        }

        private func isEditing(_ view: NSTextView) -> Bool {
            view.window?.firstResponder === view
        }

        private func rangesOverlapOrTouch(_ a: NSRange, _ b: NSRange) -> Bool {
            let aEnd = a.location + a.length
            let bEnd = b.location + b.length
            return b.location <= aEnd && bEnd >= a.location
        }
    }
}
