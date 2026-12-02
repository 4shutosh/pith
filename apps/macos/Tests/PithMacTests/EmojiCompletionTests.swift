import PithCore
import PithMacCore
import XCTest

@MainActor
final class EmojiCompletionTests: XCTestCase {
    private func makeController(_ graph: PithGraph) throws -> OutlinerController {
        let controller = try OutlinerController(graph: graph)
        controller.debounceNanoseconds = 60_000_000_000
        return controller
    }

    func testEmojiCompletionSuggestsAndInsertsGlyph() throws {
        let graph = try PithGraph.openInMemory()
        let controller = try makeController(graph)
        controller.ensureFirstBlockAndFocus()
        let id = try XCTUnwrap(controller.focusedBlockId)

        controller.updateDraft(blockId: id, text: "ship it :rock", isComposing: false, caret: 13)
        XCTAssertEqual(controller.completion?.context.kind, .emoji)
        XCTAssertEqual(controller.completion?.items.first?.label, ":rocket:")
        XCTAssertEqual(controller.completion?.items.first?.value, "🚀")

        controller.acceptCompletion()
        XCTAssertNil(controller.completion)
        XCTAssertEqual(controller.draftText, "ship it 🚀")
        XCTAssertEqual(controller.requestedCursorOffset, 9)
        XCTAssertEqual(controller.rows[0].renderedContent, "ship it 🚀")
    }

    func testEmojiCompletionDismissalStaysClosedUntilNextTrigger() throws {
        let graph = try PithGraph.openInMemory()
        let controller = try makeController(graph)
        controller.ensureFirstBlockAndFocus()
        let id = try XCTUnwrap(controller.focusedBlockId)

        controller.updateDraft(blockId: id, text: ":fir", isComposing: false, caret: 4)
        XCTAssertEqual(controller.completion?.context.kind, .emoji)
        controller.dismissCompletion()
        XCTAssertNil(controller.completion)

        controller.updateDraft(blockId: id, text: ":fire", isComposing: false, caret: 5)
        XCTAssertNil(controller.completion)

        controller.updateDraft(blockId: id, text: ":fire :ta", isComposing: false, caret: 9)
        XCTAssertEqual(controller.completion?.context.kind, .emoji)
        XCTAssertEqual(controller.completion?.items.first?.label, ":tada:")
    }

    func testExpandEmojiShortcodeThroughFfi() {
        let expanded = expandEmojiShortcode(text: "done :white_check_mark:", caret: 23)
        XCTAssertEqual(expanded, FfiTextEdit(text: "done ✅", caret: 6))

        let alias = expandEmojiShortcode(text: "nice :+1: work", caret: 9)
        XCTAssertEqual(alias, FfiTextEdit(text: "nice 👍 work", caret: 6))

        XCTAssertNil(expandEmojiShortcode(text: "key::fire:", caret: 10))
        XCTAssertNil(expandEmojiShortcode(text: ":not_real:", caret: 10))
    }
}
