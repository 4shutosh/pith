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

struct BlockReadView: View {
    let runs: [DisplayRun]
    let closed: Bool
    let kind: FfiBlockKind
    let findMatches: [FfiPageMatch]
    let activeFindOrdinal: Int?
    let minHeight: CGFloat
    let availableWidth: CGFloat
    let onActivate: (Int) -> Void
    let onShiftClick: () -> Void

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

    private var attributed: AttributedString {
        let ns = BlockStyle.display(
            runs,
            closed: closed,
            kind: kind,
            findMatches: findMatches,
            activeFindOrdinal: activeFindOrdinal
        )
        let mutable = NSMutableAttributedString(attributedString: ns)
        let full = NSRange(location: 0, length: mutable.length)
        mutable.removeAttribute(.baselineOffset, range: full)
        mutable.removeAttribute(.paragraphStyle, range: full)

        var linkColors: [(NSRange, NSColor)] = []
        mutable.enumerateAttributes(in: full) { attrs, range, _ in
            if let pageId = attrs[.pithPageId] as? String {
                if let deletedTitle = attrs[.pithDeletedPageTitle] as? String,
                   let url = BlockLinkURL.url(deletedPageId: pageId, title: deletedTitle) {
                    mutable.addAttribute(.link, value: url, range: range)
                } else if let url = BlockLinkURL.url(pageId: pageId) {
                    mutable.addAttribute(.link, value: url, range: range)
                }
                if let color = attrs[.foregroundColor] as? NSColor {
                    linkColors.append((range, color))
                }
            } else if let blockId = attrs[.pithBlockRefId] as? String,
                      let url = BlockLinkURL.url(blockId: blockId) {
                mutable.addAttribute(.link, value: url, range: range)
                if let color = attrs[.foregroundColor] as? NSColor {
                    linkColors.append((range, color))
                }
            } else if let raw = attrs[.pithExternalURL] as? String,
                      let url = URL(string: raw) {
                mutable.addAttribute(.link, value: url, range: range)
                if let color = attrs[.foregroundColor] as? NSColor {
                    linkColors.append((range, color))
                }
            }
        }

        var result = (try? AttributedString(mutable, including: \.appKit)) ?? AttributedString(mutable.string)
        for (nsRange, color) in linkColors {
            if let range = Range(nsRange, in: result) {
                result[range].foregroundColor = Color(nsColor: color)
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
