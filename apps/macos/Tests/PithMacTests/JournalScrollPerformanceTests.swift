import AppKit
import PithCore
import PithMacCore
@testable import PithMacApp
import SwiftUI
import XCTest

@MainActor
final class JournalScrollPerformanceTests: XCTestCase {
    private let setup = FfiTxMeta(writer: .user, actor: "setup", session: nil, summary: "seed", undoGroup: nil)

    private func seedJournals(_ graph: PithGraph, days: Int, blocksPerDay: Int) throws {
        for day in 0..<days {
            let date = String(format: "2020-%02d-%02d", day / 28 + 1, day % 28 + 1)
            let outcome = try graph.startJournal(date: date, meta: setup)
            let pageId = try XCTUnwrap(graph.journalPage(date: date)).id
            var ops: [FfiOp] = [.updateBlock(id: outcome.focusBlockId, content: "Day \(day) **plan** with [[Topic \(day % 7)]]", expectedVersion: nil)]
            var parents: [String?] = [nil, nil, nil]
            var keys: [String?] = [try graph.readPageWindow(pageId: pageId, offset: 0, limit: 1).rows.first?.orderKey, nil, nil]
            for index in 0..<blocksPerDay {
                let depth = index % 3
                let id = newId()
                let parent = depth == 0 ? nil : parents[depth]
                let key = try orderKeyBetween(lower: keys[depth], upper: nil)
                ops.append(.insertBlock(id: id, pageId: pageId, parentId: parent, orderKey: key, content: "Item \(index) on day \(day) with `code`, *notes* and #tag\(index % 5)"))
                keys[depth] = key
                if depth < 2 {
                    parents[depth + 1] = id
                    keys[depth + 1] = nil
                }
            }
            _ = try graph.applyOps(ops: ops, meta: setup)
        }
    }

    private func scrollView(in view: NSView) -> NSScrollView? {
        var best: NSScrollView?
        func visit(_ view: NSView) {
            if let scroll = view as? NSScrollView,
               (scroll.documentView?.frame.height ?? 0) > (best?.documentView?.frame.height ?? 0) {
                best = scroll
            }
            view.subviews.forEach(visit)
        }
        visit(view)
        return best
    }

    func testScrollingTheJournalStream() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["PITH_PERF"] == "1", "set PITH_PERF=1 to run")
        let graph = try PithGraph.openInMemory()
        try seedJournals(graph, days: 40, blocksPerDay: 30)
        let controller = try OutlinerController(graph: graph)
        controller.openTodayJournal()

        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 820), styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = NSHostingView(rootView: OutlinerView(
            controller: controller,
            find: controller.find,
            contentLeading: 200,
            contentWidth: 680
        ).frame(width: 1280, height: 820).environmentObject(KeyRouter()))
        window.makeKeyAndOrderFront(nil)
        window.contentView?.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        let scroll = try XCTUnwrap(scrollView(in: try XCTUnwrap(window.contentView)))

        var samples: [Double] = []
        var y: CGFloat = 0
        for step in 0..<600 {
            let start = ContinuousClock.now
            y += 24
            let maxY = max((scroll.documentView?.frame.height ?? 0) - scroll.contentView.bounds.height, 0)
            scroll.contentView.scroll(to: NSPoint(x: 0, y: min(y, maxY)))
            scroll.reflectScrolledClipView(scroll.contentView)
            window.contentView?.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            let elapsed = ContinuousClock.now - start
            if step >= 5 {
                samples.append(Double(elapsed.components.attoseconds) / 1e15 + Double(elapsed.components.seconds) * 1000)
            }
            if step % 20 == 0 {
                RunLoop.main.run(until: Date().addingTimeInterval(0.01))
            }
        }
        window.orderOut(nil)
        samples.sort()
        let p50 = samples[samples.count / 2]
        let p95 = samples[Int(Double(samples.count) * 0.95)]
        let worst = samples.last ?? 0
        print(String(format: "PERF journal scroll step p50 %.2f ms p95 %.2f ms max %.2f ms over %.0f pt, %d rows", p50, p95, worst, y, controller.rows.count))
        XCTAssertLessThan(p95, 16)
    }
}
