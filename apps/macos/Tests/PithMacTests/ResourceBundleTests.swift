import Foundation
import PithMacCore
import XCTest

final class ResourceBundleTests: XCTestCase {
    func testPrefersResourceBundleInsideAppResourcesDirectory() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let bundleURL = root.appendingPathComponent("PithMac_PithMacCore.bundle")
        try FileManager.default.createDirectory(at: bundleURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let marker = bundleURL.appendingPathComponent("marker.txt")
        try Data("ok".utf8).write(to: marker)

        var fallbackCalled = false
        let resolved = ResourceBundle.resolve(mainResourceURL: root) {
            fallbackCalled = true
            return Bundle.main
        }

        XCTAssertFalse(fallbackCalled)
        XCTAssertEqual(resolved.bundleURL.standardizedFileURL, bundleURL.standardizedFileURL)
        XCTAssertEqual(
            resolved.url(forResource: "marker", withExtension: "txt")?.standardizedFileURL,
            marker.standardizedFileURL
        )
    }

    func testFallsBackWhenAppResourcesDirectoryHasNoBundle() throws {
        let emptyDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: emptyDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: emptyDir) }

        var fallbackCalled = false
        let resolved = ResourceBundle.resolve(mainResourceURL: emptyDir) {
            fallbackCalled = true
            return Bundle.main
        }

        XCTAssertTrue(fallbackCalled)
        XCTAssertEqual(resolved.bundleURL, Bundle.main.bundleURL)
    }

    func testCurrentBundleContainsFontsAndMermaid() {
        let fonts = ResourceBundle.current.urls(forResourcesWithExtension: "ttf", subdirectory: "Fonts") ?? []
        let fontNames = Set(fonts.map(\.lastPathComponent))
        XCTAssertEqual(fontNames, ["Inter.ttf", "Inter-Italic.ttf", "JetBrainsMono.ttf"])
        XCTAssertNotNil(ResourceBundle.current.url(forResource: "renderer", withExtension: "html", subdirectory: "Mermaid"))
        XCTAssertNotNil(ResourceBundle.current.url(forResource: "mermaid.min", withExtension: "js", subdirectory: "Mermaid"))
    }
}
