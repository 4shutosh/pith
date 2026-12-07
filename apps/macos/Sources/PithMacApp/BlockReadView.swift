import AppKit
import PithCore
import PithMacCore
import SwiftUI

@MainActor
enum BlockTextHitTester {
    private static let storage = NSTextStorage()
    private static let layout = NSLayoutManager()
    private static let container: NSTextContainer = {
        let container = NSTextContainer(size: NSSize(width: BlockStyle.fallbackWidth, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        return container
    }()

    static func characterIndex(at point: CGPoint, in attributed: NSAttributedString, width: CGFloat) -> Int {
        guard attributed.length > 0 else { return 0 }
        storage.setAttributedString(attributed)
        container.containerSize = NSSize(width: max(width, 1), height: .greatestFiniteMagnitude)
        layout.ensureLayout(for: container)
        var fraction: CGFloat = 0
        let glyph = layout.glyphIndex(for: point, in: container, fractionOfDistanceThroughGlyph: &fraction)
        let charIndex = layout.characterIndexForGlyph(at: glyph)
        let advance = fraction >= 0.5 ? 1 : 0
        return min(charIndex + advance, attributed.length)
    }
}

enum BlockLinkURL {
    static func url(pageId: String) -> URL? {
        var components = URLComponents()
        components.scheme = "pith-link"
        components.host = "page"
        components.path = "/\(pageId)"
        return components.url
    }

    static func url(deletedPageId: String, title: String) -> URL? {
        var components = URLComponents()
        components.scheme = "pith-link"
        components.host = "restore"
        components.path = "/\(deletedPageId)"
        components.queryItems = [URLQueryItem(name: "title", value: title)]
        return components.url
    }

    static func url(blockId: String) -> URL? {
        var components = URLComponents()
        components.scheme = "pith-link"
        components.host = "block"
        components.path = "/\(blockId)"
        return components.url
    }

    static func parse(_ url: URL) -> Action? {
        guard url.scheme == "pith-link" else { return nil }
        let id = String(url.path.dropFirst())
        guard !id.isEmpty else { return nil }
        switch url.host {
        case "page":
            return .page(id)
        case "block":
            return .block(id)
        case "restore":
            let title = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?
                .first(where: { $0.name == "title" })?
                .value ?? ""
            return .restore(id, title)
        default:
            return nil
        }
    }

    enum Action {
        case page(String)
        case block(String)
        case restore(String, String)
    }
}

struct BlockReadView: View, Equatable {
    let runs: [DisplayRun]
    let closed: Bool
    let kind: FfiBlockKind
    let findMatches: [FfiPageMatch]
    let activeFindOrdinal: Int?
    let accent: AccentPalette
    let minHeight: CGFloat
    let availableWidth: CGFloat
    let onActivate: (Int) -> Void
    let onShiftClick: () -> Void

    static func == (lhs: BlockReadView, rhs: BlockReadView) -> Bool {
        lhs.runs == rhs.runs
            && lhs.closed == rhs.closed
            && lhs.kind == rhs.kind
            && lhs.findMatches == rhs.findMatches
            && lhs.activeFindOrdinal == rhs.activeFindOrdinal
            && lhs.accent == rhs.accent
            && lhs.minHeight == rhs.minHeight
            && lhs.availableWidth == rhs.availableWidth
    }

    private static let h1Font = Typography.ui(TypeScale.sectionTitle, .bold)
    private static let h2Font = Typography.ui(TypeScale.searchInput, .bold)
    private static let h3Font = Typography.ui(TypeScale.block, .bold)
    private static let h4Font = Typography.ui(TypeScale.block, .semibold)
    private static let bodyFont = Typography.ui(TypeScale.block)
    private static let boldFont = Typography.ui(TypeScale.block, .bold)
    private static let italicFont = Typography.ui(TypeScale.block).italic()
    private static let codeFont = Typography.mono(TypeScale.code)

    private static let h1GlyphHeight: CGFloat = {
        let font = NSFontManager.shared.convert(Typography.nsSans(TypeScale.sectionTitle), toHaveTrait: .boldFontMask)
        return ceil(font.ascender - font.descender + font.leading)
    }()

    private static let h2GlyphHeight: CGFloat = {
        let font = NSFontManager.shared.convert(Typography.nsSans(TypeScale.searchInput), toHaveTrait: .boldFontMask)
        return ceil(font.ascender - font.descender + font.leading)
    }()

    private var lineHeight: CGFloat {
        switch kind {
        case let .heading(level):
            return level == 1 ? 30 : (level == 2 ? 26 : BlockStyle.lineHeight)
        default:
            return BlockStyle.lineHeight
        }
    }

    private var glyphHeight: CGFloat {
        switch kind {
        case let .heading(level):
            return level == 1 ? Self.h1GlyphHeight : (level == 2 ? Self.h2GlyphHeight : BlockStyle.glyphHeight)
        default:
            return BlockStyle.glyphHeight
        }
    }

    private var extraLeading: CGFloat {
        max(0, lineHeight - glyphHeight)
    }

    private var baseFont: Font {
        switch kind {
        case let .heading(level):
            switch level {
            case 1: return Self.h1Font
            case 2: return Self.h2Font
            case 3: return Self.h3Font
            default: return Self.h4Font
            }
        default:
            return Self.bodyFont
        }
    }

    private var baseColor: Color {
        switch kind {
        case let .heading(level):
            return level <= 3 ? Theme.textStrong : Theme.textSecondary
        case .quote:
            return Theme.textSecondary
        case .paragraph, .codeBlock, .divider:
            return Theme.textPrimary
        }
    }

    private var baseKern: CGFloat? {
        switch kind {
        case let .heading(level):
            return level == 1 ? -0.3 : (level == 2 ? -0.2 : nil)
        default:
            return nil
        }
    }

    private var attributed: AttributedString {
        var result = AttributedString()
        let isHeading: Bool = if case .heading = kind { true } else { false }
        let defaultFont = baseFont
        let defaultColor = baseColor
        let defaultKern = baseKern

        for run in runs where !run.display.isEmpty {
            var segment = AttributedString(run.display)
            segment.font = defaultFont
            segment.foregroundColor = defaultColor
            if let defaultKern {
                segment.kern = defaultKern
            }

            switch run.style {
            case .plain:
                break
            case .code:
                segment.font = Self.codeFont
                segment.foregroundColor = Theme.codeText
                segment.backgroundColor = Theme.codeBg
            case .bracket:
                segment.foregroundColor = Theme.bullet
            case .bold:
                if !isHeading {
                    segment.font = Self.boldFont
                    segment.foregroundColor = Theme.textStrong
                }
            case .italic:
                if !isHeading {
                    segment.font = Self.italicFont
                }
            case .strike:
                segment.strikethroughStyle = Text.LineStyle(pattern: .solid, color: Theme.bullet)
                segment.foregroundColor = Theme.textSecondary
            case .highlight:
                segment.backgroundColor = Theme.selection
                segment.foregroundColor = Theme.textStrong
            case let .externalLink(raw):
                segment.foregroundColor = Theme.link
                segment.underlineStyle = Text.LineStyle(pattern: .solid, color: Theme.link.opacity(0.45))
                if let url = URL(string: raw) {
                    segment.link = url
                }
            case let .link(pageId, deleted):
                if deleted {
                    segment.foregroundColor = Theme.textTertiary
                    segment.strikethroughStyle = Text.LineStyle(pattern: .solid, color: Theme.bullet)
                    if let pageId, let url = BlockLinkURL.url(deletedPageId: pageId, title: run.display) {
                        segment.link = url
                    }
                } else {
                    segment.foregroundColor = Theme.link
                    if let pageId, let url = BlockLinkURL.url(pageId: pageId) {
                        segment.link = url
                    }
                }
            case let .tag(pageId, deleted):
                if deleted {
                    segment.foregroundColor = Theme.textTertiary
                    segment.strikethroughStyle = Text.LineStyle(pattern: .solid, color: Theme.bullet)
                    if let pageId, let url = BlockLinkURL.url(deletedPageId: pageId, title: run.display) {
                        segment.link = url
                    }
                } else {
                    segment.foregroundColor = Theme.tag
                    if let pageId, let url = BlockLinkURL.url(pageId: pageId) {
                        segment.link = url
                    }
                }
            case let .blockRef(blockId):
                segment.underlineStyle = Text.LineStyle(pattern: .dash, color: Theme.bullet)
                if let url = BlockLinkURL.url(blockId: blockId) {
                    segment.link = url
                }
            }

            if closed {
                segment.foregroundColor = Theme.textTertiary
                segment.strikethroughStyle = Text.LineStyle(pattern: .solid, color: Theme.bullet)
            }

            result.append(segment)
        }

        if !findMatches.isEmpty {
            let shown = String(result.characters)
            let scalars = shown.unicodeScalars
            for (ordinal, match) in findMatches.enumerated() {
                let startOffset = Int(match.start)
                let endOffset = Int(match.start + match.len)
                guard endOffset > startOffset,
                      let startScalar = scalars.index(scalars.startIndex, offsetBy: startOffset, limitedBy: scalars.endIndex),
                      let endScalar = scalars.index(scalars.startIndex, offsetBy: endOffset, limitedBy: scalars.endIndex),
                      let attrStart = AttributedString.Index(startScalar, within: result),
                      let attrEnd = AttributedString.Index(endScalar, within: result) else {
                    continue
                }
                let range = attrStart..<attrEnd
                if activeFindOrdinal == ordinal {
                    result[range].backgroundColor = Theme.accent.opacity(0.45)
                    result[range].foregroundColor = Theme.textStrong
                } else {
                    result[range].backgroundColor = Theme.selection
                }
            }
        }

        return result
    }

    var body: some View {
        let topPad = (extraLeading / 2).rounded(.down)
        let bottomPad = extraLeading - topPad
        Text(attributed)
            .lineSpacing(extraLeading)
            .padding(.top, topPad)
            .padding(.bottom, bottomPad)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .topLeading)
            .contentShape(Rectangle())
            .cursor(.iBeam)
            .onTapGesture(coordinateSpace: .local) { location in
                if NSEvent.modifierFlags.contains(.shift) {
                    onShiftClick()
                    return
                }
                let ns = BlockStyle.display(
                    runs,
                    closed: closed,
                    kind: kind,
                    findMatches: findMatches,
                    activeFindOrdinal: activeFindOrdinal
                )
                let displayUTF16 = BlockTextHitTester.characterIndex(at: location, in: ns, width: availableWidth)
                let editUTF16 = BlockPresentation.editUTF16Offset(forDisplayUTF16: displayUTF16, in: runs)
                let editText = runs.map(\.source).joined()
                onActivate(TextOffsets.scalar(fromUTF16: editUTF16, in: editText))
            }
    }
}
