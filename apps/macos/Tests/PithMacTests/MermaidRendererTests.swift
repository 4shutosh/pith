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

    func testZoomStepsClampAndFitNeverEnlarges() {
        var scale = DiagramZoomScale()
        XCTAssertEqual(scale.percent, 100)
        scale.zoomIn()
        XCTAssertEqual(scale.value, 1.25)
        scale.zoomOut()
        scale.zoomOut()
        XCTAssertEqual(scale.value, 0.8)
        scale.magnify(by: 0.5)
        XCTAssertEqual(scale.value, 1.2, accuracy: 0.0001)
        scale.set(9)
        XCTAssertEqual(scale.value, 4)
        XCTAssertFalse(scale.canZoomIn)
        scale.set(0.01)
        XCTAssertEqual(scale.percent, 25)
        XCTAssertFalse(scale.canZoomOut)
        scale.set(.nan)
        XCTAssertEqual(scale.value, 0.25)

        scale.fit(CGSize(width: 2000, height: 500), in: CGSize(width: 1048, height: 800), padding: 24)
        XCTAssertEqual(scale.value, 0.5)
        scale.fit(CGSize(width: 400, height: 1504), in: CGSize(width: 1048, height: 800), padding: 24)
        XCTAssertEqual(scale.value, 0.5)
        scale.fit(CGSize(width: 100, height: 100), in: CGSize(width: 1048, height: 800), padding: 24)
        XCTAssertEqual(scale.value, 1)
        scale.fit(.zero, in: CGSize(width: 1048, height: 800), padding: 24)
        XCTAssertEqual(scale.value, 1)
    }

    func testTheViewerShowsAWideDiagramAtFullSizeAndScalesItAsVectors() async throws {
        let viewer = DiagramViewer()
        let light = try XCTUnwrap(NSAppearance(named: .aqua))
        let names = ["Alpha", "Bravo", "Charlie", "Delta", "Echo", "Foxtrot", "Golf", "Hotel", "India", "Juliet", "Kilo", "Lima"]
        let source = "sequenceDiagram\n" + names.map { "  participant \($0) as \($0) with a long descriptive label" }.joined(separator: "\n")
            + "\n  Alpha->>Lima: across"
        guard case let .shown(natural) = await viewer.present(source, appearance: light) else {
            return XCTFail("expected the diagram to be shown")
        }
        XCTAssertGreaterThan(natural.width, 1600)

        var scale = DiagramZoomScale()
        scale.set(2)
        let doubledSize = await viewer.apply(scale)
        let doubled = try XCTUnwrap(doubledSize)
        XCTAssertEqual(doubled.width, natural.width * 2, accuracy: 1)
        XCTAssertEqual(doubled.height, natural.height * 2, accuracy: 1)
        scale.set(0.5)
        let halvedSize = await viewer.apply(scale)
        let halved = try XCTUnwrap(halvedSize)
        XCTAssertEqual(halved.width, natural.width / 2, accuracy: 1)

        guard case .failed = await viewer.present("graph TD\n  A --> (", appearance: light) else {
            return XCTFail("a broken diagram reports a failure")
        }
    }
}
