// SPDX-License-Identifier: GPL-3.0-or-later
import XCTest
@testable import SnippyCore

final class KeyComboTests: XCTestCase {

    private let names: (UInt32) -> String? = { code in
        [KeyCodes.one: "1", KeyCodes.o: "o", KeyCodes.grave: "`"][code]
    }

    func testDisplayUsesCanonicalModifierOrder() {
        let combo = KeyCombo(keyCode: KeyCodes.o, modifiers: [.command, .option, .control, .shift])
        XCTAssertEqual(combo.displayString(keyName: names), "⌃⌥⇧⌘O")
        XCTAssertEqual(combo.displayParts(keyName: names), ["⌃", "⌥", "⇧", "⌘", "O"])
    }

    func testSpecialKeysAreLayoutIndependent() {
        XCTAssertEqual(KeyCombo(keyCode: KeyCodes.space, modifiers: [.option]).displayString(keyName: { _ in "x" }), "⌥Space")
        XCTAssertEqual(KeyCombo(keyCode: KeyCodes.functionKeys[11], modifiers: []).displayString(keyName: names), "F12")
        XCTAssertEqual(KeyCombo(keyCode: KeyCodes.upArrow, modifiers: [.command]).displayString(keyName: names), "⌘↑")
    }

    func testUnknownKeyFallsBack() {
        XCTAssertEqual(KeyCombo(keyCode: 0x5F, modifiers: [.command]).displayString(keyName: { _ in nil }), "⌘Key 95")
    }

    func testRawValueRoundTrip() {
        let combo = KeyCombo(keyCode: KeyCodes.one, modifiers: [.command, .shift])
        XCTAssertEqual(combo.rawValue, "18:768")
        XCTAssertEqual(KeyCombo(rawValue: combo.rawValue), combo)
        XCTAssertNil(KeyCombo(rawValue: ""))
        XCTAssertNil(KeyCombo(rawValue: "abc"))
        XCTAssertNil(KeyCombo(rawValue: "1:2:3"))
    }

    func testCocoaFlagConversionRoundTrips() {
        // NSEvent.ModifierFlags: shift 1<<17, control 1<<18, option 1<<19, command 1<<20; plus noise bits.
        let cocoa: UInt = (1 << 17) | (1 << 20) | (1 << 16) /* caps lock, ignored */
        let mods = KeyCombo.Modifiers(cocoaFlags: cocoa)
        XCTAssertEqual(mods, [.shift, .command])
        XCTAssertEqual(mods.cocoaFlags, (1 << 17) | (1 << 20))
    }

    func testGlobalShortcutValidity() {
        XCTAssertFalse(KeyCombo(keyCode: KeyCodes.a, modifiers: []).isValidGlobalShortcut)
        XCTAssertFalse(KeyCombo(keyCode: KeyCodes.a, modifiers: [.shift]).isValidGlobalShortcut)
        XCTAssertTrue(KeyCombo(keyCode: KeyCodes.a, modifiers: [.option]).isValidGlobalShortcut)
        XCTAssertTrue(KeyCombo(keyCode: KeyCodes.functionKeys[0], modifiers: []).isValidGlobalShortcut)
    }

    func testCodable() throws {
        let combo = KeyCombo(keyCode: KeyCodes.two, modifiers: [.command, .shift])
        let data = try JSONEncoder().encode(combo)
        XCTAssertEqual(try JSONDecoder().decode(KeyCombo.self, from: data), combo)
    }
}
