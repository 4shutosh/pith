import AppKit
import PithCore
import PithMacCore
import XCTest

@MainActor
final class ShortcutRulesTests: XCTestCase {
    private func freshStore() throws -> ShortcutStore {
        ShortcutStore(defaults: try TestDefaults.make(self))
    }

    func testAShiftedSymbolKeyIsReadAsItsBaseKey() throws {
        let event = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [.command, .shift], timestamp: 0,
            windowNumber: 0, context: nil, characters: ">", charactersIgnoringModifiers: ">",
            isARepeat: false, keyCode: 47
        ))
        let stroke = KeyStroke(event: event)
        XCTAssertEqual(stroke.key, .character("."))
        XCTAssertEqual(try freshStore().action(matching: stroke, in: .global), .collapseAll)
        XCTAssertEqual(KeyCombo(stroke: stroke)?.displayString, "⇧⌘.")
    }

    func testBindingsNeedACommandLikeModifierAndCannotTakeSystemShortcuts() throws {
        let store = try freshStore()
        XCTAssertEqual(store.problem(with: KeyCombo(.returnKey), for: .openPalette), .needsModifier)
        XCTAssertEqual(store.problem(with: KeyCombo(.character("x"), [.shift]), for: .bold), .needsModifier)
        XCTAssertEqual(store.problem(with: KeyCombo(.character("c"), [.command]), for: .toggleFavorite), .reservedBySystem("Copy"))
        XCTAssertEqual(store.problem(with: KeyCombo(.character("z"), [.command, .shift]), for: .bold), .reservedBySystem("Redo"))
        XCTAssertEqual(store.problem(with: KeyCombo(.backspace, [.command]), for: .convertToDocument), .reservedBySystem("Delete to Line Start"))
        XCTAssertEqual(store.problem(with: KeyCombo(.right, [.option]), for: .bold), .reservedBySystem("Move Word Right"))
        XCTAssertNil(store.problem(with: KeyCombo(.up, [.option]), for: .moveBlockUp))
        XCTAssertNil(store.problem(with: KeyCombo(.character("a"), [.command]), for: .expandSelection))
        XCTAssertNil(store.problem(with: KeyCombo(.character("e"), [.control]), for: .openJournals))
    }

    func testASavedBindingThatTakesATextEditingKeyIsDroppedOnLoad() throws {
        let defaults = try TestDefaults.make(self)
        let saved = #"{"convertToDocument":{"combo":{"modifiers":1,"key":{"backspace":{}}}},"findInPage":{"combo":{"modifiers":5,"key":{"character":{"_0":"e"}}}}}"#
        defaults.set(Data(saved.utf8), forKey: "pith.shortcuts.v1")
        let store = ShortcutStore(defaults: defaults)
        XCTAssertNil(store.combo(for: .convertToDocument))
        XCTAssertEqual(store.combo(for: .findInPage), KeyCombo(.character("e"), [.command, .option]))
    }

    func testThePaletteShowsOnlyTheStoreBindingIncludingNone() throws {
        let store = try freshStore()
        store.set(nil, for: .toggleFavorite)
        store.set(KeyCombo(.character("e"), [.command, .option]), for: .findInPage)
        let controller = try OutlinerController(graph: try PithGraph.openInMemory(), shortcuts: store)
        controller.openPageByTitle("Roadmap")
        let items = Dictionary(uniqueKeysWithValues: controller.paletteItems.map { ($0.action, $0.shortcut) })
        XCTAssertEqual(items[.toggleFavorite], .some(nil))
        XCTAssertEqual(items[.findInPage], .some("⌥⌘E"))
        XCTAssertEqual(items[.deletePage], .some(nil))
        XCTAssertNil(items[.openPalette])
        XCTAssertNil(items[.bold])
    }

    func testNewWindowAndNewPageUseNonConflictingMacDefaultsAndTabNumbersAreReserved() throws {
        let store = try freshStore()
        XCTAssertEqual(store.combo(for: .newWindow), KeyCombo(.character("n"), [.command]))
        XCTAssertEqual(store.combo(for: .newPage), KeyCombo(.character("n"), [.command, .shift]))
        XCTAssertEqual(store.combo(for: .newTab), KeyCombo(.character("t"), [.command]))

        for digit in 1...9 {
            XCTAssertEqual(
                store.problem(with: KeyCombo(.character("\(digit)"), [.command]), for: .toggleFavorite),
                .reservedBySystem("Switch Tab")
            )
        }
    }

    func testGlobalActionTitlesAreUniqueAndDefaultsAvoidSystemReservedShortcuts() {
        var seenTitles: [String: AppAction] = [:]
        for action in AppAction.allCases where action.scope == .global {
            if let existing = seenTitles[action.title] {
                XCTFail("Duplicate global action title \"\(action.title)\" on \(existing.rawValue) and \(action.rawValue)")
            }
            seenTitles[action.title] = action
        }

        let exempted: Set<AppAction> = [.openSettings, .expandSelection]
        for action in AppAction.allCases {
            guard !exempted.contains(action), let combo = action.defaultCombo else { continue }
            XCTAssertNil(
                KeyCombo.systemReserved[combo],
                "\(action.rawValue) default \(combo.displayString) conflicts with system shortcut \(KeyCombo.systemReserved[combo] ?? "")"
            )
        }
    }
}
