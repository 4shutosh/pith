import AppKit
import PithCore
import PithMacCore
import XCTest
@testable import PithMacApp

@MainActor
final class SelectionExpandTests: XCTestCase {
    private let setup = FfiTxMeta(writer: .user, actor: "setup", session: nil, summary: "seed", undoGroup: nil)

    private func insert(_ graph: PithGraph, page: String, parent: String?, after: String?, _ text: String) throws -> (String, String) {
        let id = newId()
        let key = try orderKeyBetween(lower: after, upper: nil)
        _ = try graph.applyOps(ops: [.insertBlock(id: id, pageId: page, parentId: parent, orderKey: key, content: text)], meta: setup)
        return (id, key)
    }

    func testEachSelectAllWidensFromTheBlockToItsParentsToTheWholePage() throws {
        let graph = try PithGraph.openInMemory()
        let page = newId()
        _ = try graph.applyOps(ops: [.createPage(id: page, title: "Plan", journalDay: nil, documentMode: false)], meta: setup)
        let (project, projectKey) = try insert(graph, page: page, parent: nil, after: nil, "Project")
        let (phase, phaseKey) = try insert(graph, page: page, parent: project, after: nil, "Phase")
        let (step, _) = try insert(graph, page: page, parent: phase, after: nil, "Step")
        let (other, _) = try insert(graph, page: page, parent: project, after: phaseKey, "Other phase")
        let (second, _) = try insert(graph, page: page, parent: nil, after: projectKey, "Second")

        let controller = try OutlinerController(graph: graph)
        controller.selectPage(page)
        controller.focusBlock(phase)

        controller.expandSelection()
        XCTAssertNil(controller.focusedBlockId)
        XCTAssertEqual(controller.selectedBlockIds, [phase, step])

        controller.expandSelection()
        XCTAssertEqual(controller.selectedBlockIds, [project, phase, step, other])

        controller.expandSelection()
        XCTAssertEqual(controller.selectedBlockIds, [project, phase, step, other, second])

        controller.expandSelection()
        XCTAssertEqual(controller.selectedBlockIds, [project, phase, step, other, second])
    }

    func testTheFirstSelectAllSelectsTextAndTheNextWidensToTheBlock() {
        let view = PithTextView()
        view.string = "write the post"
        var widened = 0
        view.onSelectAllBeyondText = { widened += 1 }

        view.setSelectedRange(NSRange(location: 3, length: 2))
        view.selectAll(nil)
        XCTAssertEqual(view.selectedRange(), NSRange(location: 0, length: 14))
        XCTAssertEqual(widened, 0)

        view.selectAll(nil)
        XCTAssertEqual(widened, 1)

        view.string = ""
        view.selectAll(nil)
        XCTAssertEqual(widened, 2)
    }

    func testConsecutiveSelectedRowsFormOneBandRoundedOnlyAtItsEnds() {
        let rows = ["a", "b", "c", "d", "e"]
        XCTAssertEqual(SelectionBands.edges(rowIds: rows, selected: []), [:])
        XCTAssertEqual(SelectionBands.edges(rowIds: rows, selected: ["b", "c", "d"]), [
            "b": SelectionBandEdge(roundsTop: true, roundsBottom: false),
            "c": SelectionBandEdge(roundsTop: false, roundsBottom: false),
            "d": SelectionBandEdge(roundsTop: false, roundsBottom: true),
        ])
        XCTAssertEqual(SelectionBands.edges(rowIds: rows, selected: ["a", "c"]), [
            "a": SelectionBandEdge(roundsTop: true, roundsBottom: true),
            "c": SelectionBandEdge(roundsTop: true, roundsBottom: true),
        ])
    }
}
