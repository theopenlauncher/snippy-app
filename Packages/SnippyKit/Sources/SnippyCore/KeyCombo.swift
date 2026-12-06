// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// A keyboard shortcut: a virtual key code plus modifiers.
///
/// Modifiers use the **Carbon** bit layout (`cmdKey`, `shiftKey`, …) because global hotkeys are
/// registered through `RegisterEventHotKey`. Conversion from AppKit's `NSEvent.ModifierFlags`
/// raw value is provided so this type stays free of AppKit.
public struct KeyCombo: Hashable, Sendable, Codable {

    public struct Modifiers: OptionSet, Hashable, Sendable, Codable {
        public let rawValue: UInt32
        public init(rawValue: UInt32) { self.rawValue = rawValue }

        // Carbon values from <HIToolbox/Events.h>.
        public static let command = Modifiers(rawValue: 1 << 8)   // cmdKey
        public static let shift   = Modifiers(rawValue: 1 << 9)   // shiftKey
        public static let option  = Modifiers(rawValue: 1 << 11)  // optionKey
        public static let control = Modifiers(rawValue: 1 << 12)  // controlKey

        /// Builds Carbon modifiers from an `NSEvent.ModifierFlags.rawValue`.
        public init(cocoaFlags: UInt) {
            var result: Modifiers = []
            if cocoaFlags & (1 << 17) != 0 { result.insert(.shift) }
            if cocoaFlags & (1 << 18) != 0 { result.insert(.control) }
            if cocoaFlags & (1 << 19) != 0 { result.insert(.option) }
            if cocoaFlags & (1 << 20) != 0 { result.insert(.command) }
            self = result
        }

        /// The equivalent `NSEvent.ModifierFlags.rawValue`.
        public var cocoaFlags: UInt {
            var flags: UInt = 0
            if contains(.shift) { flags |= 1 << 17 }
            if contains(.control) { flags |= 1 << 18 }
            if contains(.option) { flags |= 1 << 19 }
            if contains(.command) { flags |= 1 << 20 }
            return flags
        }

        /// Glyphs in Apple's canonical order: ⌃ ⌥ ⇧ ⌘.
        public var glyphs: [String] {
            var result: [String] = []
            if contains(.control) { result.append("⌃") }
            if contains(.option) { result.append("⌥") }
            if contains(.shift) { result.append("⇧") }
            if contains(.command) { result.append("⌘") }
            return result
        }
    }

    public var keyCode: UInt32
    public var modifiers: Modifiers

    public init(keyCode: UInt32, modifiers: Modifiers) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    /// Whether this combination can be used as a *global* hotkey. A global shortcut needs at least
    /// one modifier other than Shift, unless the key is a function key (F1–F20); otherwise it would
    /// hijack ordinary typing in every app.
    public var isValidGlobalShortcut: Bool {
        if KeyCodes.isFunctionKey(keyCode) { return true }
        return !modifiers.subtracting(.shift).isEmpty
    }

    /// Glyph strings for display, e.g. `["⇧", "⌘", "1"]`. `keyName` resolves the label for the key
    /// on the current keyboard layout; special keys are resolved here and never reach it.
    public func displayParts(keyName: (UInt32) -> String?) -> [String] {
        let key = KeyCodes.specialKeyName(keyCode) ?? keyName(keyCode)?.uppercased() ?? "Key \(keyCode)"
        return modifiers.glyphs + [key]
    }

    /// Display string such as `⇧⌘1`.
    public func displayString(keyName: (UInt32) -> String?) -> String {
        displayParts(keyName: keyName).joined()
    }
}

extension KeyCombo: RawRepresentable {
    /// Compact string storage, e.g. `"18:768"` (keyCode:modifiers), for `UserDefaults` / `@AppStorage`.
    public init?(rawValue: String) {
        let parts = rawValue.split(separator: ":")
        guard parts.count == 2,
              let code = UInt32(parts[0]),
              let mods = UInt32(parts[1]) else { return nil }
        self.init(keyCode: code, modifiers: Modifiers(rawValue: mods))
    }

    public var rawValue: String { "\(keyCode):\(modifiers.rawValue)" }
}

/// Virtual key codes (from `<HIToolbox/Events.h>`) that Snippy needs by name.
public enum KeyCodes {
    public static let a: UInt32 = 0x00
    public static let s: UInt32 = 0x01
    public static let d: UInt32 = 0x02
    public static let o: UInt32 = 0x1F
    public static let one: UInt32 = 0x12
    public static let two: UInt32 = 0x13
    public static let three: UInt32 = 0x14
    public static let four: UInt32 = 0x15
    public static let five: UInt32 = 0x17
    public static let six: UInt32 = 0x16
    public static let grave: UInt32 = 0x32

    public static let returnKey: UInt32 = 0x24
    public static let tab: UInt32 = 0x30
    public static let space: UInt32 = 0x31
    public static let delete: UInt32 = 0x33
    public static let escape: UInt32 = 0x35
    public static let forwardDelete: UInt32 = 0x75
    public static let home: UInt32 = 0x73
    public static let end: UInt32 = 0x77
    public static let pageUp: UInt32 = 0x74
    public static let pageDown: UInt32 = 0x79
    public static let leftArrow: UInt32 = 0x7B
    public static let rightArrow: UInt32 = 0x7C
    public static let downArrow: UInt32 = 0x7D
    public static let upArrow: UInt32 = 0x7E
    public static let keypadEnter: UInt32 = 0x4C

    /// F1…F20 in order.
    public static let functionKeys: [UInt32] = [
        0x7A, 0x78, 0x63, 0x76, 0x60, 0x61, 0x62, 0x64, 0x65, 0x6D,
        0x67, 0x6F, 0x69, 0x6B, 0x71, 0x6A, 0x40, 0x4F, 0x50, 0x5A,
    ]

    public static func isFunctionKey(_ code: UInt32) -> Bool { functionKeys.contains(code) }

    /// Layout-independent labels for non-character keys, or `nil` for character keys.
    public static func specialKeyName(_ code: UInt32) -> String? {
        if let index = functionKeys.firstIndex(of: code) { return "F\(index + 1)" }
        switch code {
        case returnKey: return "↩"
        case keypadEnter: return "⌅"
        case tab: return "⇥"
        case space: return "Space"
        case delete: return "⌫"
        case escape: return "⎋"
        case forwardDelete: return "⌦"
        case home: return "↖"
        case end: return "↘"
        case pageUp: return "⇞"
        case pageDown: return "⇟"
        case leftArrow: return "←"
        case rightArrow: return "→"
        case downArrow: return "↓"
        case upArrow: return "↑"
        default: return nil
        }
    }
}
