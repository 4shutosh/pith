import AppKit
@testable import PithMacApp
import XCTest

final class AppLifecycleTests: XCTestCase {
    @MainActor
    func testClosingLastWindowDoesNotTerminateApp() {
        let delegate = AppDelegate()
        XCTAssertFalse(delegate.applicationShouldTerminateAfterLastWindowClosed(NSApplication.shared))
    }

    @MainActor
    func testReopenOpensMainWindowOnlyWhenNoWindowsAreVisible() {
        let delegate = AppDelegate()
        var reopenCount = 0
        delegate.reopenMainWindow = { reopenCount += 1 }

        XCTAssertTrue(delegate.applicationShouldHandleReopen(NSApplication.shared, hasVisibleWindows: true))
        XCTAssertEqual(reopenCount, 0)

        XCTAssertTrue(delegate.applicationShouldHandleReopen(NSApplication.shared, hasVisibleWindows: false))
        XCTAssertEqual(reopenCount, 1)
    }
}
