import AppKit
import PithMacCore
import XCTest

@MainActor
final class MermaidRendererTests: XCTestCase {
    func testAFlowchartRendersOfflineAndABrokenOneReportsWhy() async throws {
        let renderer = MermaidRenderer()
        let light = try XCTUnwrap(NSAppearance(named: .aqua))
        guard case let .image(image) = await renderer.render("graph TD\n  A[Start] --> B[Done]", appearance: light) else {
            return XCTFail("expected an image")
        }
        XCTAssertGreaterThan(image.size.width, 40)
        XCTAssertGreaterThan(image.size.height, 60)

        guard case let .failure(message) = await renderer.render("graph TD\n  A --> (", appearance: light) else {
            return XCTFail("expected a failure")
        }
        XCTAssertFalse(message.isEmpty)

        guard case .image = await renderer.render("sequenceDiagram\n  Alice->>Bob: Hi", appearance: light) else {
            return XCTFail("a renderer keeps working after a failure")
        }
    }

    func testConcurrentRequestsAllRenderAndTheCacheKeepsOnlyTheMostRecent() async throws {
        let renderer = MermaidRenderer(cacheLimit: 2)
        let light = try XCTUnwrap(NSAppearance(named: .aqua))
        async let first = renderer.render("graph TD\n  A --> B", appearance: light)
        async let second = renderer.render("graph TD\n  C --> D", appearance: light)
        async let third = renderer.render("graph TD\n  E --> F", appearance: light)
        for outcome in await [first, second, third] {
            guard case .image = outcome else { return XCTFail("every concurrent request renders") }
        }
        XCTAssertEqual(renderer.cachedCount, 2)
    }

    func testAnIdleRendererReleasesItsWebViewAndStartsAgainOnDemand() async throws {
        let renderer = MermaidRenderer(idleTimeout: .milliseconds(100))
        let light = try XCTUnwrap(NSAppearance(named: .aqua))
        _ = await renderer.render("graph TD\n  A --> B", appearance: light)
        XCTAssertTrue(renderer.isWebViewLoaded)
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertFalse(renderer.isWebViewLoaded)
        guard case .image = await renderer.render("graph TD\n  X --> Y", appearance: light) else {
            return XCTFail("renders again after releasing the web view")
        }
    }

    func testAParticipantNamedActorRendersInEveryPosition() async throws {
        let renderer = MermaidRenderer()
        let light = try XCTUnwrap(NSAppearance(named: .aqua))
        let sources = [
            "sequenceDiagram\n  participant Actor as Durable Actor\n  Ingress-->Actor: wake",
            "sequenceDiagram\n  Actor->>Actor: validate",
            "sequenceDiagram\n  actor Bob\n  create actor Actor\n  Bob->>Actor: hi\n  Note over Actor,Bob: an actor note\n  Actor -->> Bob: yo",
        ]
        for source in sources {
            let outcome = await renderer.render(source, appearance: light)
            guard case .image = outcome else {
                return XCTFail("\(source) did not render: \(outcome)")
            }
        }
        guard case .failure = await renderer.render("sequenceDiagram\n  participant end\n  A->>end: hi", appearance: light) else {
            return XCTFail("other invalid sources still report a failure")
        }
    }

    func testAWideDiagramFillsTheWidthLimitInsteadOfShrinking() async throws {
        let renderer = MermaidRenderer()
        let light = try XCTUnwrap(NSAppearance(named: .aqua))
        let names = ["Alpha", "Bravo", "Charlie", "Delta", "Echo", "Foxtrot", "Golf", "Hotel", "India", "Juliet", "Kilo", "Lima"]
        let source = "sequenceDiagram\n" + names.map { "  participant \($0) as \($0) with a long descriptive label" }.joined(separator: "\n")
            + "\n  Alpha->>Lima: across"
        guard case let .image(image) = await renderer.render(source, appearance: light) else {
            return XCTFail("expected an image")
        }
        XCTAssertEqual(image.size.width, 1600)
        XCTAssertLessThan(image.size.height, 400)
    }
}
