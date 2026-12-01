import AppKit
@testable import PithMacApp
import PithCore
import PithMacCore
import XCTest

@MainActor
final class DocumentListLayoutTests: XCTestCase {
    func testListItemsUseTheBlockPageBulletColumnGapAndNestingStep() throws {
        let graph = try PithGraph.openInMemory()
        let text = "- Write first\n  - edit later once the first draft has settled and the argument is clear"
        let look = DocumentLook(try graph.styleDocumentParagraph(segment: text, depth: 0))
        let view = DocumentTextView(frame: NSRect(x: 0, y: 0, width: 300, height: 400))
        let storage = try XCTUnwrap(view.textStorage)
        storage.setAttributedString(NSAttributedString(string: text))
        DocumentStyle.applyParagraph(look, to: storage, paragraphRange: NSRange(location: 0, length: storage.length), activeLine: nil)
        let layout = try XCTUnwrap(view.layoutManager)
        let container = try XCTUnwrap(view.textContainer)
        layout.ensureLayout(for: container)
        let padding = container.lineFragmentPadding

        func x(_ character: Int) -> CGFloat {
            let glyph = layout.glyphIndexForCharacter(at: character)
            return layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).minX + layout.location(forGlyphAt: glyph).x
        }
        func centre(_ character: Int) -> CGFloat {
            let glyphs = layout.glyphRange(forCharacterRange: NSRange(location: character, length: 1), actualCharacterRange: nil)
            return layout.boundingRect(forGlyphRange: glyphs, in: container).midX
        }
        func line(_ character: Int) -> CGFloat {
            layout.lineFragmentRect(forGlyphAt: layout.glyphIndexForCharacter(at: character), effectiveRange: nil).minY
        }

        XCTAssertEqual(centre(0), padding + 9, accuracy: 0.01)
        XCTAssertEqual(x(2), padding + 26, accuracy: 0.01)
        XCTAssertEqual(centre(16), padding + 24 + 9, accuracy: 0.01)
        let textStart = x(18)
        XCTAssertEqual(textStart, padding + 24 + 26, accuracy: 0.01)
        let wrapped = try XCTUnwrap((18..<storage.length).first { line($0) > line(18) })
        XCTAssertEqual(x(wrapped), textStart, accuracy: 0.5)
        XCTAssertEqual(line(16), line(18))
    }
}
