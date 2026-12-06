import AppKit
@testable import PithMacApp
import PithMacCore
import XCTest

@MainActor
final class BlockMeasureTests: XCTestCase {
    private func makeView() -> PithTextView {
        let view = PithTextView(frame: NSRect(x: 0, y: 0, width: 600, height: 24))
        view.isVerticallyResizable = false
        view.isHorizontallyResizable = false
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = false
        view.textStorage?.setAttributedString(
            NSAttributedString(string: "aaaa bbbb cccc dddd eeee ffff", attributes: BlockStyle.editingAttributes)
        )
        return view
    }

    func testHeightIsMeasuredAtTheAskedWidthNotTheCurrentFrame() {
        let view = makeView()

        XCTAssertEqual(view.fittingHeight(forWidth: 600), 24)
        XCTAssertGreaterThanOrEqual(view.fittingHeight(forWidth: 40), 144)
        XCTAssertEqual(view.fittingHeight(forWidth: 600), 24)
    }

    func testARememberedHeightIsDroppedWhenTheTextChanges() {
        let view = makeView()
        XCTAssertEqual(view.fittingHeight(forWidth: 40), 144)

        view.textStorage?.setAttributedString(NSAttributedString(string: "aaaa", attributes: BlockStyle.editingAttributes))

        XCTAssertEqual(view.fittingHeight(forWidth: 40), 24)
    }

    func testMeasuringLeavesTheViewLaidOutForItsOwnWidth() {
        let view = makeView()

        _ = view.fittingHeight(forWidth: 40)

        XCTAssertEqual(view.frame.size, NSSize(width: 600, height: 24))
        XCTAssertEqual(view.textContainer?.containerSize.width, 600)
    }
}
