import AppKit
import PithCore

public extension NSAttributedString.Key {
    static let pithPageId = NSAttributedString.Key("pithPageId")
    static let pithDeletedPageTitle = NSAttributedString.Key("pithDeletedPageTitle")
    static let pithBlockRefId = NSAttributedString.Key("pithBlockRefId")
    static let pithExternalURL = NSAttributedString.Key("pithExternalURL")
    static let pithBullet = NSAttributedString.Key("pithBullet")
    static let pithCheckbox = NSAttributedString.Key("pithCheckbox")
    static let pithCodeLanguage = NSAttributedString.Key("pithCodeLanguage")
    static let pithHidden = NSAttributedString.Key("pithHidden")
    static let pithBlockDecoration = NSAttributedString.Key("pithBlockDecoration")
    static let pithReplacement = NSAttributedString.Key("pithReplacement")
}

public enum BlockDecoration: String {
    case code
    case quote
    case divider
}

public enum BlockStyle {
    public static let fontSize: CGFloat = 15
    public static let lineHeight: CGFloat = 24
    public static let fallbackWidth: CGFloat = EditorLayout.maximumContentWidth

    public static let paragraph: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.minimumLineHeight = lineHeight
        style.maximumLineHeight = lineHeight
        return style
    }()

    public static let font: NSFont = {
        Typography.registerBundledFonts()
        return Typography.nsSans(fontSize)
    }()

    public static let glyphHeight: CGFloat = ceil(font.ascender - font.descender + font.leading)
    public static let maximumCaretHeight: CGFloat = 28
    public static let caretWidth: CGFloat = 2

    public static let baselineOffset: CGFloat = ((lineHeight - glyphHeight) / 2).rounded()

    public static let editingAttributes: [NSAttributedString.Key: Any] = [
        .font: font,
        .foregroundColor: Theme.nsTextPrimary,
        .paragraphStyle: paragraph,
        .baselineOffset: baselineOffset,
    ]

    public static func applyHighlights(to storage: NSTextStorage, highlights: [FfiHighlight]) {
        let text = storage.string
        storage.beginEditing()
        storage.setAttributes(editingAttributes, range: NSRange(location: 0, length: storage.length))
        for highlight in highlights {
            let start = TextOffsets.utf16(fromScalar: Int(highlight.start), in: text)
            let end = TextOffsets.utf16(fromScalar: Int(highlight.start + highlight.len), in: text)
            storage.addAttributes(attributes(for: highlight.kind), range: NSRange(location: start, length: end - start))
        }
        storage.endEditing()
    }

    static let boldFont: NSFont = NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask)

    static let italicFont: NSFont = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask)

    static func attributes(for kind: FfiHighlightKind) -> [NSAttributedString.Key: Any] {
        switch kind {
        case .bracket: return [.foregroundColor: Theme.nsBracket]
        case .link: return [.foregroundColor: Theme.nsLink]
        case .tag: return [.foregroundColor: Theme.nsTag]
        case .code: return codeAttributes
        case .blockRef: return blockRefAttributes
        case .bold: return boldAttributes
        case .italic: return italicAttributes
        case .strike: return strikeAttributes
        case .highlight: return highlightAttributes
        case .externalLink: return externalLinkAttributes
        }
    }

    static let boldAttributes: [NSAttributedString.Key: Any] = [
        .font: boldFont,
        .foregroundColor: Theme.nsTextStrong,
    ]

    static let italicAttributes: [NSAttributedString.Key: Any] = [
        .font: italicFont,
    ]

    static let strikeAttributes: [NSAttributedString.Key: Any] = [
        .strikethroughStyle: NSUnderlineStyle.single.rawValue,
        .strikethroughColor: Theme.nsClosedStrike,
        .foregroundColor: Theme.nsTextSecondary,
    ]

    static let highlightAttributes: [NSAttributedString.Key: Any] = [
        .backgroundColor: Theme.nsSelection,
        .foregroundColor: Theme.nsTextStrong,
    ]

    static let externalLinkAttributes: [NSAttributedString.Key: Any] = [
        .foregroundColor: Theme.nsLink,
        .underlineStyle: NSUnderlineStyle.single.rawValue,
        .underlineColor: Theme.nsLink.withAlphaComponent(0.45),
    ]

    public static let codeAttributes: [NSAttributedString.Key: Any] = [
        .font: NSFontManager.shared.font(withFamily: Typography.monoFamily, traits: [], weight: 5, size: 13.5)
            ?? NSFont.monospacedSystemFont(ofSize: 13.5, weight: .regular),
        .foregroundColor: Theme.nsCodeText,
        .backgroundColor: Theme.nsCodeBg,
    ]

    static let blockRefAttributes: [NSAttributedString.Key: Any] = [
        .underlineStyle: NSUnderlineStyle.single.rawValue | NSUnderlineStyle.patternDash.rawValue,
        .underlineColor: Theme.nsBracket,
    ]

    static let h1Font: NSFont = NSFontManager.shared.convert(Typography.nsSans(TypeScale.sectionTitle), toHaveTrait: .boldFontMask)
    static let h2Font: NSFont = NSFontManager.shared.convert(Typography.nsSans(TypeScale.searchInput), toHaveTrait: .boldFontMask)
    static let h3Font: NSFont = NSFontManager.shared.convert(Typography.nsSans(TypeScale.block), toHaveTrait: .boldFontMask)
    static let h4Font: NSFont = NSFontManager.shared.font(withFamily: Typography.sansFamily, traits: [], weight: 8, size: TypeScale.block)
        ?? h3Font
    static let h5Font: NSFont = NSFontManager.shared.font(withFamily: Typography.sansFamily, traits: [], weight: 8, size: TypeScale.listRow)
        ?? Typography.nsSans(TypeScale.listRow)
    static let h6Font: NSFont = NSFontManager.shared.font(withFamily: Typography.sansFamily, traits: [], weight: 8, size: TypeScale.ui)
        ?? Typography.nsSans(TypeScale.ui)

    static let h1Paragraph: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.minimumLineHeight = 30
        style.maximumLineHeight = 30
        return style
    }()

    static let h2Paragraph: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.minimumLineHeight = 26
        style.maximumLineHeight = 26
        return style
    }()

    public static func baseAttributes(for kind: FfiBlockKind) -> [NSAttributedString.Key: Any] {
        switch kind {
        case let .heading(level):
            switch level {
            case 1:
                return [
                    .font: h1Font,
                    .foregroundColor: Theme.nsTextStrong,
                    .paragraphStyle: h1Paragraph,
                    .kern: -0.3,
                ]
            case 2:
                return [
                    .font: h2Font,
                    .foregroundColor: Theme.nsTextStrong,
                    .paragraphStyle: h2Paragraph,
                    .kern: -0.2,
                ]
            case 3:
                return [
                    .font: h3Font,
                    .foregroundColor: Theme.nsTextStrong,
                    .paragraphStyle: paragraph,
                    .baselineOffset: baselineOffset,
                ]
            case 4:
                return [
                    .font: h4Font,
                    .foregroundColor: Theme.nsTextSecondary,
                    .paragraphStyle: paragraph,
                    .baselineOffset: baselineOffset,
                ]
            case 5:
                return [
                    .font: h5Font,
                    .foregroundColor: Theme.nsTextSecondary,
                    .paragraphStyle: paragraph,
                    .baselineOffset: baselineOffset,
                ]
            default:
                return [
                    .font: h6Font,
                    .foregroundColor: Theme.nsTextTertiary,
                    .paragraphStyle: paragraph,
                    .baselineOffset: baselineOffset,
                ]
            }
        case .quote:
            return [
                .font: font,
                .foregroundColor: Theme.nsTextSecondary,
                .paragraphStyle: paragraph,
                .baselineOffset: baselineOffset,
            ]
        case .paragraph, .codeBlock, .divider:
            return editingAttributes
        }
    }

    public static func display(
        _ runs: [DisplayRun],
        closed: Bool,
        kind: FfiBlockKind = .paragraph,
        findMatches: [FfiPageMatch] = [],
        activeFindOrdinal: Int? = nil
    ) -> NSAttributedString {
        let result = NSMutableAttributedString()
        let base = baseAttributes(for: kind)
        let isHeading: Bool = if case .heading = kind { true } else { false }
        for run in runs {
            let attributes = base.merging(runAttributes(run.style, display: run.display, inHeading: isHeading, closed: closed)) { $1 }
            result.append(NSAttributedString(string: run.display, attributes: attributes))
        }
        let shown = result.string
        for (ordinal, match) in findMatches.enumerated() {
            let start = TextOffsets.utf16(fromScalar: Int(match.start), in: shown)
            let end = TextOffsets.utf16(fromScalar: Int(match.start + match.len), in: shown)
            guard end > start, end <= (shown as NSString).length else { continue }
            result.addAttributes(findAttributes(isActive: activeFindOrdinal == ordinal), range: NSRange(location: start, length: end - start))
        }
        return result
    }

    static func runAttributes(_ style: RunStyle, display: String, inHeading: Bool, closed: Bool) -> [NSAttributedString.Key: Any] {
        var attributes: [NSAttributedString.Key: Any] = [:]
        switch style {
        case .plain:
            break
        case .code:
            attributes.merge(codeAttributes) { $1 }
        case .bracket:
            attributes.merge(BlockStyle.attributes(for: .bracket)) { $1 }
        case .bold:
            if !inHeading {
                attributes.merge(boldAttributes) { $1 }
            }
        case .italic:
            attributes.merge(italicAttributes) { $1 }
        case .strike:
            attributes.merge(strikeAttributes) { $1 }
        case .highlight:
            attributes.merge(highlightAttributes) { $1 }
        case let .externalLink(url):
            attributes.merge(externalLinkAttributes) { $1 }
            attributes[.pithExternalURL] = url
        case let .link(pageId, deleted), let .tag(pageId, deleted):
            if deleted {
                attributes.merge(closedAttributes) { $1 }
                if let pageId {
                    attributes[.pithPageId] = pageId
                    attributes[.pithDeletedPageTitle] = display
                }
            } else {
                attributes[.foregroundColor] = style.isTag ? Theme.nsTag : Theme.nsLink
                attributes[.pithPageId] = pageId
            }
        case let .blockRef(blockId):
            attributes.merge(blockRefAttributes) { $1 }
            attributes[.pithBlockRefId] = blockId
        }
        if closed {
            attributes.merge(closedAttributes) { $1 }
        }
        return attributes
    }

    static func findAttributes(isActive: Bool) -> [NSAttributedString.Key: Any] {
        guard isActive else { return [.backgroundColor: Theme.nsSelection] }
        return [.backgroundColor: Theme.nsAccent.withAlphaComponent(0.45), .foregroundColor: Theme.nsTextStrong]
    }

    static let closedAttributes: [NSAttributedString.Key: Any] = [
        .foregroundColor: Theme.nsClosedText,
        .strikethroughStyle: NSUnderlineStyle.single.rawValue,
        .strikethroughColor: Theme.nsClosedStrike,
    ]
}

public struct DocumentLook: Equatable {
    public let kind: FfiBlockKind
    public let closed: Bool
    public let depth: UInt32
    public let runs: [FfiDocumentRun]
    public let lines: [FfiDocumentLine]
    public let tables: [FfiDocumentTable]
    public let diagrams: [FfiDocumentDiagram]
    public let images: [FfiDocumentImage]

    public init(_ paragraph: FfiDocumentParagraph) {
        self.init(
            kind: paragraph.kind, taskState: paragraph.taskState, depth: paragraph.depth,
            runs: paragraph.runs, lines: paragraph.lines, tables: paragraph.tables,
            diagrams: paragraph.diagrams, images: paragraph.images
        )
    }

    public init(_ style: FfiDocumentParagraphStyle) {
        self.init(
            kind: style.kind, taskState: style.taskState, depth: style.depth,
            runs: style.runs, lines: style.lines, tables: style.tables,
            diagrams: style.diagrams, images: style.images
        )
    }

    private init(
        kind: FfiBlockKind, taskState: String?, depth: UInt32, runs: [FfiDocumentRun],
        lines: [FfiDocumentLine], tables: [FfiDocumentTable], diagrams: [FfiDocumentDiagram],
        images: [FfiDocumentImage]
    ) {
        self.kind = kind
        closed = taskState.flatMap(TaskStatus.init(state:))?.isClosed == true
        self.depth = depth
        self.runs = runs
        self.lines = lines
        self.tables = tables
        self.diagrams = diagrams
        self.images = images
    }
}

public enum DocumentLayout {
    public static let nestIndent: CGFloat = 16
    public static let wrapIndent: CGFloat = 12
    public static let quoteInset: CGFloat = 16
    public static let quoteBarWidth: CGFloat = 3
    public static let codeInset: CGFloat = 14
    public static let codePanelPadding: CGFloat = 4
    public static let codeBlockVerticalPadding: CGFloat = 8
    public static let codePanelRadius: CGFloat = 8
    public static let codeLineHeight: CGFloat = 21
    public static let bulletDiameter = OutlineMetrics.bulletDiameter
    public static let minimumLines: CGFloat = 3
    public static let tableRowHeight: CGFloat = 32
    public static let tableCellPadding: CGFloat = 10
    public static let tableMinimumColumn: CGFloat = 48
    public static let collapsedLineHeight: CGFloat = 0.01
}

public struct DocumentRendering {
    public let width: CGFloat
    public let diagram: (String) -> MermaidRenderer.Outcome?
    public let image: ((String) -> NSImage?)?

    public init(
        width: CGFloat,
        diagram: @escaping (String) -> MermaidRenderer.Outcome?,
        image: ((String) -> NSImage?)? = nil
    ) {
        self.width = width
        self.diagram = diagram
        self.image = image
    }
}

public enum DocumentStyle {
    private static let quoteParagraph: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.minimumLineHeight = BlockStyle.lineHeight
        style.maximumLineHeight = BlockStyle.lineHeight
        style.firstLineHeadIndent = DocumentLayout.quoteInset
        style.headIndent = DocumentLayout.quoteInset
        return style
    }()

    private static let codeParagraph: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.minimumLineHeight = DocumentLayout.codeLineHeight
        style.maximumLineHeight = DocumentLayout.codeLineHeight
        style.firstLineHeadIndent = DocumentLayout.codeInset
        style.headIndent = DocumentLayout.codeInset
        style.tailIndent = -DocumentLayout.codeInset
        return style
    }()

    private static func indentedParagraph(base: NSParagraphStyle, depth: UInt32) -> NSParagraphStyle {
        guard depth > 0 else { return base }
        let mutable = (base.mutableCopy() as? NSMutableParagraphStyle) ?? NSMutableParagraphStyle()
        let indent = CGFloat(depth) * DocumentLayout.nestIndent
        mutable.firstLineHeadIndent = indent
        mutable.headIndent = indent + DocumentLayout.wrapIndent
        return mutable
    }

    public static func baseAttributes(for kind: FfiBlockKind, depth: UInt32) -> [NSAttributedString.Key: Any] {
        var attrs = BlockStyle.baseAttributes(for: .paragraph)
        switch kind {
        case let .codeBlock(language, _):
            attrs = [
                .font: BlockStyle.codeAttributes[.font] ?? BlockStyle.font,
                .foregroundColor: Theme.nsSyntaxPlain,
                .paragraphStyle: indentedParagraph(base: codeParagraph, depth: depth),
                .pithBlockDecoration: BlockDecoration.code.rawValue,
            ]
            if let language, !language.isEmpty {
                attrs[.pithCodeLanguage] = language
            }
        case .divider:
            attrs[.pithBlockDecoration] = BlockDecoration.divider.rawValue
            if depth > 0, let baseStyle = attrs[.paragraphStyle] as? NSParagraphStyle {
                attrs[.paragraphStyle] = indentedParagraph(base: baseStyle, depth: depth)
            }
        case .paragraph, .heading, .quote:
            if depth > 0, let baseStyle = attrs[.paragraphStyle] as? NSParagraphStyle {
                attrs[.paragraphStyle] = indentedParagraph(base: baseStyle, depth: depth)
            }
        }
        return attrs
    }

    static func lineAttributes(for kind: FfiLineKind, depth: UInt32) -> [NSAttributedString.Key: Any] {
        switch kind {
        case let .heading(level):
            var attrs = BlockStyle.baseAttributes(for: .heading(level: level))
            if let baseStyle = attrs[.paragraphStyle] as? NSParagraphStyle {
                let styled = (indentedParagraph(base: baseStyle, depth: depth).mutableCopy() as? NSMutableParagraphStyle) ?? NSMutableParagraphStyle()
                if depth == 0 {
                    styled.paragraphSpacingBefore = headingSpacingBefore(level: level)
                }
                attrs[.paragraphStyle] = styled
            }
            return attrs
        case .quote:
            var attrs = BlockStyle.baseAttributes(for: .quote)
            attrs[.paragraphStyle] = indentedParagraph(base: quoteParagraph, depth: depth)
            attrs[.pithBlockDecoration] = BlockDecoration.quote.rawValue
            return attrs
        case .listItem:
            return [:]
        }
    }

    struct ListMarkerLayout: Equatable {
        let firstLineIndent: CGFloat
        let textIndent: CGFloat
        let gapKern: CGFloat
    }

    static func listMarkerLayout(level: UInt8, step: CGFloat, glyphWidth: CGFloat, markerWidth: CGFloat, ordered: Bool) -> ListMarkerLayout {
        let start = CGFloat(level) * step
        let markerStart = ordered ? start : start + (OutlineMetrics.markerWidth - glyphWidth) / 2
        let textIndent = max(start + OutlineMetrics.textInset, markerStart + markerWidth)
        return ListMarkerLayout(firstLineIndent: markerStart, textIndent: textIndent, gapKern: textIndent - markerStart - markerWidth)
    }

    private static func headingSpacingBefore(level: UInt8) -> CGFloat {
        switch level {
        case 1: return 12
        case 2: return 10
        case 3: return 8
        default: return 4
        }
    }

    private static func applyListItem(
        line: NSRange,
        level: UInt8,
        indent: Int,
        marker: Int,
        ordered: Bool,
        checked: Bool?,
        activeLine: NSRange?,
        step: CGFloat,
        in storage: NSTextStorage
    ) {
        let text = storage.string as NSString
        guard marker > 0, indent + marker <= line.length else { return }
        if indent > 0 {
            storage.addAttribute(.pithHidden, value: true, range: NSRange(location: line.location, length: indent))
        }
        let markerRange = NSRange(location: line.location + indent, length: marker)
        let font = BlockStyle.font
        let hideCheckboxSyntax = checked != nil && !reveals(activeLine, markerRange) && marker >= 6
        let visibleMarkerRange = hideCheckboxSyntax ? NSRange(location: markerRange.location, length: 2) : markerRange
        let markerWidth = text.substring(with: visibleMarkerRange).size(withAttributes: [.font: font]).width
        let glyphWidth = ordered ? markerWidth : text.substring(with: NSRange(location: markerRange.location, length: 1)).size(withAttributes: [.font: font]).width
        let layout = listMarkerLayout(level: level, step: step, glyphWidth: glyphWidth, markerWidth: markerWidth, ordered: ordered)
        let style = (BlockStyle.paragraph.mutableCopy() as? NSMutableParagraphStyle) ?? NSMutableParagraphStyle()
        style.firstLineHeadIndent = layout.firstLineIndent
        style.headIndent = layout.textIndent
        storage.addAttribute(.paragraphStyle, value: style, range: line)
        storage.addAttribute(.kern, value: layout.gapKern, range: NSRange(location: NSMaxRange(visibleMarkerRange) - 1, length: 1))
        if let checked {
            if hideCheckboxSyntax {
                storage.addAttribute(.pithHidden, value: true, range: NSRange(location: markerRange.location + 2, length: marker - 2))
            }
            storage.addAttributes(
                [.foregroundColor: NSColor.clear, .pithCheckbox: checked],
                range: NSRange(location: markerRange.location, length: 1)
            )
            if checked {
                let bodyStart = NSMaxRange(markerRange)
                let bodyLen = NSMaxRange(line) - bodyStart
                if bodyLen > 0 {
                    storage.addAttributes(BlockStyle.closedAttributes, range: NSRange(location: bodyStart, length: bodyLen))
                }
            }
        } else if !ordered {
            storage.addAttributes(
                [.foregroundColor: NSColor.clear, .pithBullet: BulletShape(level: Int(level)).rawValue],
                range: NSRange(location: markerRange.location, length: 1)
            )
        }
    }

    public static func applyParagraph(
        _ look: DocumentLook,
        to storage: NSTextStorage,
        paragraphRange: NSRange,
        activeLine: NSRange?,
        findMatches: [(startUTF16: Int, lengthUTF16: Int, isActive: Bool)] = [],
        rendering: DocumentRendering? = nil
    ) {
        guard paragraphRange.location >= 0,
              paragraphRange.location + paragraphRange.length <= storage.length else { return }

        let depth = look.depth
        let closed = look.closed
        let base = baseAttributes(for: look.kind, depth: depth)

        storage.setAttributes(base, range: paragraphRange)
        if paragraphRange.length == 0 {
            return
        }

        let segment = (storage.string as NSString).substring(with: paragraphRange)
        let utf16 = utf16Offsets(for: look, in: segment)
        var headingRanges: [NSRange] = []
        for line in look.lines {
            let start = utf16(line.start)
            let end = utf16(line.start + line.len)
            let lineRange = NSRange(location: paragraphRange.location + start, length: max(end - start, 0))
            guard lineRange.location + lineRange.length <= storage.length else { continue }
            switch line.kind {
            case let .listItem(level, indent, marker, ordered, checked):
                let markerEnd = utf16(line.start + indent + marker)
                let indentEnd = utf16(line.start + indent)
                applyListItem(
                    line: lineRange,
                    level: level,
                    indent: indentEnd - start,
                    marker: markerEnd - indentEnd,
                    ordered: ordered,
                    checked: checked,
                    activeLine: activeLine,
                    step: rendering.map { OutlineMetrics.indentStep(contentWidth: $0.width) } ?? OutlineMetrics.indent,
                    in: storage
                )
            case .heading:
                storage.addAttributes(lineAttributes(for: line.kind, depth: depth), range: lineRange)
                headingRanges.append(lineRange)
            case .quote:
                storage.addAttributes(lineAttributes(for: line.kind, depth: depth), range: lineRange)
            }
        }
        for run in look.runs {
            let localStart = utf16(run.start)
            let localEnd = utf16(run.start + run.len)
            guard localEnd > localStart else { continue }
            let runRange = NSRange(location: paragraphRange.location + localStart, length: localEnd - localStart)
            guard runRange.location + runRange.length <= storage.length else { continue }

            if case .bullet = run.style {
                continue
            }
            if run.hiddenWhenInactive && !reveals(activeLine, runRange) {
                storage.addAttribute(.pithHidden, value: true, range: runRange)
                if case .codeBlock = look.kind,
                   runRange.location > paragraphRange.location,
                   (storage.string as NSString).character(at: runRange.location - 1) == 0x0A {
                    storage.addAttribute(.pithHidden, value: true, range: NSRange(location: runRange.location - 1, length: 1))
                }
                continue
            }

            if case .codeBlock = look.kind, case .code = run.style {
                continue
            }

            let isHeading = headingRanges.contains { NSIntersectionRange($0, runRange).length > 0 }
            let display = (storage.string as NSString).substring(with: runRange)
            if case .code = run.style, display.contains("\n") {
                applyEmbeddedCodeBlock(
                    display: display,
                    runRange: runRange,
                    depth: depth,
                    activeLine: activeLine,
                    in: storage
                )
                continue
            }
            let attrs = BlockStyle.runAttributes(RunStyle(run.style), display: display, inHeading: isHeading, closed: closed)
            if !attrs.isEmpty {
                storage.addAttributes(attrs, range: runRange)
            }
        }

        if case let .codeBlock(language, _) = look.kind {
            let codeRuns = look.runs.filter { $0.style == .code }
            if let first = codeRuns.first, let last = codeRuns.last {
                let start = utf16(first.start)
                let end = utf16(last.start + last.len)
                if end > start {
                    let bodyRange = NSRange(location: paragraphRange.location + start, length: end - start)
                    CodeHighlighter.apply(to: storage, range: bodyRange, language: language)
                }
            }
        }

        for match in findMatches {
            let matchRange = NSRange(location: match.startUTF16, length: match.lengthUTF16)
            guard matchRange.location >= paragraphRange.location,
                  matchRange.location + matchRange.length <= paragraphRange.location + paragraphRange.length,
                  matchRange.length > 0 else { continue }
            storage.addAttributes(BlockStyle.findAttributes(isActive: match.isActive), range: matchRange)
        }

        guard let rendering else { return }
        func storageRange(start: UInt32, len: UInt32) -> NSRange? {
            let from = utf16(start)
            let to = utf16(start + len)
            let range = NSRange(location: paragraphRange.location + from, length: to - from)
            return range.length > 0 && !reveals(activeLine, range) ? range : nil
        }
        for table in look.tables {
            if let range = storageRange(start: table.start, len: table.len) {
                replace(range, with: .table(table, width: rendering.width), in: storage)
            }
        }
        for diagram in look.diagrams {
            if let range = storageRange(start: diagram.start, len: diagram.len),
               let outcome = rendering.diagram(diagram.source) {
                replace(range, with: .diagram(outcome, width: rendering.width), in: storage)
            }
        }
        if let loadImage = rendering.image {
            for image in look.images {
                if let range = storageRange(start: image.start, len: image.len) {
                    if let loaded = loadImage(image.src) {
                        replace(range, with: .image(loaded, width: rendering.width), in: storage)
                    } else if !image.alt.isEmpty {
                        replace(range, with: .imageAlt(image.alt), in: storage)
                    }
                }
            }
        }
    }

    private static func applyEmbeddedCodeBlock(
        display: String,
        runRange: NSRange,
        depth: UInt32,
        activeLine: NSRange?,
        in storage: NSTextStorage
    ) {
        let ns = display as NSString
        let firstNewline = ns.range(of: "\n")
        let inactive = !reveals(activeLine, runRange)
        let firstLine = firstNewline.location != NSNotFound ? ns.substring(to: firstNewline.location).trimmingCharacters(in: .whitespaces) : ""
        let isLanguageLine = firstNewline.location != NSNotFound
            && !firstLine.contains(" ")
            && firstLine.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) || $0 == "_" || $0 == "-" || $0 == "+" || $0 == "#" || $0 == "." }
        let language: String? = isLanguageLine && !firstLine.isEmpty ? firstLine : nil
        let bodyOffset = isLanguageLine ? firstNewline.location + 1 : 0
        var bodyEnd = runRange.length
        if inactive, bodyEnd > bodyOffset, ns.character(at: bodyEnd - 1) == 0x0A {
            storage.addAttribute(.pithHidden, value: true, range: NSRange(location: runRange.location + bodyEnd - 1, length: 1))
            bodyEnd -= 1
        }
        if inactive, bodyOffset > 0 {
            storage.addAttribute(.pithHidden, value: true, range: NSRange(location: runRange.location, length: bodyOffset))
        }
        guard bodyEnd > bodyOffset else { return }
        let bodyRange = NSRange(location: runRange.location + bodyOffset, length: bodyEnd - bodyOffset)
        let fullText = storage.string as NSString
        let firstLineStart = fullText.lineRange(for: NSRange(location: runRange.location, length: 0)).location
        let fullBlockRange = NSRange(location: firstLineStart, length: NSMaxRange(runRange) - firstLineStart)
        let baseCodeStyle = indentedParagraph(base: codeParagraph, depth: depth)
        let firstCodeStyle = (baseCodeStyle.mutableCopy() as? NSMutableParagraphStyle) ?? NSMutableParagraphStyle()
        firstCodeStyle.paragraphSpacingBefore = 18

        var attrs: [NSAttributedString.Key: Any] = [
            .font: BlockStyle.codeAttributes[.font] ?? BlockStyle.font,
            .foregroundColor: Theme.nsSyntaxPlain,
            .paragraphStyle: baseCodeStyle,
            .pithBlockDecoration: BlockDecoration.code.rawValue,
        ]
        if let language {
            attrs[.pithCodeLanguage] = language
        }
        storage.removeAttribute(.backgroundColor, range: fullBlockRange)
        storage.addAttributes(attrs, range: fullBlockRange)
        let firstBodyLine = fullText.lineRange(for: NSRange(location: firstLineStart, length: 0))
        storage.addAttribute(.paragraphStyle, value: firstCodeStyle, range: firstBodyLine)
        if bodyRange.location > firstLineStart {
            let bodyFirstLine = fullText.lineRange(for: NSRange(location: bodyRange.location, length: 0))
            storage.addAttribute(.paragraphStyle, value: firstCodeStyle, range: bodyFirstLine)
        }
        CodeHighlighter.apply(to: storage, range: bodyRange, language: language)
    }

    private static func utf16Offsets(for look: DocumentLook, in segment: String) -> (UInt32) -> Int {
        var scalars: Set<UInt32> = []
        for line in look.lines {
            scalars.formUnion([line.start, line.start + line.len])
            if case let .listItem(_, indent, marker, _, _) = line.kind {
                scalars.formUnion([line.start + indent, line.start + indent + marker])
            }
        }
        for run in look.runs { scalars.formUnion([run.start, run.start + run.len]) }
        for table in look.tables { scalars.formUnion([table.start, table.start + table.len]) }
        for diagram in look.diagrams { scalars.formUnion([diagram.start, diagram.start + diagram.len]) }
        for image in look.images { scalars.formUnion([image.start, image.start + image.len]) }
        let sorted = scalars.sorted()
        let converted = TextOffsets.utf16(fromAscendingScalars: sorted.map(Int.init), in: segment)
        let table = Dictionary(uniqueKeysWithValues: zip(sorted, converted))
        return { scalar in table[scalar] ?? TextOffsets.utf16(fromScalar: Int(scalar), in: segment) }
    }

    private static func replace(_ range: NSRange, with replacement: BlockReplacement, in storage: NSTextStorage) {
        storage.removeAttribute(.backgroundColor, range: range)
        storage.addAttribute(.pithReplacement, value: replacement, range: range)
        let text = storage.string as NSString
        var location = range.location
        var first = true
        while location < NSMaxRange(range) {
            let line = text.lineRange(for: NSRange(location: location, length: 0))
            var contentEnd = NSMaxRange(line)
            if contentEnd > line.location, text.character(at: contentEnd - 1) == 0x0A {
                contentEnd -= 1
            }
            let content = NSIntersectionRange(NSRange(location: line.location, length: contentEnd - line.location), range)
            if content.length > 0 {
                storage.addAttribute(.pithHidden, value: true, range: content)
            }
            let style = NSMutableParagraphStyle()
            style.minimumLineHeight = first ? replacement.height : DocumentLayout.collapsedLineHeight
            style.maximumLineHeight = first ? replacement.height : DocumentLayout.collapsedLineHeight
            storage.addAttribute(.paragraphStyle, value: style, range: line)
            first = false
            location = NSMaxRange(line)
        }
    }

    public static func reveals(_ activeLine: NSRange?, _ run: NSRange) -> Bool {
        guard let activeLine else { return false }
        return run.location <= activeLine.location + activeLine.length && run.location + run.length >= activeLine.location
    }

    public static func caretLine(at location: Int, in text: String) -> NSRange {
        let ns = text as NSString
        let clamped = min(max(location, 0), ns.length)
        var start = clamped
        while start > 0, ns.character(at: start - 1) != 0x0A {
            start -= 1
        }
        var end = clamped
        while end < ns.length, ns.character(at: end) != 0x0A {
            end += 1
        }
        return NSRange(location: start, length: end - start)
    }
}
