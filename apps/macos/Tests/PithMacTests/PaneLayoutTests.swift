import CoreGraphics
import PithMacCore
import XCTest

final class PaneLayoutTests: XCTestCase {
    private let a = UUID(uuidString: "00000000-0000-0000-0000-00000000000A")!
    private let b = UUID(uuidString: "00000000-0000-0000-0000-00000000000B")!
    private let c = UUID(uuidString: "00000000-0000-0000-0000-00000000000C")!
    private let d = UUID(uuidString: "00000000-0000-0000-0000-00000000000D")!
    private let e = UUID(uuidString: "00000000-0000-0000-0000-00000000000E")!
    private let tab1 = UUID(uuidString: "00000000-0000-0000-0000-000000000101")!
    private let tab2 = UUID(uuidString: "00000000-0000-0000-0000-000000000102")!
    private let tab3 = UUID(uuidString: "00000000-0000-0000-0000-000000000103")!

    private func fresh(_ n: Int) -> UUID {
        UUID(uuidString: String(format: "00000000-0000-0000-0001-%012d", n))!
    }

    private func rects(_ layout: PaneLayout, _ size: CGSize) -> [UUID: CGRect] {
        Dictionary(uniqueKeysWithValues: layout.frames(in: CGRect(origin: .zero, size: size)).map { ($0.id, $0.rect) })
    }

    private func assertRect(_ actual: CGRect?, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, file: StaticString = #filePath, line: UInt = #line) {
        guard let actual else { return XCTFail("missing frame", file: file, line: line) }
        XCTAssertEqual(actual.minX, x, accuracy: 0.001, file: file, line: line)
        XCTAssertEqual(actual.minY, y, accuracy: 0.001, file: file, line: line)
        XCTAssertEqual(actual.width, w, accuracy: 0.001, file: file, line: line)
        XCTAssertEqual(actual.height, h, accuracy: 0.001, file: file, line: line)
    }

    private func columnsABC() throws -> PaneLayout {
        let two = try XCTUnwrap(PaneLayout(pane: a).splitting(a, toward: .right, adding: b))
        return try XCTUnwrap(two.splitting(b, toward: .right, adding: c))
    }

    private func aBesideBOverC() throws -> PaneLayout {
        let two = try XCTUnwrap(PaneLayout(pane: a).splitting(a, toward: .right, adding: b))
        return try XCTUnwrap(two.splitting(b, toward: .down, adding: c))
    }

    func testSplitRightHalvesThePane() throws {
        let layout = try XCTUnwrap(PaneLayout(pane: a).splitting(a, toward: .right, adding: b))
        let frames = rects(layout, CGSize(width: 1000, height: 600))
        XCTAssertEqual(layout.paneIds, [a, b])
        assertRect(frames[a], 0, 0, 500, 600)
        assertRect(frames[b], 500, 0, 500, 600)
    }

    func testSplitLeftAndUpPutTheNewPaneFirst() throws {
        let left = try XCTUnwrap(PaneLayout(pane: a).splitting(a, toward: .left, adding: b))
        XCTAssertEqual(left.paneIds, [b, a])
        let up = try XCTUnwrap(PaneLayout(pane: a).splitting(a, toward: .up, adding: b))
        let frames = rects(up, CGSize(width: 800, height: 600))
        assertRect(frames[b], 0, 0, 800, 300)
        assertRect(frames[a], 0, 300, 800, 300)
    }

    func testAThirdColumnSharesTheRowEqually() throws {
        let frames = rects(try columnsABC(), CGSize(width: 900, height: 600))
        assertRect(frames[a], 0, 0, 300, 600)
        assertRect(frames[b], 300, 0, 300, 600)
        assertRect(frames[c], 600, 0, 300, 600)
    }

    func testSplitDownInsideAColumnLeavesTheOtherColumnAlone() throws {
        let layout = try aBesideBOverC()
        let frames = rects(layout, CGSize(width: 1000, height: 600))
        assertRect(frames[a], 0, 0, 500, 600)
        assertRect(frames[b], 500, 0, 500, 300)
        assertRect(frames[c], 500, 300, 500, 300)
        XCTAssertEqual(layout.columns, 2)
        XCTAssertEqual(layout.rows, 2)
    }

    func testAFifthColumnIsRefused() throws {
        var layout = PaneLayout(pane: a)
        var last = a
        for n in 1...3 {
            let next = fresh(n)
            layout = try XCTUnwrap(layout.splitting(last, toward: .right, adding: next))
            last = next
        }
        XCTAssertEqual(layout.columns, 4)
        XCTAssertNil(layout.splitting(last, toward: .right, adding: fresh(9)))
        XCTAssertNil(layout.splitting(a, toward: .left, adding: fresh(9)))
        XCTAssertNotNil(layout.splitting(a, toward: .down, adding: fresh(9)))
    }

    func testAFifthRowIsRefusedEvenInsideAColumn() throws {
        var layout = try XCTUnwrap(PaneLayout(pane: a).splitting(a, toward: .right, adding: b))
        var last = b
        for n in 1...3 {
            let next = fresh(n)
            layout = try XCTUnwrap(layout.splitting(last, toward: .down, adding: next))
            last = next
        }
        XCTAssertEqual(layout.rows, 4)
        XCTAssertEqual(layout.columns, 2)
        XCTAssertNil(layout.splitting(last, toward: .down, adding: fresh(9)))
        XCTAssertNotNil(layout.splitting(a, toward: .down, adding: fresh(9)))
    }

    func testAFullGridHoldsSixteenPanesAndNoMore() throws {
        var layout = PaneLayout(pane: fresh(0))
        var tops = [fresh(0)]
        for column in 1...3 {
            let id = fresh(column * 10)
            layout = try XCTUnwrap(layout.splitting(tops[column - 1], toward: .right, adding: id))
            tops.append(id)
        }
        for (column, top) in tops.enumerated() {
            var last = top
            for row in 1...3 {
                let id = fresh(column * 10 + row)
                layout = try XCTUnwrap(layout.splitting(last, toward: .down, adding: id))
                last = id
            }
        }
        XCTAssertEqual(layout.paneIds.count, 16)
        for id in layout.paneIds {
            for direction in PaneDirection.allCases {
                XCTAssertNil(layout.splitting(id, toward: direction, adding: fresh(99)))
            }
        }
        let frames = rects(layout, CGSize(width: 1600, height: 800))
        assertRect(frames[fresh(0)], 0, 0, 400, 200)
        assertRect(frames[fresh(33)], 1200, 600, 400, 200)
    }

    func testClosingAMiddleColumnGivesItsSpaceToTheOthers() throws {
        let layout = try XCTUnwrap(try columnsABC().closing(b))
        let frames = rects(layout, CGSize(width: 900, height: 600))
        XCTAssertEqual(layout.paneIds, [a, c])
        assertRect(frames[a], 0, 0, 450, 600)
        assertRect(frames[c], 450, 0, 450, 600)
    }

    func testClosingUndoesASplit() throws {
        let before = try XCTUnwrap(PaneLayout(pane: a).splitting(a, toward: .right, adding: b))
        let after = try XCTUnwrap(before.splitting(b, toward: .down, adding: c))
        XCTAssertEqual(after.closing(c), before)
        XCTAssertEqual(before.closing(b), PaneLayout(pane: a))
    }

    func testTheLastPaneCannotBeClosed() {
        XCTAssertNil(PaneLayout(pane: a).closing(a))
        XCTAssertNil(PaneLayout(pane: a).closing(b))
    }

    func testClosingACollapsedColumnMergesIntoTheParentRow() throws {
        let stacked = try XCTUnwrap(PaneLayout(pane: a).splitting(a, toward: .down, adding: b))
        let nested = try XCTUnwrap(stacked.splitting(b, toward: .right, adding: c))
        let layout = try XCTUnwrap(nested.closing(a))
        XCTAssertEqual(layout.paneIds, [b, c])
        let frames = rects(layout, CGSize(width: 1000, height: 600))
        assertRect(frames[b], 0, 0, 500, 600)
        assertRect(frames[c], 500, 0, 500, 600)
    }

    func testNeighboursFollowTheGeometry() throws {
        let layout = try aBesideBOverC()
        XCTAssertEqual(layout.neighbor(of: a, toward: .right), b)
        XCTAssertEqual(layout.neighbor(of: b, toward: .left), a)
        XCTAssertEqual(layout.neighbor(of: c, toward: .left), a)
        XCTAssertEqual(layout.neighbor(of: b, toward: .down), c)
        XCTAssertEqual(layout.neighbor(of: c, toward: .up), b)
        XCTAssertNil(layout.neighbor(of: b, toward: .up))
        XCTAssertNil(layout.neighbor(of: a, toward: .left))
        XCTAssertNil(layout.neighbor(of: a, toward: .down))
    }

    func testTheNeighbourWithTheLongestSharedEdgeWins() throws {
        let layout = PaneLayout(root: .split(.columns, [
            PaneShare(.pane(a), 0.5),
            PaneShare(.split(.rows, [PaneShare(.pane(b), 0.25), PaneShare(.pane(c), 0.75)]), 0.5),
        ]))
        XCTAssertEqual(layout.neighbor(of: a, toward: .right), c)
    }

    func testDividersSitBetweenPanes() throws {
        let dividers = try aBesideBOverC().dividers(in: CGRect(x: 0, y: 0, width: 1000, height: 600))
        XCTAssertEqual(dividers.count, 2)
        XCTAssertEqual(dividers[0].axis, .columns)
        XCTAssertEqual(dividers[0].line, CGRect(x: 500, y: 0, width: 0, height: 600))
        XCTAssertEqual(dividers[1].axis, .rows)
        XCTAssertEqual(dividers[1].line, CGRect(x: 500, y: 300, width: 500, height: 0))
    }

    func testDraggingADividerResizesItsTwoPanes() throws {
        let layout = try columnsABC()
        let bounds = CGRect(x: 0, y: 0, width: 1200, height: 600)
        let first = layout.dividers(in: bounds)[0]
        let frames = rects(layout.movingDivider(first, to: 500), bounds.size)
        assertRect(frames[a], 0, 0, 500, 600)
        assertRect(frames[b], 500, 0, 300, 600)
        assertRect(frames[c], 800, 0, 400, 600)
    }

    func testADividerStopsAtTheMinimumPaneSize() throws {
        let layout = try XCTUnwrap(PaneLayout(pane: a).splitting(a, toward: .right, adding: b))
        let bounds = CGRect(x: 0, y: 0, width: 1000, height: 600)
        let divider = layout.dividers(in: bounds)[0]
        let narrow = rects(layout.movingDivider(divider, to: 40), bounds.size)
        assertRect(narrow[a], 0, 0, 280, 600)
        assertRect(narrow[b], 280, 0, 720, 600)
        let wide = rects(layout.movingDivider(divider, to: 990), bounds.size)
        assertRect(wide[a], 0, 0, 720, 600)
        assertRect(wide[b], 720, 0, 280, 600)
    }

    func testEqualizingRestoresEvenColumns() throws {
        let layout = try columnsABC()
        let bounds = CGRect(x: 0, y: 0, width: 1200, height: 600)
        let moved = layout.movingDivider(layout.dividers(in: bounds)[0], to: 500)
        let frames = rects(moved.equalizing(moved.dividers(in: bounds)[0]), bounds.size)
        assertRect(frames[a], 0, 0, 400, 600)
        assertRect(frames[b], 400, 0, 400, 600)
        assertRect(frames[c], 800, 0, 400, 600)
    }

    func testFitsChecksEveryPaneAgainstTheMinimum() throws {
        let layout = try columnsABC()
        XCTAssertTrue(layout.fits(in: CGSize(width: 840, height: 200)))
        XCTAssertFalse(layout.fits(in: CGSize(width: 830, height: 200)))
        XCTAssertFalse(layout.fits(in: CGSize(width: 840, height: 190)))
    }

    func testANewTabOpensBesideTheActiveOneAndTakesFocus() {
        var workspace = WorkspaceLayout(tab: tab1, pane: a)
        workspace.addTab(id: tab2, pane: b)
        workspace.selectTab(at: 0)
        workspace.addTab(id: tab3, pane: c)
        XCTAssertEqual(workspace.tabs.map(\.id), [tab1, tab3, tab2])
        XCTAssertEqual(workspace.activeIndex, 1)
        XCTAssertEqual(workspace.focusedPane, c)
    }

    func testTabsCycleAroundBothEnds() {
        var workspace = WorkspaceLayout(tab: tab1, pane: a)
        workspace.addTab(id: tab2, pane: b)
        workspace.addTab(id: tab3, pane: c)
        workspace.cycleTab(by: 1)
        XCTAssertEqual(workspace.activeIndex, 0)
        workspace.cycleTab(by: -1)
        XCTAssertEqual(workspace.activeIndex, 2)
    }

    func testClosingATabKeepsTheActiveTabActive() {
        var workspace = WorkspaceLayout(tab: tab1, pane: a)
        workspace.addTab(id: tab2, pane: b)
        workspace.addTab(id: tab3, pane: c)
        XCTAssertEqual(workspace.closeTab(at: 0), [a])
        XCTAssertEqual(workspace.activeTab.id, tab3)
        XCTAssertEqual(workspace.closeTab(at: 1), [c])
        XCTAssertEqual(workspace.activeTab.id, tab2)
        XCTAssertEqual(workspace.closeTab(at: 0), [])
        XCTAssertEqual(workspace.tabs.map(\.id), [tab2])
    }

    func testSplittingFocusesTheNewPaneAndClosingReturnsToItsNeighbour() {
        var workspace = WorkspaceLayout(tab: tab1, pane: a)
        let size = CGSize(width: 1200, height: 700)
        XCTAssertNil(workspace.split(toward: .right, adding: b, in: size))
        XCTAssertEqual(workspace.focusedPane, b)
        XCTAssertNil(workspace.split(toward: .down, adding: c, in: size))
        XCTAssertEqual(workspace.focusedPane, c)
        XCTAssertEqual(workspace.closeFocusedPane(), [c])
        XCTAssertEqual(workspace.focusedPane, b)
        XCTAssertEqual(workspace.closeFocusedPane(), [b])
        XCTAssertEqual(workspace.focusedPane, a)
        XCTAssertTrue(workspace.isSinglePane)
        XCTAssertEqual(workspace.closeFocusedPane(), [])
        XCTAssertEqual(workspace.paneIds, [a])
    }

    func testClosingTheOnlyPaneOfATabClosesTheTab() {
        var workspace = WorkspaceLayout(tab: tab1, pane: a)
        workspace.addTab(id: tab2, pane: b)
        XCTAssertEqual(workspace.closeFocusedPane(), [b])
        XCTAssertEqual(workspace.tabs.map(\.id), [tab1])
        XCTAssertEqual(workspace.focusedPane, a)
    }

    func testSplitsAreRefusedWithAReason() {
        var workspace = WorkspaceLayout(tab: tab1, pane: a)
        XCTAssertEqual(workspace.split(toward: .right, adding: b, in: CGSize(width: 500, height: 700)), .noRoom)
        XCTAssertEqual(workspace.split(toward: .down, adding: b, in: CGSize(width: 500, height: 390)), .noRoom)
        XCTAssertEqual(workspace.paneIds, [a])
        let wide = CGSize(width: 4000, height: 700)
        for n in 1...3 {
            XCTAssertNil(workspace.split(toward: .right, adding: fresh(n), in: wide))
        }
        XCTAssertEqual(workspace.split(toward: .right, adding: e, in: wide), .gridLimit(.columns))
        XCTAssertEqual(workspace.paneIds.count, 4)
    }

    func testFocusMovesByDirectionAndStaysPutAtAnEdge() {
        var workspace = WorkspaceLayout(tab: tab1, pane: a)
        let size = CGSize(width: 1200, height: 700)
        XCTAssertNil(workspace.split(toward: .right, adding: b, in: size))
        XCTAssertTrue(workspace.focus(toward: .left))
        XCTAssertEqual(workspace.focusedPane, a)
        XCTAssertFalse(workspace.focus(toward: .left))
        XCTAssertEqual(workspace.focusedPane, a)
    }

    func testMaximizingNeedsTwoPanesAndEndsWhenTheLayoutChanges() {
        var workspace = WorkspaceLayout(tab: tab1, pane: a)
        let size = CGSize(width: 1200, height: 700)
        workspace.toggleMaximized()
        XCTAssertFalse(workspace.activeTab.isMaximized)
        XCTAssertNil(workspace.split(toward: .right, adding: b, in: size))
        workspace.toggleMaximized()
        XCTAssertTrue(workspace.activeTab.isMaximized)
        XCTAssertFalse(workspace.focus(toward: .left))
        XCTAssertNil(workspace.split(toward: .down, adding: c, in: size))
        XCTAssertFalse(workspace.activeTab.isMaximized)
    }

    func testDockingATabPutsItsPanesBesideTheActiveTabAndRemovesTheTab() {
        let size = CGSize(width: 1200, height: 800)
        var workspace = WorkspaceLayout(tab: tab1, pane: a)
        workspace.addTab(id: tab2, pane: b)
        XCTAssertNil(workspace.split(toward: .down, adding: c, in: size))
        workspace.selectTab(at: 0)

        XCTAssertNil(workspace.dock(tabAt: 1, toward: .left, in: size))
        XCTAssertEqual(workspace.tabs.map(\.id), [tab1])
        XCTAssertEqual(workspace.activeIndex, 0)
        XCTAssertEqual(workspace.focusedPane, c)
        let frames = rects(workspace.activeTab.layout, size)
        assertRect(frames[b], 0, 0, 600, 400)
        assertRect(frames[c], 0, 400, 600, 400)
        assertRect(frames[a], 600, 0, 600, 800)
    }

    func testATabCanTakeThePlaceOfOnePane() {
        let size = CGSize(width: 1200, height: 800)
        var workspace = WorkspaceLayout(tab: tab1, pane: a)
        XCTAssertNil(workspace.split(toward: .right, adding: d, in: size))
        workspace.addTab(id: tab2, pane: b)
        XCTAssertNil(workspace.split(toward: .down, adding: c, in: size))
        workspace.selectTab(at: 0)

        XCTAssertNil(workspace.dock(tabAt: 1, replacing: d, in: size))
        XCTAssertEqual(workspace.tabs.map(\.id), [tab1])
        XCTAssertEqual(workspace.focusedPane, c)
        let frames = rects(workspace.activeTab.layout, size)
        XCTAssertNil(frames[d])
        assertRect(frames[a], 0, 0, 600, 800)
        assertRect(frames[b], 600, 0, 600, 400)
        assertRect(frames[c], 600, 400, 600, 400)
    }

    func testDockingIsRefusedWhenItWouldBreakTheGridOrLeaveNoRoom() {
        var workspace = WorkspaceLayout(tab: tab1, pane: a)
        workspace.addTab(id: tab2, pane: b)
        XCTAssertEqual(workspace.dock(tabAt: 0, toward: .right, in: CGSize(width: 500, height: 800)), .noRoom)
        XCTAssertEqual(workspace.tabs.map(\.id), [tab1, tab2])
        XCTAssertNil(workspace.dock(tabAt: 1, toward: .right, in: CGSize(width: 1200, height: 800)))
        XCTAssertEqual(workspace.tabs.map(\.id), [tab1, tab2])
    }

    func testMovingATabKeepsTheSameTabActive() {
        var workspace = WorkspaceLayout(tab: tab1, pane: a)
        workspace.addTab(id: tab2, pane: b)
        workspace.addTab(id: tab3, pane: c)
        XCTAssertEqual(workspace.activeTab.id, tab3)

        workspace.moveTab(from: 2, to: 0)
        XCTAssertEqual(workspace.tabs.map(\.id), [tab3, tab1, tab2])
        XCTAssertEqual(workspace.activeIndex, 0)

        workspace.moveTab(from: 1, to: 2)
        XCTAssertEqual(workspace.tabs.map(\.id), [tab3, tab2, tab1])
        XCTAssertEqual(workspace.activeIndex, 0)
    }

    func testClosingOtherTabsKeepsOneAndReportsTheRestsPanes() {
        var workspace = WorkspaceLayout(tab: tab1, pane: a)
        workspace.addTab(id: tab2, pane: b)
        workspace.addTab(id: tab3, pane: c)

        XCTAssertEqual(Set(workspace.closeOtherTabs(keeping: 1)), [a, c])
        XCTAssertEqual(workspace.tabs.map(\.id), [tab2])
        XCTAssertEqual(workspace.focusedPane, b)
    }

    func testADropLandsOnTheNearestSideOfTheEditor() {
        let rect = CGRect(x: 100, y: 50, width: 900, height: 600)
        XCTAssertEqual(PaneDropZone.direction(at: CGPoint(x: 150, y: 300), in: rect), .left)
        XCTAssertEqual(PaneDropZone.direction(at: CGPoint(x: 950, y: 300), in: rect), .right)
        XCTAssertEqual(PaneDropZone.direction(at: CGPoint(x: 550, y: 100), in: rect), .up)
        XCTAssertEqual(PaneDropZone.direction(at: CGPoint(x: 550, y: 600), in: rect), .down)
        XCTAssertNil(PaneDropZone.direction(at: CGPoint(x: 550, y: 20), in: rect))
        XCTAssertEqual(PaneDropZone.rect(for: .right, in: rect), CGRect(x: 550, y: 50, width: 450, height: 600))
        XCTAssertEqual(PaneDropZone.rect(for: .up, in: rect), CGRect(x: 100, y: 50, width: 900, height: 300))
    }

    func testTheTabStripScrollsOnlyOnceTabsWouldDropBelowTheirMinimumWidth() {
        XCTAssertFalse(TabStripLayout.scrolls(tabCount: 3, width: 224, spacing: 4, reserved: 72))
        XCTAssertTrue(TabStripLayout.scrolls(tabCount: 3, width: 223, spacing: 4, reserved: 72))
        XCTAssertTrue(TabStripLayout.scrolls(tabCount: 18, width: 900, spacing: 4, reserved: 72))
        XCTAssertFalse(TabStripLayout.scrolls(tabCount: 1, width: 120, spacing: 4, reserved: 72))
    }

    func testTabWidthUsesStandardWidthUntilCrowdedAndHonorsLockedWidthOnClose() {
        XCTAssertEqual(TabStripLayout.tabWidth(tabCount: 3, width: 1000, spacing: 4, reserved: 72), 172)
        XCTAssertEqual(TabStripLayout.tabWidth(tabCount: 8, width: 1000, spacing: 4, reserved: 72), 112)
        XCTAssertEqual(TabStripLayout.tabWidth(tabCount: 7, width: 1000, spacing: 4, reserved: 72, lockedWidth: 112), 112)
        XCTAssertEqual(TabStripLayout.tabWidth(tabCount: 8, width: 800, spacing: 4, reserved: 72, lockedWidth: 112), 87)
        XCTAssertEqual(TabStripLayout.tabWidth(tabCount: 25, width: 1000, spacing: 4, reserved: 72), 48)
    }

    func testASplitHalvesItsOwnPaneWhenSharingEvenlyWouldSqueezeANeighbour() {
        let size = CGSize(width: 1000, height: 600)
        let bounds = CGRect(origin: .zero, size: size)
        var workspace = WorkspaceLayout(tab: tab1, pane: a)
        XCTAssertNil(workspace.split(toward: .right, adding: b, in: size))
        workspace.moveDivider(workspace.activeTab.layout.dividers(in: bounds)[0], to: 720)
        workspace.focus(a)

        XCTAssertNil(workspace.split(toward: .right, adding: c, in: size))
        let frames = rects(workspace.activeTab.layout, size)
        assertRect(frames[a], 0, 0, 360, 600)
        assertRect(frames[c], 360, 0, 360, 600)
        assertRect(frames[b], 720, 0, 280, 600)
    }

    func testADividerStopsWhereTheNarrowestNestedPaneReachesItsMinimum() {
        let bounds = CGRect(x: 0, y: 0, width: 2000, height: 800)
        let layout = PaneLayout(root: .split(.columns, [
            PaneShare(.pane(a), 0.5),
            PaneShare(.split(.rows, [
                PaneShare(.split(.columns, [PaneShare(.pane(b), 0.25), PaneShare(.pane(c), 0.75)]), 0.5),
                PaneShare(.pane(d), 0.5),
            ]), 0.5),
        ]))
        let outer = layout.dividers(in: bounds).first { $0.path.isEmpty }
        guard let outer else { return XCTFail("missing outer divider") }

        let frames = rects(layout.movingDivider(outer, to: 1900), bounds.size)
        assertRect(frames[a], 0, 0, 880, 800)
        assertRect(frames[b], 880, 0, 280, 400)
        assertRect(frames[c], 1160, 0, 840, 400)
    }

    func testDetachPaneMovesPaneIntoAdjacentTabAndClearsMaximizeWhenSinglePaneRemains() {
        let size = CGSize(width: 1200, height: 700)
        var workspace = WorkspaceLayout(tab: tab1, pane: a)
        XCTAssertFalse(workspace.detachPane(a))

        XCTAssertNil(workspace.split(toward: .right, adding: b, in: size))
        XCTAssertNil(workspace.split(toward: .down, adding: c, in: size))
        XCTAssertEqual(workspace.activeTab.layout.paneIds, [a, b, c])

        XCTAssertTrue(workspace.detachPane(b))
        XCTAssertEqual(workspace.tabs.count, 2)
        XCTAssertEqual(workspace.activeIndex, 1)
        XCTAssertEqual(workspace.focusedPane, b)
        XCTAssertEqual(workspace.tabs[0].layout.paneIds, [a, c])
        XCTAssertEqual(workspace.tabs[1].layout.paneIds, [b])

        workspace.selectTab(at: 0)
        workspace.toggleMaximized()
        XCTAssertTrue(workspace.tabs[0].isMaximized)
        XCTAssertTrue(workspace.detachPane(c))
        XCTAssertEqual(workspace.tabs.count, 3)
        XCTAssertEqual(workspace.activeIndex, 1)
        XCTAssertEqual(workspace.focusedPane, c)
        XCTAssertEqual(workspace.tabs[0].layout.paneIds, [a])
        XCTAssertFalse(workspace.tabs[0].isMaximized)
        XCTAssertEqual(workspace.tabs[1].layout.paneIds, [c])
        XCTAssertEqual(workspace.tabs[2].layout.paneIds, [b])
    }

    func testUnsplitTabExpandsPanesIntoIndividualTabsPreservingFocusAndActiveTab() {
        let size = CGSize(width: 1200, height: 700)
        var workspace = WorkspaceLayout(tab: tab1, pane: a)
        XCTAssertFalse(workspace.unsplitTab(at: 0))

        XCTAssertNil(workspace.split(toward: .right, adding: b, in: size))
        XCTAssertNil(workspace.split(toward: .down, adding: c, in: size))
        workspace.focus(b)
        workspace.addTab(id: tab2, pane: d)

        XCTAssertTrue(workspace.unsplitTab(at: 0))
        XCTAssertEqual(workspace.tabs.count, 4)
        XCTAssertEqual(workspace.tabs.map { $0.layout.paneIds }, [[a], [b], [c], [d]])
        XCTAssertEqual(workspace.activeTab.id, tab2)
        XCTAssertEqual(workspace.activeIndex, 3)
        XCTAssertEqual(workspace.tabs[1].id, tab1)

        var activeSplit = WorkspaceLayout(tab: tab1, pane: a)
        XCTAssertNil(activeSplit.split(toward: .right, adding: b, in: size))
        XCTAssertNil(activeSplit.split(toward: .down, adding: c, in: size))
        activeSplit.focus(b)
        XCTAssertTrue(activeSplit.unsplitTab(at: 0))
        XCTAssertEqual(activeSplit.tabs.map { $0.layout.paneIds }, [[a], [b], [c]])
        XCTAssertEqual(activeSplit.activeIndex, 1)
        XCTAssertEqual(activeSplit.focusedPane, b)
        XCTAssertEqual(activeSplit.activeTab.id, tab1)
    }
}
