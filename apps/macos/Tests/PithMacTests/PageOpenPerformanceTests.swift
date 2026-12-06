import AppKit
import PithCore
import PithMacCore
@testable import PithMacApp
import SwiftUI
import XCTest

@MainActor
final class PageOpenPerformanceTests: XCTestCase {
    private let setup = FfiTxMeta(writer: .user, actor: "setup", session: nil, summary: "seed", undoGroup: nil)

    private func seedPages(_ graph: PithGraph, pages: Int, blocks: Int) throws -> [String] {
        let ids = (0..<pages).map { _ in newId() }
        _ = try graph.applyOps(
            ops: ids.enumerated().map { .createPage(id: $1, title: "Topic \($0)", journalDay: nil, documentMode: false) },
            meta: setup
        )
        for page in 0..<pages {
            let pageId = ids[page]
            var ops: [FfiOp] = []
            var parents: [String?] = [nil, nil, nil]
            var keys: [String?] = [nil, nil, nil]
            for index in 0..<blocks {
                let depth = index % 3
                let id = newId()
                let key = try orderKeyBetween(lower: keys[depth], upper: nil)
                let content: String
                if index % 6 == 0 {
                    content = "TODO item \(index) for [[Topic \((page + 1 + index / 6) % pages)]] with a longer sentence that wraps onto a second line in a narrow pane #tag\(index % 5)"
                } else {
                    content = "Item \(index) on page \(page) with `code`, *notes*, **bold** and a little more text to read"
                }
                ops.append(.insertBlock(id: id, pageId: pageId, parentId: depth == 0 ? nil : parents[depth], orderKey: key, content: content))
                keys[depth] = key
                if depth < 2 {
                    parents[depth + 1] = id
                    keys[depth + 1] = nil
                }
            }
            _ = try graph.applyOps(ops: ops, meta: setup)
        }
        return ids
    }

    private func milliseconds(_ duration: Duration) -> Double {
        Double(duration.components.attoseconds) / 1e15 + Double(duration.components.seconds) * 1000
    }

    private func report(_ name: String, _ samples: [Double]) -> Double {
        let sorted = samples.sorted()
        let p50 = sorted[sorted.count / 2]
        let p95 = sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.95))]
        print(String(format: "PERF %@ p50 %.1f ms p95 %.1f ms max %.1f ms", name, p50, p95, sorted.last ?? 0))
        return p50
    }

    private func openPages(_ ids: [String], in workspace: Workspace, window: NSWindow) -> [Double] {
        var samples: [Double] = []
        for id in ids {
            autoreleasepool {
                let start = ContinuousClock.now
                workspace.focusedController.selectPage(id)
                window.contentView?.layoutSubtreeIfNeeded()
                window.displayIfNeeded()
                samples.append(milliseconds(ContinuousClock.now - start))
                RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.004))
                window.contentView?.layoutSubtreeIfNeeded()
                window.displayIfNeeded()
            }
        }
        return samples
    }

    func testOpeningAPageInTheFullWindow() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["PITH_PERF"] == "1", "set PITH_PERF=1 to run")
        let graph = try PithGraph.openInMemory()
        let ids = try seedPages(graph, pages: 40, blocks: 90)
        let controller = try OutlinerController(graph: graph, shortcuts: ShortcutStore(defaults: try TestDefaults.make(self)))
        controller.selectPage(ids[0])
        let workspace = Workspace(primary: controller)

        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 820), styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = NSHostingView(rootView: ContentView(
            controller: controller,
            shortcuts: controller.shortcuts,
            workspace: workspace,
            showSearch: .constant(false),
            showSidebar: .constant(true),
            sidebarCompact: .constant(false),
            sidebarPeek: .constant(false),
            themeMode: .constant(.light),
            monitorSystemEvents: false
        ).frame(width: 1280, height: 820))
        window.makeKeyAndOrderFront(nil)
        window.contentView?.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))

        let firstVisit = report("open page, first visit", openPages(Array(ids[1...]), in: workspace, window: window))
        _ = report("open page, back and forth", openPages((0..<30).map { ids[38 + $0 % 2] }, in: workspace, window: window))

        for index in 0..<6 {
            workspace.open(.page(ids[index + 1]), .newTab)
            workspace.perform(.splitRight)
            workspace.focusedController.selectPage(ids[index + 2])
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        let crowded = report("open page, 7 tabs / 13 panes", openPages(Array(ids[1...]), in: workspace, window: window))

        var switches: [Double] = []
        for round in 0..<28 {
            autoreleasepool {
                let start = ContinuousClock.now
                workspace.selectTab(at: round % 7)
                window.contentView?.layoutSubtreeIfNeeded()
                window.displayIfNeeded()
                RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.002))
                window.contentView?.layoutSubtreeIfNeeded()
                window.displayIfNeeded()
                switches.append(milliseconds(ContinuousClock.now - start))
            }
        }
        let tabSwitch = report("switch tab, 7 tabs / 13 panes", switches)
        window.orderOut(nil)

        XCTAssertLessThan(firstVisit, 120)
        XCTAssertLessThan(crowded, 120)
        XCTAssertLessThan(tabSwitch, 50)
    }
}
