import AppKit
import Foundation
import PithCore
import PithMacCore
import XCTest

@MainActor
final class AppearanceTests: XCTestCase {
    func testBundledFontsRegisterAndResolveByFamily() {
        XCTAssertEqual(Typography.registerBundledFonts(), [])
        XCTAssertEqual(NSFontManager.shared.font(withFamily: "Inter", traits: [], weight: 5, size: 15)?.familyName, "Inter")
        XCTAssertEqual(NSFontManager.shared.font(withFamily: "JetBrains Mono", traits: [], weight: 5, size: 13)?.familyName, "JetBrains Mono")
        XCTAssertEqual(Typography.nsSans(15).familyName, "Inter")
    }

    func testATaskPrefixBecomesAStatusAndLeavesTheEditableText() throws {
        var fixture = try RowFixture()
        let row = try fixture.row(for: "DONE  Ship #core")
        XCTAssertEqual(BlockPresentation.editable(row), EditableBlock(status: .done, prefix: "DONE  ", text: "Ship #core"))
    }

    func testABlockWithoutATaskIsEditedWhole() throws {
        var fixture = try RowFixture()
        let row = try fixture.row(for: "Plain [[Pith]]")
        XCTAssertEqual(BlockPresentation.editable(row), EditableBlock(status: nil, prefix: "", text: "Plain [[Pith]]"))
    }

    func testDisplayRunsShowLinksWithTheirBracketsSoTheTextNeverShifts() throws {
        var fixture = try RowFixture()
        let row = try fixture.row(for: "Read [[Atomic Habits]] now")
        let pageId = try XCTUnwrap(fixture.graph.getPageByTitle(title: "Atomic Habits")).id
        let (status, runs) = BlockPresentation.runs(row.display)
        XCTAssertNil(status)
        XCTAssertEqual(runs.map(\.display).joined(), "Read [[Atomic Habits]] now")
        XCTAssertEqual(runs.map(\.source).joined(), "Read [[Atomic Habits]] now")
        XCTAssertEqual(runs[2], DisplayRun(display: "Atomic Habits", source: "Atomic Habits", style: .link(pageId: pageId, deleted: false)))
    }

    func testAClickMapsToTheSameSpotInTheEditedText() {
        let runs = [
            DisplayRun(display: "See ", source: "See ", style: .plain),
            DisplayRun(display: "the block", source: "((0190a6f0-0000-7000-8000-000000000001))", style: .blockRef(blockId: "0190a6f0-0000-7000-8000-000000000001")),
            DisplayRun(display: " after", source: " after", style: .plain),
        ]
        XCTAssertEqual(BlockPresentation.editUTF16Offset(forDisplayUTF16: 2, in: runs), 2)
        XCTAssertEqual(BlockPresentation.editUTF16Offset(forDisplayUTF16: 5, in: runs), 4)
        XCTAssertEqual(BlockPresentation.editUTF16Offset(forDisplayUTF16: 12, in: runs), 44)
        XCTAssertEqual(BlockPresentation.editUTF16Offset(forDisplayUTF16: 15, in: runs), 46)
    }

    func testFormattingMarkersAreHiddenOutsideEditing() throws {
        var fixture = try RowFixture()
        let runs = BlockPresentation.runs(try fixture.row(for: "a **system** b *why*").display).runs
        XCTAssertEqual(runs.map(\.display).joined(), "a system b why")
        XCTAssertEqual(runs.map(\.source).joined(), "a **system** b *why*")
        XCTAssertEqual(BlockPresentation.editUTF16Offset(forDisplayUTF16: 3, in: runs), 5)
        XCTAssertEqual(BlockPresentation.editUTF16Offset(forDisplayUTF16: 8, in: runs), 10)
        XCTAssertEqual(BlockPresentation.editUTF16Offset(forDisplayUTF16: 12, in: runs), 17)
    }

    func testBoldAndItalicRenderWithRealFaces() throws {
        XCTAssertEqual(Typography.registerBundledFonts(), [])
        var fixture = try RowFixture()
        let runs = BlockPresentation.runs(try fixture.row(for: "**big** *slant*").display).runs
        let shown = BlockStyle.display(runs, closed: false)
        XCTAssertEqual(shown.string, "big slant")
        let boldFont = shown.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
        let italicFont = shown.attribute(.font, at: 5, effectiveRange: nil) as? NSFont
        XCTAssertEqual(boldFont?.familyName, "Inter")
        XCTAssertTrue(NSFontManager.shared.traits(of: try XCTUnwrap(boldFont)).contains(.boldFontMask))
        XCTAssertEqual(italicFont?.familyName, "Inter")
        XCTAssertTrue(NSFontManager.shared.traits(of: try XCTUnwrap(italicFont)).contains(.italicFontMask))
    }

    func testInlineCodeHidesItsBackticksOutsideEditing() throws {
        var fixture = try RowFixture()
        let runs = BlockPresentation.runs(try fixture.row(for: "run `cargo test`").display).runs
        XCTAssertEqual(runs.map(\.display).joined(), "run cargo test")
        XCTAssertEqual(runs.map(\.source).joined(), "run `cargo test`")
        XCTAssertEqual(BlockPresentation.editUTF16Offset(forDisplayUTF16: 5, in: runs), 6)
    }

    func testColumnHelpers() {
        XCTAssertEqual(TextOffsets.column(ofScalar: 13, in: "abc\ndefghij\nxy"), 1)
        XCTAssertEqual(TextOffsets.offsetInLastLine(atColumn: 1, in: "abc\ndef"), 5)
        XCTAssertEqual(TextOffsets.offsetInLastLine(atColumn: 9, in: "abc\ndef"), 7)
        XCTAssertEqual(TextOffsets.offsetInFirstLine(atColumn: 9, in: "abc\ndef"), 3)
    }
}

final class AdaptiveColumnsTests: XCTestCase {
    func testTwoColumnsOnlyWhenEachGetsItsMinimumWidth() {
        XCTAssertEqual(AdaptiveColumns.count(width: 612, minimumColumnWidth: 300, spacing: 12, maximum: 2), 2)
        XCTAssertEqual(AdaptiveColumns.count(width: 611, minimumColumnWidth: 300, spacing: 12, maximum: 2), 1)
        XCTAssertEqual(AdaptiveColumns.count(width: 1300, minimumColumnWidth: 300, spacing: 12, maximum: 2), 2)
        XCTAssertEqual(AdaptiveColumns.count(width: 1300, minimumColumnWidth: 300, spacing: 12, maximum: 4), 4)
        XCTAssertEqual(AdaptiveColumns.count(width: 120, minimumColumnWidth: 300, spacing: 12, maximum: 2), 1)
    }
}
