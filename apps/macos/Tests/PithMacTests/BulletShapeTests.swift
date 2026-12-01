import CoreGraphics
import PithMacCore
import XCTest

final class BulletShapeTests: XCTestCase {
    func testLevelsCycleDiscRingSquare() {
        XCTAssertEqual((0..<7).map { BulletShape(level: $0) }, [.disc, .ring, .square, .disc, .ring, .square, .disc])
    }

    func testEachShapeIsCentredWithItsSize() {
        let centre = CGPoint(x: 10, y: 20)
        XCTAssertEqual(BulletShape.disc.path(centredAt: centre).boundingBox, CGRect(x: 7.5, y: 17.5, width: 5, height: 5))
        let ring = BulletShape.ring.path(centredAt: centre).boundingBox
        XCTAssertEqual(ring.midX, 10, accuracy: 0.001)
        XCTAssertEqual(ring.midY, 20, accuracy: 0.001)
        XCTAssertEqual(ring.width, 6 - 1.1, accuracy: 0.001)
        XCTAssertEqual(BulletShape.square.path(centredAt: centre).boundingBox, CGRect(x: 7.75, y: 17.75, width: 4.5, height: 4.5))
        XCTAssertTrue(BulletShape.ring.isStroked)
        XCTAssertFalse(BulletShape.disc.isStroked)
        XCTAssertFalse(BulletShape.square.isStroked)
    }
}
