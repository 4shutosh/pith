import PithCore
import PithMacCore
import XCTest

@MainActor
final class ObservationTests: XCTestCase {
    private let setup = FfiTxMeta(writer: .user, actor: "setup", session: nil, summary: "seed", undoGroup: nil)

    private func seeded() throws -> (OutlinerController, [String]) {
        let graph = try PithGraph.openInMemory()
        let pageId = newId()
        var ops: [FfiOp] = [.createPage(id: pageId, title: "Notes", journalDay: nil, documentMode: false)]
        var ids: [String] = []
        var key: String?
        for line in ["alpha one", "beta", "alpha two alpha"] {
            let next = try orderKeyBetween(lower: key, upper: nil)
            let id = newId()
            ops.append(.insertBlock(id: id, pageId: pageId, parentId: nil, orderKey: next, content: line))
            ids.append(id)
            key = next
        }
        _ = try graph.applyOps(ops: ops, meta: setup)
        let controller = try OutlinerController(graph: graph)
        controller.selectPage(pageId)
        return (controller, ids)
    }

    func testMatchesAreIndexedPerBlockWithOrdinalsInsideTheBlock() throws {
        let (controller, ids) = try seeded()
        controller.openFind()
        controller.updateFindQuery("alpha")

        XCTAssertEqual(controller.find.matches(in: ids[0]).map(\.start), [0])
        XCTAssertEqual(controller.find.matches(in: ids[1]), [])
        XCTAssertEqual(controller.find.matches(in: ids[2]).map(\.start), [0, 10])
        XCTAssertEqual(controller.find.activeOrdinal(in: ids[0]), 0)
        XCTAssertNil(controller.find.activeOrdinal(in: ids[2]))

        controller.nextFindMatch()
        controller.nextFindMatch()
        XCTAssertNil(controller.find.activeOrdinal(in: ids[0]))
        XCTAssertEqual(controller.find.activeOrdinal(in: ids[2]), 1)

        controller.closeFind()
        XCTAssertEqual(controller.find.matches(in: ids[2]), [])
    }

    func testBlockReferenceSuggestionsArriveFromTheWorkerAndSkipTheEditedBlock() async throws {
        let (controller, ids) = try seeded()
        controller.focusBlock(ids[0])
        let text = "alpha one ((alpha"
        controller.updateDraft(blockId: ids[0], text: text, isComposing: false, caret: text.count)
        await controller.completionSettled()

        let suggested = try XCTUnwrap(controller.completion).items.map(\.value)
        XCTAssertEqual(suggested, [ids[2]])
    }

    func testABlockSuggestionThatArrivesAfterDismissIsDropped() async throws {
        let (controller, ids) = try seeded()
        controller.focusBlock(ids[1])
        let text = "see ((alpha"
        controller.updateDraft(blockId: ids[1], text: text, isComposing: false, caret: text.count)
        controller.dismissCompletion()
        await controller.completionSettled()

        XCTAssertNil(controller.completion)
    }
}
