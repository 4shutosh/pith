import AppKit
import Foundation
import PithCore
import PithMacCore
import SwiftUI
import XCTest
@testable import PithMacApp

@MainActor
private final class HarnessState: ObservableObject {
    @Published var showSearch = false
    @Published var showSidebar = true
    @Published var sidebarCompact = false
    @Published var sidebarPeek = false
    @Published var themeMode: ThemeMode = .dark
}

private struct HarnessHostView: View {
    let controller: OutlinerController
    let shortcuts: ShortcutStore
    let keyRouter: KeyRouter
    @ObservedObject var state: HarnessState

    var body: some View {
        ContentView(
            controller: controller,
            shortcuts: shortcuts,
            showSearch: $state.showSearch,
            showSidebar: $state.showSidebar,
            sidebarCompact: $state.sidebarCompact,
            sidebarPeek: $state.sidebarPeek,
            themeMode: $state.themeMode,
            keyRouter: keyRouter,
            monitorSystemEvents: false
        )
    }
}

@MainActor
private final class AppKeyboardHarness {
    let graph: PithGraph
    let shortcuts: ShortcutStore
    let controller: OutlinerController
    let keyRouter: KeyRouter
    let state: HarnessState
    let window: NSWindow
    private let defaults: UserDefaults
    private let suiteName: String

    init(_ testCase: XCTestCase) throws {
        suiteName = try TestDefaults.suiteName()
        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        let name = suiteName
        testCase.addTeardownBlock { try TestDefaults.remove(name) }
        shortcuts = ShortcutStore(defaults: defaults, storageKey: "bindings")
        graph = try PithGraph.openInMemory()
        controller = try OutlinerController(graph: graph, shortcuts: shortcuts)
        keyRouter = KeyRouter()
        state = HarnessState()

        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1280, height: 820),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        let host = NSHostingView(
            rootView: HarnessHostView(
                controller: controller,
                shortcuts: shortcuts,
                keyRouter: keyRouter,
                state: state
            )
        )
        host.frame = NSRect(x: 0, y: 0, width: 1280, height: 820)
        window.contentView = host
        window.layoutIfNeeded()
        pump()
    }

    func tearDown() {
        window.contentView = nil
        pump()
    }

    func pump(_ seconds: TimeInterval = 0.04) {
        window.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
        window.layoutIfNeeded()
    }

    @discardableResult
    func press(_ combo: KeyCombo, editing: Bool = false, ime: Bool = false) -> Bool {
        let stroke = makeStroke(key: combo.key.key, modifiers: combo.modifiers.nsFlags, editing: editing, ime: ime)
        let handled = keyRouter.dispatch(stroke)
        pump()
        return handled
    }

    @discardableResult
    func press(
        _ key: Key,
        modifiers: NSEvent.ModifierFlags = [],
        editing: Bool = false,
        ime: Bool = false
    ) -> Bool {
        let stroke = makeStroke(key: key, modifiers: modifiers, editing: editing, ime: ime)
        let handled = keyRouter.dispatch(stroke)
        pump()
        return handled
    }

    private func makeStroke(
        key: Key,
        modifiers: NSEvent.ModifierFlags,
        editing: Bool,
        ime: Bool
    ) -> KeyStroke {
        switch key {
        case .returnKey: return KeyStroke(keyCode: 36, characters: "\r", modifiers: modifiers, isEditingText: editing, isComposingIME: ime)
        case .escape: return KeyStroke(keyCode: 53, characters: "\u{1B}", modifiers: modifiers, isEditingText: editing, isComposingIME: ime)
        case .up: return KeyStroke(keyCode: 126, characters: nil, modifiers: modifiers, isEditingText: editing, isComposingIME: ime)
        case .down: return KeyStroke(keyCode: 125, characters: nil, modifiers: modifiers, isEditingText: editing, isComposingIME: ime)
        case .left: return KeyStroke(keyCode: 123, characters: nil, modifiers: modifiers, isEditingText: editing, isComposingIME: ime)
        case .right: return KeyStroke(keyCode: 124, characters: nil, modifiers: modifiers, isEditingText: editing, isComposingIME: ime)
        case .tab: return KeyStroke(keyCode: 48, characters: "\t", modifiers: modifiers, isEditingText: editing, isComposingIME: ime)
        case .backspace: return KeyStroke(keyCode: 51, characters: "\u{7F}", modifiers: modifiers, isEditingText: editing, isComposingIME: ime)
        case .forwardDelete: return KeyStroke(keyCode: 117, characters: nil, modifiers: modifiers, isEditingText: editing, isComposingIME: ime)
        case .pageUp: return KeyStroke(keyCode: 116, characters: nil, modifiers: modifiers, isEditingText: editing, isComposingIME: ime)
        case .pageDown: return KeyStroke(keyCode: 121, characters: nil, modifiers: modifiers, isEditingText: editing, isComposingIME: ime)
        case let .character(ch): return KeyStroke(keyCode: 0, characters: ch, modifiers: modifiers, isEditingText: editing, isComposingIME: ime)
        case let .other(code): return KeyStroke(keyCode: code, characters: nil, modifiers: modifiers, isEditingText: editing, isComposingIME: ime)
        }
    }
}

@MainActor
final class KeyboardJourneyTests: XCTestCase {
    private let setupMeta = FfiTxMeta(writer: .user, actor: "me", session: nil, summary: "seed", undoGroup: nil)

    func testNoDefaultShortcutsConflictInOverlappingScopes() throws {
        let defaults = try TestDefaults.make(self)
        let store = ShortcutStore(defaults: defaults, storageKey: "bindings")

        for action in AppAction.allCases {
            guard let combo = action.defaultCombo else { continue }
            let conflicts = store.conflicts(for: combo, assigning: action)
            XCTAssertEqual(conflicts, [], "Default shortcut \(combo.displayString) for \(action.rawValue) conflicts with \(conflicts)")
        }
    }

    func testRealWindowNavigatesAllScreensRebindsShortcutAndRespectsHistory() throws {
        let harness = try AppKeyboardHarness(self)
        defer { harness.tearDown() }

        let pageId = newId()
        _ = try harness.graph.applyOps(ops: [
            .createPage(id: pageId, title: "Roadmap", journalDay: nil, documentMode: false),
        ], meta: setupMeta)
        harness.controller.applyChanges()
        harness.pump()

        XCTAssertEqual(harness.keyRouter.registrationCount(in: .global), 1)
        XCTAssertEqual(harness.keyRouter.registrationCount(in: .screen), 1)
        XCTAssertEqual(harness.keyRouter.registrationCount(in: .overlay), 0)

        let openAllPages = try XCTUnwrap(AppAction.openAllPages.defaultCombo)
        XCTAssertTrue(harness.press(openAllPages))
        XCTAssertEqual(harness.controller.listScreen, .allPages)
        XCTAssertEqual(harness.keyRouter.registrationCount(in: .screen), 1)
        XCTAssertEqual(harness.controller.directory.selectedTab, .journals)

        harness.controller.directory.selectedTab = .pages
        harness.pump()
        XCTAssertTrue(harness.press(.down))
        XCTAssertTrue(harness.press(.character("s")))
        XCTAssertEqual(harness.controller.favoritePages.map(\.title), ["Roadmap"])

        let openShortcuts = try XCTUnwrap(AppAction.openShortcuts.defaultCombo)
        XCTAssertTrue(harness.press(openShortcuts))
        XCTAssertEqual(harness.controller.listScreen, .shortcuts)
        XCTAssertEqual(harness.keyRouter.registrationCount(in: .screen), 1)

        XCTAssertTrue(harness.press(.down))
        XCTAssertTrue(harness.press(.returnKey))
        XCTAssertEqual(harness.keyRouter.registrationCount(in: .overlay), 1)

        let rebound = KeyCombo(.character("k"), [.command, .option])
        XCTAssertTrue(harness.press(rebound))
        XCTAssertEqual(harness.keyRouter.registrationCount(in: .overlay), 0)
        XCTAssertEqual(harness.shortcuts.combo(for: .openPalette), rebound)

        let oldPalette = try XCTUnwrap(AppAction.openPalette.defaultCombo)
        XCTAssertFalse(harness.press(oldPalette))
        XCTAssertFalse(harness.state.showSearch)

        XCTAssertTrue(harness.press(rebound))
        XCTAssertTrue(harness.state.showSearch)
        XCTAssertEqual(harness.keyRouter.registrationCount(in: .overlay), 1)

        XCTAssertTrue(harness.press(.escape))
        XCTAssertFalse(harness.state.showSearch)
        XCTAssertEqual(harness.keyRouter.registrationCount(in: .overlay), 0)

        XCTAssertTrue(harness.press(try XCTUnwrap(AppAction.goBack.defaultCombo)))
        XCTAssertEqual(harness.controller.listScreen, .allPages)

        XCTAssertTrue(harness.press(try XCTUnwrap(AppAction.goForward.defaultCombo)))
        XCTAssertEqual(harness.controller.listScreen, .shortcuts)

        XCTAssertTrue(harness.press(try XCTUnwrap(AppAction.openSettings.defaultCombo)))
        XCTAssertEqual(harness.controller.listScreen, .settings)
    }

    func testFindInPageOverlayBlocksLowerLayersAndExpandCollapseAllWorkByKeyboard() throws {
        let harness = try AppKeyboardHarness(self)
        defer { harness.tearDown() }

        let pageId = newId()
        let parent = newId()
        let child = newId()
        _ = try harness.graph.applyOps(ops: [
            .createPage(id: pageId, title: "Design", journalDay: nil, documentMode: false),
            .insertBlock(id: parent, pageId: pageId, parentId: nil, orderKey: try orderKeyBetween(lower: nil, upper: nil), content: "Parent note"),
            .insertBlock(id: child, pageId: pageId, parentId: parent, orderKey: try orderKeyBetween(lower: nil, upper: nil), content: "Child note"),
        ], meta: setupMeta)
        harness.controller.selectPage(pageId)
        harness.pump()

        XCTAssertEqual(harness.controller.rows.count, 2)

        XCTAssertTrue(harness.press(try XCTUnwrap(AppAction.findInPage.defaultCombo)))
        XCTAssertTrue(harness.controller.find.isOpen)
        XCTAssertEqual(harness.keyRouter.registrationCount(in: .overlay), 1)

        XCTAssertFalse(harness.press(try XCTUnwrap(AppAction.openAllPages.defaultCombo)))
        XCTAssertNil(harness.controller.listScreen)

        XCTAssertTrue(harness.press(.escape, editing: true))
        XCTAssertFalse(harness.controller.find.isOpen)
        XCTAssertEqual(harness.keyRouter.registrationCount(in: .overlay), 0)

        XCTAssertTrue(harness.press(try XCTUnwrap(AppAction.collapseAll.defaultCombo)))
        XCTAssertEqual(harness.controller.rows.count, 1)

        XCTAssertTrue(harness.press(try XCTUnwrap(AppAction.expandAll.defaultCombo)))
        XCTAssertEqual(harness.controller.rows.count, 2)
    }

    func testWindowShortcutsAndIMESafetyInRealWindow() throws {
        let harness = try AppKeyboardHarness(self)
        defer { harness.tearDown() }

        let toggleSidebar = try XCTUnwrap(AppAction.toggleSidebar.defaultCombo)
        XCTAssertTrue(harness.state.showSidebar)
        XCTAssertTrue(harness.press(toggleSidebar))
        XCTAssertFalse(harness.state.showSidebar)
        XCTAssertTrue(harness.press(toggleSidebar))
        XCTAssertTrue(harness.state.showSidebar)

        XCTAssertFalse(harness.press(try XCTUnwrap(AppAction.openPalette.defaultCombo), editing: true, ime: true))
        XCTAssertFalse(harness.state.showSearch)
    }
}

@MainActor
final class DocumentKeyboardJourneyTests: XCTestCase {
    private let meta = FfiTxMeta(writer: .user, actor: "me", session: nil, summary: "seed", undoGroup: nil)

    private func documentView(in view: NSView?) -> DocumentTextView? {
        guard let view else { return nil }
        if let found = view as? DocumentTextView { return found }
        return view.subviews.lazy.compactMap { self.documentView(in: $0) }.first
    }

    private func send(
        _ harness: AppKeyboardHarness,
        _ characters: String,
        keyCode: UInt16 = 0,
        modifiers: NSEvent.ModifierFlags = []
    ) throws {
        let event = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0,
            windowNumber: harness.window.windowNumber, context: nil,
            characters: characters, charactersIgnoringModifiers: characters,
            isARepeat: false, keyCode: keyCode
        ))
        let editing = harness.window.firstResponder is NSTextView
        if !harness.keyRouter.dispatch(KeyStroke(event: event, isEditingText: editing)) {
            harness.window.sendEvent(event)
        }
        harness.pump()
    }

    private func type(_ harness: AppKeyboardHarness, _ text: String) throws {
        for character in text {
            try send(harness, String(character))
        }
    }

    private func openDocument(_ harness: AppKeyboardHarness, text: String) throws -> (String, DocumentTextView) {
        _ = try harness.graph.startPage(title: "Doc", meta: meta)
        let page = try XCTUnwrap(try harness.graph.getPageByTitle(title: "Doc"))
        _ = try harness.graph.setPageDocumentMode(pageId: page.id, documentMode: true, meta: meta)
        let empty = try harness.graph.readDocument(pageId: page.id)
        _ = try harness.graph.applyDocumentEdit(pageId: page.id, base: empty.paragraphs, editStart: 0, editEnd: 0, replacement: text, meta: meta)
        harness.controller.applyChanges()
        harness.controller.selectPage(page.id)
        harness.window.makeKeyAndOrderFront(nil)
        harness.pump(0.2)
        harness.controller.focusEditor()
        harness.pump(0.2)
        let view = try XCTUnwrap(documentView(in: harness.window.contentView))
        XCTAssertTrue(harness.window.firstResponder === view)
        view.setSelectedRange(NSRange(location: (view.string as NSString).length, length: 0))
        return (page.id, view)
    }

    private func stored(_ harness: AppKeyboardHarness, _ pageId: String) throws -> String {
        try harness.graph.readDocument(pageId: pageId).text
    }

    private func attribute(_ key: NSAttributedString.Key, at location: Int, in view: DocumentTextView) -> Any? {
        view.textStorage?.attribute(key, at: location, effectiveRange: nil)
    }

    func testListsShowBulletsAsTypedAndTabMovesThemBetweenThreeLevels() throws {
        let harness = try AppKeyboardHarness(self)
        defer { harness.tearDown() }
        let (pageId, view) = try openDocument(harness, text: "Intro")
        try send(harness, "\r", keyCode: 36)

        try type(harness, "- ")
        XCTAssertEqual(view.string, "Intro\n\n- ")
        XCTAssertEqual(attribute(.pithBullet, at: 7, in: view) as? Int, BulletShape.disc.rawValue)

        try type(harness, "one")
        try send(harness, "\t", keyCode: 48)
        XCTAssertEqual(view.string, "Intro\n\n  - one")
        XCTAssertEqual(view.selectedRange(), NSRange(location: 14, length: 0))
        XCTAssertEqual(attribute(.pithHidden, at: 7, in: view) as? Bool, true)
        XCTAssertEqual(attribute(.pithBullet, at: 9, in: view) as? Int, BulletShape.ring.rawValue)
        let levelOne = try XCTUnwrap(attribute(.paragraphStyle, at: 7, in: view) as? NSParagraphStyle)
        XCTAssertEqual(levelOne.headIndent, 24 + 26)

        try send(harness, "\t", keyCode: 48)
        try send(harness, "\t", keyCode: 48)
        XCTAssertEqual(view.string, "Intro\n\n    - one")
        let levelTwo = try XCTUnwrap(attribute(.paragraphStyle, at: 7, in: view) as? NSParagraphStyle)
        XCTAssertEqual(levelTwo.headIndent, 48 + 26)
        XCTAssertEqual(attribute(.pithBullet, at: 11, in: view) as? Int, BulletShape.square.rawValue)

        try send(harness, "\u{19}", keyCode: 48, modifiers: .shift)
        XCTAssertEqual(view.string, "Intro\n\n  - one")
        try send(harness, "\r", keyCode: 36)
        try type(harness, "two")
        XCTAssertEqual(view.string, "Intro\n\n  - one\n  - two")

        try send(harness, "\u{19}", keyCode: 48, modifiers: .shift)
        try send(harness, "\u{19}", keyCode: 48, modifiers: .shift)
        XCTAssertEqual(view.string, "Intro\n\n  - one\n- two")

        view.setSelectedRange(NSRange(location: 0, length: 0))
        try send(harness, "\t", keyCode: 48)
        XCTAssertEqual(view.string, "\tIntro\n\n  - one\n- two")

        harness.controller.document.flush()
        XCTAssertEqual(try stored(harness, pageId), "\tIntro\n\n  - one\n- two")
    }

    func testWritingKeysInADocument() throws {
        let harness = try AppKeyboardHarness(self)
        defer { harness.tearDown() }
        let (pageId, view) = try openDocument(harness, text: "Intro")

        try type(harness, " text")
        XCTAssertEqual(view.string, "Intro text")

        try send(harness, "\r", keyCode: 36)
        XCTAssertEqual(view.string, "Intro text\n\n")
        XCTAssertEqual(try stored(harness, pageId), "Intro text\n\n")

        try type(harness, "- one")
        try send(harness, "\r", keyCode: 36)
        try type(harness, "two")
        XCTAssertEqual(view.string, "Intro text\n\n- one\n- two")

        try send(harness, "\r", keyCode: 36, modifiers: .shift)
        try type(harness, "soft")
        XCTAssertEqual(view.string, "Intro text\n\n- one\n- two\nsoft")

        try send(harness, "\u{7f}", keyCode: 51, modifiers: .command)
        XCTAssertEqual(view.string, "Intro text\n\n- one\n- two\n")

        view.setSelectedRange(NSRange(location: 0, length: 5))
        try send(harness, "b", keyCode: 11, modifiers: .command)
        XCTAssertTrue(view.string.hasPrefix("**Intro** text"))

        view.setSelectedRange(NSRange(location: (view.string as NSString).length, length: 0))
        try type(harness, "see [[")
        XCTAssertEqual(view.string, "**Intro** text\n\n- one\n- two\nsee [[]]")
        XCTAssertEqual(view.selectedRange().location, (view.string as NSString).length - 2)
    }

    func testEscapeLeavesEditingAndReturnComesBackWithoutAddingBlocks() throws {
        let harness = try AppKeyboardHarness(self)
        defer { harness.tearDown() }
        let (pageId, view) = try openDocument(harness, text: "Intro")
        try type(harness, "!")

        try send(harness, "\u{1b}", keyCode: 53)
        XCTAssertFalse(harness.window.firstResponder === view)
        XCTAssertEqual(try stored(harness, pageId), "Intro!")

        try send(harness, "", keyCode: 125)
        XCTAssertTrue(harness.window.firstResponder === view)

        try send(harness, "\u{1b}", keyCode: 53)
        try send(harness, "\r", keyCode: 36)
        XCTAssertTrue(harness.window.firstResponder === view)
        XCTAssertEqual(try harness.graph.readDocument(pageId: pageId).paragraphs.count, 1)
        XCTAssertEqual(try stored(harness, pageId), "Intro!")
    }

    func testInsertTableAddsATableAsItsOwnParagraph() throws {
        let harness = try AppKeyboardHarness(self)
        defer { harness.tearDown() }
        let (_, view) = try openDocument(harness, text: "Intro")
        harness.controller.perform(.insertTable)
        harness.pump()
        XCTAssertEqual(view.string, "Intro\n\n| Column 1 | Column 2 |\n| --- | --- |\n|   |   |\n|   |   |")
    }

    func testAReturnInsideACodeFenceStaysInTheFence() throws {
        let harness = try AppKeyboardHarness(self)
        defer { harness.tearDown() }
        let (_, view) = try openDocument(harness, text: "```\nlet a = 1")
        try send(harness, "\r", keyCode: 36)
        try type(harness, "b")
        XCTAssertEqual(view.string, "```\nlet a = 1\nb")
    }

    func testADiagramReplacesItsSourceOnceItHasRendered() throws {
        let harness = try AppKeyboardHarness(self)
        defer { harness.tearDown() }
        let source = "graph LR\n  Journey\(UUID().uuidString.prefix(6)) --> Done"
        let (_, view) = try openDocument(harness, text: "Intro\n\n```mermaid\n\(source)\n```")
        try send(harness, "\u{1b}", keyCode: 53)
        let storage = try XCTUnwrap(view.textStorage)
        let fence = (storage.string as NSString).range(of: "```mermaid").location
        let deadline = Date().addingTimeInterval(10)
        while storage.attribute(.pithReplacement, at: fence, effectiveRange: nil) == nil, Date() < deadline {
            harness.pump(0.1)
        }
        let replacement = try XCTUnwrap(storage.attribute(.pithReplacement, at: fence, effectiveRange: nil) as? BlockReplacement)
        guard case .diagram = replacement.content else { return XCTFail("expected a rendered diagram") }
    }
}
