import AppKit
import PithCore
import PithMacCore
@testable import PithMacApp
import SwiftUI
import XCTest

@MainActor
final class BlockReadParityTests: XCTestCase {
    private func measureEditHeight(_ runs: [DisplayRun], kind: FfiBlockKind, width: CGFloat) -> CGFloat {
        let view = PithTextView(frame: NSRect(x: 0, y: 0, width: width, height: 24))
        view.isVerticallyResizable = false
        view.isHorizontallyResizable = false
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = false
        view.textStorage?.setAttributedString(BlockStyle.display(runs, closed: false, kind: kind))
        return view.fittingHeight(forWidth: width)
    }

    private func measureReadHeight(_ runs: [DisplayRun], kind: FfiBlockKind, width: CGFloat) -> CGFloat {
        let minHeight: CGFloat = switch kind {
        case let .heading(level): level == 1 ? 30 : (level == 2 ? 26 : BlockStyle.lineHeight)
        default: BlockStyle.lineHeight
        }
        let host = NSHostingView(rootView: BlockReadView(
            runs: runs,
            closed: false,
            kind: kind,
            findMatches: [],
            activeFindOrdinal: nil,
            accent: .amber,
            minHeight: minHeight,
            availableWidth: width,
            onActivate: { _ in },
            onShiftClick: {}
        ).frame(width: width))
        host.layoutSubtreeIfNeeded()
        return host.fittingSize.height
    }

    func testReadAndEditHeightsMatchAcrossLineCounts() {
        let cases: [(String, String, FfiBlockKind)] = [
            ("1-line", "Short single line", .paragraph),
            ("2-line", "This is a slightly longer sentence that wraps onto a second line at 300 points", .paragraph),
            ("3-line", "This is a much longer paragraph of text that should wrap cleanly onto three separate visual lines when laid out at 300 points wide", .paragraph),
            ("h1", "Heading One", .heading(level: 1)),
            ("h2", "Heading Two", .heading(level: 2)),
        ]
        for (name, text, kind) in cases {
            let runs = [DisplayRun(display: text, source: text, style: .plain)]
            let editH = measureEditHeight(runs, kind: kind, width: 300)
            let readH = measureReadHeight(runs, kind: kind, width: 300)
            print("PARITY \(name): edit=\(editH) read=\(readH)")
            XCTAssertEqual(readH, editH, accuracy: 1.0, "\(name): read \(readH) != edit \(editH)")
        }
    }
}
