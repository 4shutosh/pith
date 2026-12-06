import AppKit
import PithCore
import PithMacCore
import SwiftUI

final class PithTextView: EditorTextView {
    var onActivate: ((Int) -> Void)?
    var onActivateForMouse: ((Int) -> Void)?
    var onCrossBlockDrag: ((NSPoint, NSEvent) -> Void)?
    var editableTextProvider: (() -> String)?
    var displayToEditUTF16: ((Int) -> Int)?
    var onShiftClick: (() -> Void)?
    var onCommandReturn: ((Int) -> Void)?
    var onMoveBlock: ((Bool, Int) -> Void)?
    var onToggleCollapse: ((Int) -> Void)?
    var onCopyMarkdown: (() -> Void)?
    var onPaste: ((String, Int, Int) -> Bool)?
    var onSelectAllBeyondText: (() -> Void)?
    var shortcuts: ShortcutStore?
    var registeredBlockId: String?
    var hasLinks = false
    weak var rowRegistry: OutlinerRowRegistry?

    private var caret: Int {
        TextOffsets.scalar(fromUTF16: selectedRange().location, in: string)
    }

    override func keyDown(with event: NSEvent) {
        guard isEditable, !hasMarkedText() else {
            super.keyDown(with: event)
            return
        }
        let stroke = KeyStroke(event: event, isEditingText: true)
        if let action = shortcuts?.action(matching: stroke, in: .editor) {
            switch action {
            case .cycleTask:
                onCommandReturn?(caret)
            case .moveBlockUp:
                onMoveBlock?(true, caret)
            case .moveBlockDown:
                onMoveBlock?(false, caret)
            case .bold:
                applyInlineFormat(.bold)
            case .italic:
                applyInlineFormat(.italic)
            case .strikethrough:
                applyInlineFormat(.strike)
            case .highlight:
                applyInlineFormat(.highlight)
            case .toggleBlockCollapse:
                onToggleCollapse?(caret)
            case .copyBlockMarkdown:
                onCopyMarkdown?()
            default:
                super.keyDown(with: event)
            }
            return
        }
        super.keyDown(with: event)
    }

    private func applyInlineFormat(_ format: FfiInlineFormat) {
        let selection = selectedRange()
        let start = TextOffsets.scalar(fromUTF16: selection.location, in: string)
        let end = TextOffsets.scalar(fromUTF16: selection.location + selection.length, in: string)
        let edited = toggleInlineFormat(text: string, start: UInt32(start), end: UInt32(end), format: format)
        textStorage?.setAttributedString(NSAttributedString(string: edited.text, attributes: BlockStyle.editingAttributes))
        let newStart = TextOffsets.utf16(fromScalar: Int(edited.start), in: edited.text)
        let newEnd = TextOffsets.utf16(fromScalar: Int(edited.end), in: edited.text)
        setSelectedRange(NSRange(location: newStart, length: newEnd - newStart))
        didChangeText()
    }

    override func paste(_ sender: Any?) {
        guard isEditable,
              let pasted = NSPasteboard.general.string(forType: .string),
              pasted.contains("\n") else {
            super.paste(sender)
            return
        }
        let selection = selectedRange()
        let start = TextOffsets.scalar(fromUTF16: selection.location, in: string)
        let end = TextOffsets.scalar(fromUTF16: selection.location + selection.length, in: string)
        if onPaste?(pasted, start, end) != true {
            super.paste(sender)
        }
    }

    override func mouseDown(with event: NSEvent) {
        dismissHoverPreview()
        if !isEditable {
            if event.modifierFlags.contains(.shift) {
                onShiftClick?()
                return
            }
            let point = convert(event.locationInWindow, from: nil)
            if event.clickCount == 1, openLink(at: point) {
                return
            }
            let displayIndex = characterIndexForInsertion(at: point)
            let editText = editableTextProvider?() ?? string
            let editUTF16 = min(displayToEditUTF16?(displayIndex) ?? displayIndex, (editText as NSString).length)
            let editScalar = TextOffsets.scalar(fromUTF16: editUTF16, in: editText)
            onActivateForMouse?(editScalar)
            isEditable = true
            isSelectable = true
            if let storage = textStorage {
                storage.setAttributedString(NSAttributedString(string: editText, attributes: BlockStyle.editingAttributes))
                BlockStyle.applyHighlights(to: storage, highlights: PithCore.highlight(text: editText))
                if let container = textContainer {
                    layoutManager?.ensureLayout(for: container)
                }
            }
            typingAttributes = BlockStyle.editingAttributes
            window?.makeFirstResponder(self)
            window?.invalidateCursorRects(for: self)
            setSelectedRange(NSRange(location: editUTF16, length: 0))
            if event.clickCount >= 2 {
                super.mouseDown(with: event)
                return
            }
            trackMouseSelection(anchorUTF16: editUTF16)
            return
        }
        if event.clickCount >= 2
            || event.modifierFlags.contains(.shift)
            || event.modifierFlags.contains(.control)
            || event.modifierFlags.contains(.option)
            || hasMarkedText() {
            super.mouseDown(with: event)
            return
        }
        let point = convert(event.locationInWindow, from: nil)
        let anchor = characterIndexForInsertion(at: point)
        let existing = selectedRange()
        if existing.length > 0, anchor >= existing.location, anchor < NSMaxRange(existing) {
            super.mouseDown(with: event)
            return
        }
        window?.makeFirstResponder(self)
        setSelectedRange(NSRange(location: anchor, length: 0))
        trackMouseSelection(anchorUTF16: anchor)
    }

    private func trackMouseSelection(anchorUTF16: Int) {
        guard let window else { return }
        var crossedBlock = false
        while let nextEvent = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            if nextEvent.type == .leftMouseUp {
                break
            }
            if !crossedBlock {
                let local = convert(nextEvent.locationInWindow, from: nil)
                if local.y < -4 || local.y > bounds.height + 4 {
                    crossedBlock = true
                    setSelectedRange(NSRange(location: 0, length: 0))
                    onCrossBlockDrag?(nextEvent.locationInWindow, nextEvent)
                } else {
                    let current = characterIndexForInsertion(at: local)
                    let lo = min(anchorUTF16, current)
                    let hi = max(anchorUTF16, current)
                    setSelectedRange(NSRange(location: lo, length: hi - lo))
                }
            } else {
                onCrossBlockDrag?(nextEvent.locationInWindow, nextEvent)
            }
        }
    }

    override func selectAll(_ sender: Any?) {
        let length = (string as NSString).length
        let range = selectedRange()
        if let onSelectAllBeyondText, length == 0 || (range.location == 0 && range.length == length) {
            onSelectAllBeyondText()
            return
        }
        super.selectAll(sender)
    }

    override func resetCursorRects() {
        if isEditable {
            super.resetCursorRects()
            return
        }
        addCursorRect(bounds, cursor: .iBeam)
        guard hasLinks, let layout = layoutManager, let container = textContainer, let storage = textStorage,
              storage.length > 0 else { return }
        let full = NSRange(location: 0, length: storage.length)
        for key in [NSAttributedString.Key.pithPageId, NSAttributedString.Key.pithBlockRefId, NSAttributedString.Key.pithExternalURL] {
            storage.enumerateAttribute(key, in: full) { value, range, _ in
                guard value != nil else { return }
                let glyphRange = layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
                layout.enumerateEnclosingRects(
                    forGlyphRange: glyphRange,
                    withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0),
                    in: container
                ) { rect, _ in
                    var shifted = rect
                    shifted.origin.x += self.textContainerOrigin.x
                    shifted.origin.y += self.textContainerOrigin.y
                    self.addCursorRect(shifted, cursor: .pointingHand)
                }
            }
        }
    }

    private var isMeasuring = false

    override func setFrameSize(_ newSize: NSSize) {
        let widthChanged = abs(newSize.width - frame.width) > 0.5
        super.setFrameSize(newSize)
        guard !isMeasuring else { return }
        textContainer?.containerSize = NSSize(width: newSize.width, height: .greatestFiniteMagnitude)
        if widthChanged, abs(fittingHeight(forWidth: newSize.width) - newSize.height) > 0.5 {
            invalidateIntrinsicContentSize()
        }
    }

    override func didChangeText() {
        super.didChangeText()
        if abs(fittingHeight(forWidth: frame.width) - frame.height) > 0.5 {
            invalidateIntrinsicContentSize()
        }
    }

    private var measuredHeights: [CGFloat: CGFloat] = [:]
    private var storageObserver: NSObjectProtocol?

    private func observeStorageEdits() {
        guard storageObserver == nil, let storage = textStorage else { return }
        storageObserver = NotificationCenter.default.addObserver(
            forName: NSTextStorage.didProcessEditingNotification,
            object: storage,
            queue: nil
        ) { [weak self] _ in
            self?.measuredHeights.removeAll(keepingCapacity: true)
        }
    }

    deinit {
        if let storageObserver {
            NotificationCenter.default.removeObserver(storageObserver)
        }
    }

    func fittingHeight(forWidth width: CGFloat) -> CGFloat {
        guard let container = textContainer, let layout = layoutManager else { return BlockStyle.lineHeight }
        observeStorageEdits()
        let key = (width * 2).rounded() / 2
        if let known = measuredHeights[key] {
            return known
        }
        let wasMeasuring = isMeasuring
        isMeasuring = true
        defer { isMeasuring = wasMeasuring }
        container.containerSize = NSSize(width: width, height: .greatestFiniteMagnitude)
        layout.ensureLayout(for: container)
        let height = max(BlockStyle.lineHeight, ceil(layout.usedRect(for: container).height))
        if frame.width > 0, abs(frame.width - width) > 0.5 {
            container.containerSize = NSSize(width: frame.width, height: .greatestFiniteMagnitude)
        }
        measuredHeights[key] = height
        return height
    }

    func isCaretOnFirstVisualLine() -> Bool {
        lineRect(forCharacter: selectedRange().location).minY <= lineRect(forCharacter: 0).minY
    }

    func isCaretOnLastVisualLine() -> Bool {
        let length = (string as NSString).length
        return lineRect(forCharacter: NSMaxRange(selectedRange())).minY >= lineRect(forCharacter: length).minY
    }

    private func lineRect(forCharacter index: Int) -> NSRect {
        guard let layout = layoutManager else { return .zero }
        let length = (string as NSString).length
        if length == 0 || index >= length {
            return layout.extraLineFragmentRect.isEmpty && length > 0
                ? layout.lineFragmentRect(forGlyphAt: max(0, layout.numberOfGlyphs - 1), effectiveRange: nil)
                : layout.extraLineFragmentRect
        }
        let glyph = layout.glyphIndexForCharacter(at: index)
        return layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        insertionPointColor = Theme.nsCaret
        selectedTextAttributes = [
            .backgroundColor: Theme.nsSelection,
        ]
        needsDisplay = true
    }

    override func accessibilityRole() -> NSAccessibility.Role? {
        isEditable ? .textArea : .staticText
    }

    override func accessibilityValue() -> String? {
        string
    }

    override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? {
        var actions: [NSAccessibilityCustomAction] = []
        if !isEditable {
            actions.append(NSAccessibilityCustomAction(name: "Edit block") { [weak self] in
                guard let self else { return false }
                self.onActivate?(TextOffsets.length(self.string))
                return true
            })
        }
        if let storage = textStorage, storage.length > 0 {
            let full = NSRange(location: 0, length: storage.length)
            storage.enumerateAttribute(.pithPageId, in: full) { value, range, _ in
                guard let pageId = value as? String else { return }
                let label = (storage.string as NSString).substring(with: range)
                actions.append(NSAccessibilityCustomAction(name: "Open page \(label)") { [weak self] in
                    self?.onOpenPage?(pageId)
                    return true
                })
            }
            storage.enumerateAttribute(.pithExternalURL, in: full) { value, _, _ in
                guard let raw = value as? String, let url = URL(string: raw) else { return }
                actions.append(NSAccessibilityCustomAction(name: "Open link \(raw)") {
                    NSWorkspace.shared.open(url)
                    return true
                })
            }
        }
        return actions.isEmpty ? nil : actions
    }
}

struct BlockTextView: NSViewRepresentable {
    let blockId: String
    let isEditing: Bool
    var accent: AccentPalette = Theme.currentAccent
    let display: NSAttributedString
    let runs: [DisplayRun]
    @Binding var text: String
    let requestedCursorOffset: Int?
    let cursorRequestSeq: UInt64
    let onActivate: (Int) -> Void
    var onActivateForMouse: ((Int) -> Void)? = nil
    var onCrossBlockDrag: ((NSPoint, NSEvent) -> Void)? = nil
    var onShiftClick: () -> Void = {}
    let onOpenPage: (String) -> Void
    var onRestoreDeletedPage: (String, String) -> Void = { _, _ in }
    var onOpenBlockRef: (String) -> Void = { _ in }
    var onHoverPreview: ((HoverPreviewTarget) -> FfiLinkPreview?)? = nil
    let onTextChange: (String, Bool, Int) -> Void
    var onCaretChange: (Int) -> Void = { _ in }
    let onReturn: (Int) -> Void
    let onCycleTask: (Int) -> Void
    let onBackspaceAtStart: () -> Void
    var onDeleteForwardAtEnd: () -> Void = {}
    let onTab: () -> Void
    let onShiftTab: () -> Void
    let onMoveUp: (Int) -> Void
    let onMoveDown: (Int) -> Void
    var onMoveLeftAtStart: () -> Void = {}
    var onMoveRightAtEnd: () -> Void = {}
    var onExtendSelectionUp: () -> Void = {}
    var onExtendSelectionDown: () -> Void = {}
    var onSelectAllBeyondText: () -> Void = {}
    let onEscape: () -> Void
    var completion: CompletionState? = nil
    var onCompletionMove: (Int) -> Void = { _ in }
    var onCompletionAccept: (Int?) -> Void = { _ in }
    var onCompletionDismiss: () -> Void = {}
    var onMoveBlock: (Bool, Int) -> Void = { _, _ in }
    var onToggleCollapse: (Int) -> Void = { _ in }
    var onCopyMarkdown: () -> Void = {}
    var onPaste: (String, Int, Int) -> Bool = { _, _, _ in false }
    var shortcuts: ShortcutStore? = nil
    var rowRegistry: OutlinerRowRegistry? = nil

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> PithTextView {
        let textView = PithTextView()
        textView.delegate = context.coordinator
        textView.isRichText = false
        textView.allowsUndo = false
        textView.isEditable = false
        textView.isSelectable = false
        textView.drawsBackground = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isVerticallyResizable = false
        textView.isHorizontallyResizable = false
        textView.textContainerInset = .zero
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainer?.widthTracksTextView = false
        textView.insertionPointColor = Theme.nsCaret
        textView.selectedTextAttributes = [
            .backgroundColor: Theme.nsSelection,
        ]
        textView.defaultParagraphStyle = BlockStyle.paragraph
        textView.typingAttributes = BlockStyle.editingAttributes
        configure(textView, context: context)
        return textView
    }

    func updateNSView(_ textView: PithTextView, context: Context) {
        context.coordinator.parent = self
        configure(textView, context: context)
    }

    static func dismantleNSView(_ textView: PithTextView, coordinator: Coordinator) {
        if let blockId = textView.registeredBlockId {
            textView.rowRegistry?.unregister(textView, for: blockId)
        }
        coordinator.closePopover()
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: PithTextView, context: Context) -> CGSize? {
        let width = proposal.width ?? (nsView.frame.width > 0 ? nsView.frame.width : BlockStyle.fallbackWidth)
        guard width.isFinite, width > 0 else {
            return CGSize(width: width.isInfinite ? BlockStyle.fallbackWidth : 0, height: BlockStyle.lineHeight)
        }
        return CGSize(width: width, height: nsView.fittingHeight(forWidth: width))
    }

    private func configure(_ textView: PithTextView, context: Context) {
        if textView.registeredBlockId != blockId || textView.rowRegistry !== rowRegistry {
            if let previous = textView.registeredBlockId {
                textView.rowRegistry?.unregister(textView, for: previous)
            }
            textView.registeredBlockId = blockId
            textView.rowRegistry = rowRegistry
            rowRegistry?.register(textView, for: blockId)
        }
        textView.onActivate = { index in
            let editUTF16 = BlockPresentation.editUTF16Offset(forDisplayUTF16: index, in: runs)
            let editText = runs.map(\.source).joined()
            onActivate(TextOffsets.scalar(fromUTF16: editUTF16, in: editText))
        }
        textView.onActivateForMouse = onActivateForMouse ?? onActivate
        textView.onCrossBlockDrag = onCrossBlockDrag
        textView.editableTextProvider = { runs.map(\.source).joined() }
        textView.displayToEditUTF16 = { index in
            BlockPresentation.editUTF16Offset(forDisplayUTF16: index, in: runs)
        }
        textView.onShiftClick = onShiftClick
        textView.onOpenPage = onOpenPage
        textView.onRestoreDeletedPage = onRestoreDeletedPage
        textView.onOpenBlockRef = onOpenBlockRef
        textView.onHoverPreview = onHoverPreview
        textView.onCommandReturn = onCycleTask
        textView.onMoveBlock = onMoveBlock
        textView.onToggleCollapse = onToggleCollapse
        textView.onCopyMarkdown = onCopyMarkdown
        textView.onPaste = onPaste
        textView.onSelectAllBeyondText = onSelectAllBeyondText
        textView.shortcuts = shortcuts
        textView.hasLinks = runs.contains { $0.style.isInteractiveLink }

        let accentChanged = context.coordinator.lastAccent != accent
        if accentChanged {
            context.coordinator.lastAccent = accent
            textView.insertionPointColor = Theme.nsCaret
            textView.selectedTextAttributes = [
                .backgroundColor: Theme.nsSelection,
            ]
            textView.needsDisplay = true
        }

        if isEditing {
            textView.dismissHoverPreview()
            let startedEditing = !textView.isEditable
            if startedEditing {
                textView.isEditable = true
                textView.isSelectable = true
                textView.window?.invalidateCursorRects(for: textView)
            }
            if startedEditing || accentChanged || (!textView.hasMarkedText() && textView.string != text) {
                let previous = textView.selectedRange()
                textView.textStorage?.setAttributedString(
                    NSAttributedString(string: text, attributes: BlockStyle.editingAttributes)
                )
                context.coordinator.highlight(textView)
                let length = (text as NSString).length
                textView.setSelectedRange(NSRange(location: min(previous.location, length), length: 0))
            }
            let coordinator = context.coordinator
            if startedEditing || coordinator.lastAppliedCursorSeq != cursorRequestSeq {
                coordinator.lastAppliedCursorSeq = cursorRequestSeq
                DispatchQueue.main.async {
                    if textView.window?.firstResponder !== textView {
                        textView.window?.makeFirstResponder(textView)
                    }
                    coordinator.applyCursor(textView: textView)
                    coordinator.updatePopover(textView: textView)
                }
            } else {
                coordinator.updatePopover(textView: textView)
            }
        } else {
            context.coordinator.closePopover()
            if textView.isEditable {
                textView.setSelectedRange(NSRange(location: 0, length: 0))
                textView.isEditable = false
                textView.isSelectable = false
                if textView.window?.firstResponder === textView {
                    textView.window?.makeFirstResponder(nil)
                }
                textView.window?.invalidateCursorRects(for: textView)
            }
            if accentChanged || textView.textStorage?.isEqual(to: display) != true {
                textView.textStorage?.setAttributedString(display)
                textView.needsDisplay = true
                textView.window?.invalidateCursorRects(for: textView)
            }
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: BlockTextView
        var lastAppliedCursorSeq: UInt64 = 0
        var lastAccent: AccentPalette = Theme.currentAccent
        private var popover: NSPopover?
        private var pendingPairCheck = false
        private var pendingEmojiCheck = false

        func updatePopover(textView: PithTextView) {
            guard let state = parent.completion else {
                closePopover()
                return
            }
            let list = CompletionList(state: state, onPick: { [weak self] index in self?.parent.onCompletionAccept(index) })
            if let popover, popover.isShown, let host = popover.contentViewController as? NSHostingController<CompletionList> {
                host.rootView = list
                popover.positioningRect = textView.caretRectInView()
                return
            }
            let popover = NSPopover()
            popover.behavior = .applicationDefined
            popover.animates = false
            popover.appearance = textView.effectiveAppearance
            popover.contentViewController = NSHostingController(rootView: list)
            popover.show(relativeTo: textView.caretRectInView(), of: textView, preferredEdge: .maxY)
            self.popover = popover
            textView.window?.makeFirstResponder(textView)
        }

        func closePopover() {
            popover?.performClose(nil)
            popover = nil
        }

        func textView(_ textView: NSTextView, shouldChangeTextIn range: NSRange, replacementString: String?) -> Bool {
            pendingPairCheck = replacementString == "[" || replacementString == "("
            pendingEmojiCheck = replacementString == ":"
            return true
        }

        init(_ parent: BlockTextView) {
            self.parent = parent
        }

        func applyCursor(textView: NSTextView) {
            guard let offset = parent.requestedCursorOffset else { return }
            let utf16 = TextOffsets.utf16(fromScalar: offset, in: textView.string)
            textView.setSelectedRange(NSRange(location: utf16, length: 0))
        }

        func highlight(_ textView: NSTextView) {
            guard !textView.hasMarkedText(), let storage = textView.textStorage else { return }
            let selection = textView.selectedRange()
            BlockStyle.applyHighlights(to: storage, highlights: PithCore.highlight(text: textView.string))
            textView.typingAttributes = BlockStyle.editingAttributes
            textView.setSelectedRange(selection)
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView,
                  textView.isEditable,
                  !textView.hasMarkedText() else { return }
            let caret = TextOffsets.scalar(fromUTF16: textView.selectedRange().location, in: textView.string)
            parent.onCaretChange(caret)
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView, textView.isEditable else { return }
            if pendingPairCheck, !textView.hasMarkedText() {
                pendingPairCheck = false
                let location = textView.selectedRange().location
                let caret = TextOffsets.scalar(fromUTF16: location, in: textView.string)
                if let paired = autoPair(text: textView.string, caret: UInt32(caret)) {
                    textView.textStorage?.setAttributedString(NSAttributedString(string: paired, attributes: BlockStyle.editingAttributes))
                    textView.setSelectedRange(NSRange(location: location, length: 0))
                }
            }
            if pendingEmojiCheck, !textView.hasMarkedText() {
                pendingEmojiCheck = false
                let location = textView.selectedRange().location
                let caret = TextOffsets.scalar(fromUTF16: location, in: textView.string)
                if let expanded = expandEmojiShortcode(text: textView.string, caret: UInt32(caret)) {
                    textView.textStorage?.setAttributedString(NSAttributedString(string: expanded.text, attributes: BlockStyle.editingAttributes))
                    let newLocation = TextOffsets.utf16(fromScalar: Int(expanded.caret), in: expanded.text)
                    textView.setSelectedRange(NSRange(location: newLocation, length: 0))
                }
            }
            highlight(textView)
            parent.text = textView.string
            let caret = TextOffsets.scalar(fromUTF16: textView.selectedRange().location, in: textView.string)
            parent.onTextChange(textView.string, textView.hasMarkedText(), caret)
        }

        func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            guard let view = textView as? PithTextView, !view.hasMarkedText() else { return false }
            let caret = TextOffsets.scalar(fromUTF16: view.selectedRange().location, in: view.string)
            let modifiers = NSApp.currentEvent?.modifierFlags ?? []

            if parent.completion != nil {
                switch commandSelector {
                case #selector(NSResponder.moveUp(_:)):
                    parent.onCompletionMove(-1)
                    return true
                case #selector(NSResponder.moveDown(_:)):
                    parent.onCompletionMove(1)
                    return true
                case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertTab(_:)):
                    parent.onCompletionAccept(nil)
                    return true
                case #selector(NSResponder.cancelOperation(_:)):
                    parent.onCompletionDismiss()
                    return true
                default:
                    break
                }
            }

            switch commandSelector {
            case #selector(NSResponder.insertNewline(_:)):
                if modifiers.contains(.shift) {
                    view.insertNewlineIgnoringFieldEditor(nil)
                } else {
                    parent.onReturn(caret)
                }
                return true
            case #selector(NSResponder.deleteBackward(_:)):
                let selection = view.selectedRange()
                guard selection.location == 0, selection.length == 0 else { return false }
                parent.onBackspaceAtStart()
                return true
            case #selector(NSResponder.deleteForward(_:)):
                let selection = view.selectedRange()
                let length = (view.string as NSString).length
                guard selection.location == length, selection.length == 0 else { return false }
                parent.onDeleteForwardAtEnd()
                return true
            case #selector(NSResponder.moveLeft(_:)):
                let selection = view.selectedRange()
                guard selection.location == 0, selection.length == 0 else { return false }
                parent.onMoveLeftAtStart()
                return true
            case #selector(NSResponder.moveRight(_:)):
                let selection = view.selectedRange()
                let length = (view.string as NSString).length
                guard selection.location == length, selection.length == 0 else { return false }
                parent.onMoveRightAtEnd()
                return true
            case #selector(NSResponder.insertTab(_:)):
                parent.onTab()
                return true
            case #selector(NSResponder.insertBacktab(_:)):
                parent.onShiftTab()
                return true
            case #selector(NSResponder.moveUp(_:)):
                guard view.isCaretOnFirstVisualLine() else { return false }
                parent.onMoveUp(TextOffsets.column(ofScalar: caret, in: view.string))
                return true
            case #selector(NSResponder.moveDown(_:)):
                guard view.isCaretOnLastVisualLine() else { return false }
                parent.onMoveDown(TextOffsets.column(ofScalar: caret, in: view.string))
                return true
            case #selector(NSResponder.moveUpAndModifySelection(_:)):
                guard view.isCaretOnFirstVisualLine() else { return false }
                parent.onExtendSelectionUp()
                return true
            case #selector(NSResponder.moveDownAndModifySelection(_:)):
                guard view.isCaretOnLastVisualLine() else { return false }
                parent.onExtendSelectionDown()
                return true
            case #selector(NSResponder.cancelOperation(_:)):
                parent.onEscape()
                return true
            default:
                return false
            }
        }
    }
}

extension NSView {
    func isUncovered(atWindowPoint point: NSPoint) -> Bool {
        guard let content = window?.contentView else { return false }
        let local = content.superview.map { $0.convert(point, from: nil) } ?? point
        guard let hit = content.hitTest(local) else { return false }
        return hit === self || hit.isDescendant(of: self)
    }
}
