import Foundation
import XCTest

enum TestDefaults {
    static let directory = FileManager.default.temporaryDirectory.appendingPathComponent("pith-tests", isDirectory: true)

    static func suiteName() throws -> String {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent(UUID().uuidString).path
    }

    static func make(_ testCase: XCTestCase) throws -> UserDefaults {
        let name = try suiteName()
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        testCase.addTeardownBlock { try remove(name) }
        return defaults
    }

    static func remove(_ name: String) throws {
        UserDefaults().removePersistentDomain(forName: name)
        let file = URL(fileURLWithPath: name + ".plist")
        if FileManager.default.fileExists(atPath: file.path) {
            try FileManager.default.removeItem(at: file)
        }
    }
}
