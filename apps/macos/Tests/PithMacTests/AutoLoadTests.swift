import PithCore
import PithMacCore
import XCTest

@MainActor
final class AutoLoadTests: XCTestCase {
    private let seed = FfiTxMeta(writer: .user, actor: "setup", session: nil, summary: "seed", undoGroup: nil)

    private func makeController(days: Int) throws -> OutlinerController {
        let graph = try PithGraph.openInMemory()
        for month in 1...2 {
            for day in 1...days {
                let started = try graph.startJournal(date: String(format: "2020-%02d-%02d", month, day), meta: seed)
                _ = try graph.applyOps(ops: [.updateBlock(id: started.focusBlockId, content: "entry", expectedVersion: nil)], meta: seed)
            }
        }
        return try OutlinerController(graph: graph, today: { "2021-06-01" })
    }

    func testAutoLoadingStopsAfterThreeStepsUntilTheUserScrolls() throws {
        let controller = try makeController(days: 28)
        XCTAssertEqual(controller.journalStreamDays, 7)

        for _ in 0..<10 {
            controller.autoLoad(.olderJournals)
        }
        XCTAssertEqual(controller.journalStreamDays, 28)

        controller.noteScrolled()
        XCTAssertEqual(controller.journalStreamDays, 35)
        controller.autoLoad(.olderJournals)
        controller.autoLoad(.olderJournals)
        controller.autoLoad(.olderJournals)
        controller.autoLoad(.olderJournals)
        XCTAssertEqual(controller.journalStreamDays, 49)
    }

    func testANewViewGetsAFreshAutoLoadAllowance() throws {
        let controller = try makeController(days: 28)
        for _ in 0..<10 {
            controller.autoLoad(.olderJournals)
        }
        XCTAssertEqual(controller.journalStreamDays, 28)

        controller.openPageByTitle("Elsewhere")
        controller.openTodayJournal()
        XCTAssertEqual(controller.journalStreamDays, 7)
        controller.autoLoad(.olderJournals)
        XCTAssertEqual(controller.journalStreamDays, 14)
    }
}
