import AppKit
@testable import PithMacApp
import XCTest

private final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

@MainActor
final class RowRevealTests: XCTestCase {
    private func makeScene() -> (window: NSWindow, scroll: NSScrollView, row: NSView) {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 300, height: 200))
        scroll.borderType = .noBorder
        let document = FlippedView(frame: NSRect(x: 0, y: 0, width: 300, height: 2000))
        let row = FlippedView(frame: NSRect(x: 40, y: 1000, width: 200, height: 24))
        document.addSubview(row)
        scroll.documentView = document
        window.contentView = scroll
        return (window, scroll, row)
    }

    func testARealizedRowBelowTheFoldIsScrolledJustIntoView() {
        let scene = makeScene()
        let registry = OutlinerRowRegistry()
        registry.register(scene.row, for: "block")

        XCTAssertTrue(registry.reveal("block"))

        XCTAssertEqual(scene.scroll.contentView.bounds.origin.y, 836)
    }

    func testARowAlreadyInViewDoesNotMoveTheScroll() {
        let scene = makeScene()
        scene.scroll.contentView.scroll(to: NSPoint(x: 0, y: 900))
        let registry = OutlinerRowRegistry()
        registry.register(scene.row, for: "block")

        XCTAssertTrue(registry.reveal("block"))

        XCTAssertEqual(scene.scroll.contentView.bounds.origin.y, 900)
    }

    func testAnUnknownRowIsLeftToTheCaller() {
        let scene = makeScene()
        let registry = OutlinerRowRegistry()

        XCTAssertFalse(registry.reveal("block"))
        XCTAssertEqual(scene.scroll.contentView.bounds.origin.y, 0)
    }
}
