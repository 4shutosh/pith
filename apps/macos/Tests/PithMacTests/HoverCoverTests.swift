import AppKit
import SwiftUI
import XCTest
@testable import PithMacApp

private final class Probe: NSView {}

private struct ProbeView: NSViewRepresentable {
    let probe: Probe
    func makeNSView(context: Context) -> Probe { probe }
    func updateNSView(_ nsView: Probe, context: Context) {}
}

@MainActor
final class HoverCoverTests: XCTestCase {
    func testAnOverlayDrawnOverAnAppKitViewCoversItForThePointer() throws {
        let probe = Probe()
        let root = ZStack(alignment: .leading) {
            ProbeView(probe: probe)
            Color.gray.frame(width: 100)
        }
        .frame(width: 300, height: 200)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = NSHostingView(rootView: root)
        window.contentView?.layoutSubtreeIfNeeded()

        XCTAssertFalse(probe.isUncovered(atWindowPoint: NSPoint(x: 50, y: 100)))
        XCTAssertTrue(probe.isUncovered(atWindowPoint: NSPoint(x: 250, y: 100)))
    }
}
