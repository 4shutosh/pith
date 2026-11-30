import AppKit
import SwiftUI
import XCTest
@testable import PithMacApp

@MainActor
final class ScrollActivityProbeTests: XCTestCase {
    func testScrollingTheEnclosingScrollViewReportsActivity() throws {
        var scrolls = 0
        let root = ScrollView {
            VStack(spacing: 0) {
                ForEach(0..<100, id: \.self) { index in
                    Text("Row \(index)").frame(height: 20)
                }
            }
            .background(ScrollActivityProbe { scrolls += 1 })
        }
        .frame(width: 200, height: 100)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = NSHostingView(rootView: root)
        window.contentView?.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))

        let scrollView = try XCTUnwrap(Self.firstScrollView(in: window.contentView))
        XCTAssertEqual(scrolls, 0)
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: 300))
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertGreaterThan(scrolls, 0)
    }

    func testOnceScrollingSettlesThePointerIsReportedOnlyWhenItIsOverTheScrollView() throws {
        var settled: [NSPoint] = []
        var probe: ScrollActivityView?
        let root = ScrollView {
            VStack(spacing: 0) {
                ForEach(0..<100, id: \.self) { index in
                    Text("Row \(index)").frame(height: 20)
                }
            }
            .background(ProbeCapture(settled: { settled.append($0) }, captured: { probe = $0 }))
        }
        .frame(width: 200, height: 100)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = NSHostingView(rootView: root)
        window.makeKeyAndOrderFront(nil)
        window.contentView?.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        let view = try XCTUnwrap(probe)
        let scrollView = try XCTUnwrap(Self.firstScrollView(in: window.contentView))
        defer { window.orderOut(nil) }

        view.pointerInWindow = { _ in NSPoint(x: 100, y: 50) }
        for offset in stride(from: 20, through: 200, by: 20) {
            scrollView.contentView.scroll(to: NSPoint(x: 0, y: offset))
        }
        XCTAssertEqual(settled, [])
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        XCTAssertEqual(settled, [NSPoint(x: 100, y: 50)])

        view.pointerInWindow = { _ in NSPoint(x: 500, y: 50) }
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: 400))
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        XCTAssertEqual(settled, [NSPoint(x: 100, y: 50)])
    }

    private static func firstScrollView(in view: NSView?) -> NSScrollView? {
        guard let view else { return nil }
        if let scroll = view as? NSScrollView { return scroll }
        for child in view.subviews {
            if let found = firstScrollView(in: child) { return found }
        }
        return nil
    }
}

private struct ProbeCapture: NSViewRepresentable {
    let settled: (NSPoint) -> Void
    let captured: (ScrollActivityView) -> Void

    func makeNSView(context: Context) -> ScrollActivityView {
        let view = ScrollActivityView()
        view.settleDelay = 0.05
        view.onScroll = {}
        view.onSettle = settled
        captured(view)
        return view
    }

    func updateNSView(_ nsView: ScrollActivityView, context: Context) {}
}
