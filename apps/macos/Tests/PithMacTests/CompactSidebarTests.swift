import PithCore
@testable import PithMacApp
import PithMacCore
import SwiftUI
import XCTest

@MainActor
final class CompactSidebarTests: XCTestCase {
    private func performer(_ controller: OutlinerController, sidebar: Binding<Bool>, peek: Binding<Bool>, compact: Bool) -> ActionPerformer {
        ActionPerformer(
            controller: controller,
            showSidebar: sidebar,
            sidebarCompact: .constant(compact),
            sidebarPeek: peek,
            themeMode: .constant(.light),
            showSearch: .constant(false)
        )
    }

    func testToggleSidebarPeeksWhenNarrowAndDocksWhenWide() throws {
        let controller = try OutlinerController(graph: try PithGraph.openInMemory())
        var open = true
        var peek = false
        let sidebar = Binding(get: { open }, set: { open = $0 })
        let peeking = Binding(get: { peek }, set: { peek = $0 })

        performer(controller, sidebar: sidebar, peek: peeking, compact: true).perform(.toggleSidebar)
        XCTAssertTrue(open)
        XCTAssertTrue(peek)
        performer(controller, sidebar: sidebar, peek: peeking, compact: true).perform(.toggleSidebar)
        XCTAssertFalse(peek)

        performer(controller, sidebar: sidebar, peek: peeking, compact: false).perform(.toggleSidebar)
        XCTAssertFalse(open)
        XCTAssertFalse(peek)
    }

    func testClickingTheSidebarButtonPinsItOnlyInWideWindows() {
        XCTAssertTrue(SidebarPeek.clickPins(compact: false))
        XCTAssertFalse(SidebarPeek.clickPins(compact: true))
    }

    func testOnlyTheToolbarButtonCanOpenThePeekingSidebar() {
        XCTAssertTrue(SidebarPeek.accepts(.toggle, inside: true, sidebarVisible: false))
        XCTAssertFalse(SidebarPeek.accepts(.sidebar, inside: true, sidebarVisible: false))
        XCTAssertTrue(SidebarPeek.accepts(.sidebar, inside: true, sidebarVisible: true))
        XCTAssertTrue(SidebarPeek.accepts(.sidebar, inside: false, sidebarVisible: false))
        XCTAssertTrue(SidebarPeek.accepts(.toggle, inside: false, sidebarVisible: true))
    }
}
