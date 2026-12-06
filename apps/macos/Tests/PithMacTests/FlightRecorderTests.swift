import Foundation
import PithMacCore
import XCTest

final class FlightRecorderTests: XCTestCase {
    private let utc = TimeZone(identifier: "UTC") ?? .current

    func testEntriesAreListedInOrderWithRepeatsFolded() {
        let recorder = FlightRecorder()
        recorder.note("open", "page a", at: Date(timeIntervalSince1970: 0))
        recorder.note("scroll", "y=10", at: Date(timeIntervalSince1970: 1))
        recorder.note("scroll", "y=40", at: Date(timeIntervalSince1970: 2))
        recorder.note("focus", at: Date(timeIntervalSince1970: 3.5))

        XCTAssertEqual(recorder.report(timeZone: utc), """
        00:00:00.000 open page a
        00:00:01.000 scroll x2 y=40
        00:00:03.500 focus
        """)
    }

    func testAStalledMainThreadWritesWhatLedUpToIt() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("pith-stall-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let recorder = FlightRecorder()
        recorder.note("open", "page a", at: Date(timeIntervalSince1970: 0))
        recorder.watchMainThread(writingTo: directory, stallSeconds: 1)

        Thread.sleep(forTimeInterval: 3.4)

        let files = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        XCTAssertEqual(files.count, 1)
        let name = try XCTUnwrap(files.first)
        XCTAssertTrue(name.hasPrefix("stall-") && name.hasSuffix(".log"), name)
        XCTAssertEqual(
            try String(contentsOf: directory.appendingPathComponent(name), encoding: .utf8).hasSuffix("open page a"),
            true
        )
    }

    func testOnlyTheMostRecentEntriesAreKept() {
        let recorder = FlightRecorder(capacity: 2)
        recorder.note("a", at: Date(timeIntervalSince1970: 0))
        recorder.note("b", at: Date(timeIntervalSince1970: 1))
        recorder.note("c", at: Date(timeIntervalSince1970: 2))

        XCTAssertEqual(recorder.report(timeZone: utc), "00:00:01.000 b\n00:00:02.000 c")
    }
}
