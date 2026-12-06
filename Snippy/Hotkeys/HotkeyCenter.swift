// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Carbon.HIToolbox
import Observation
import SnippyCore

/// Actions that can be bound to a global hotkey. Only actions that actually work are listed;
/// new ones are added as their features ship (see ROADMAP.md).
enum HotkeyAction: String, CaseIterable, Identifiable {
    // Order matters: it's the menu order. The Carbon IDs derive from it too, but they're only used
    // within one run (stored shortcuts are keyed by the raw value), so inserting cases is safe.
    case captureFullscreen
    case captureArea
    case repeatArea
    case captureActiveWindow
    case captureAnyWindow
    case captureScrolling
    case captureDelayed
    case recognizeText

    var id: String { rawValue }

    var title: String {
        switch self {
        case .captureFullscreen: "Capture fullscreen"
        case .captureArea: "Capture area"
        case .repeatArea: "Repeat last area"
        case .captureActiveWindow: "Capture active window"
        case .captureAnyWindow: "Capture any window"
        case .captureScrolling: "Scrolling capture"
        case .captureDelayed: "Delayed capture"
        case .recognizeText: "Copy text or QR code"
        }
    }

    /// Title-case label for menus.
    var menuTitle: String {
        switch self {
        case .captureFullscreen: "Capture Fullscreen"
        case .captureArea: "Capture Area"
        case .repeatArea: "Repeat Last Area"
        case .captureActiveWindow: "Capture Active Window"
        case .captureAnyWindow: "Capture Any Window…"
        case .captureScrolling: "Scrolling Capture…"
        case .captureDelayed: "Delayed Capture"
        case .recognizeText: "Copy Text or QR Code…"
        }
    }

    var symbol: String {
        switch self {
        case .captureFullscreen: "display"
        case .captureArea: "rectangle.dashed"
        case .repeatArea: "arrow.clockwise.square"
        case .captureActiveWindow: "macwindow"
        case .captureAnyWindow: "macwindow.on.rectangle"
        case .captureScrolling: "arrow.up.and.down.text.horizontal"
        case .captureDelayed: "timer"
        case .recognizeText: "text.viewfinder"
        }
    }

    /// Factory defaults. Chosen not to collide with macOS's own ⇧⌘3 / ⇧⌘4 / ⇧⌘5 (or their ⌃
    /// clipboard variants): the extra ⌥ keeps the window and timer shortcuts distinct.
    var defaultCombo: KeyCombo? {
        switch self {
        case .captureFullscreen: KeyCombo(keyCode: KeyCodes.one, modifiers: [.command, .shift])
        case .captureArea: KeyCombo(keyCode: KeyCodes.two, modifiers: [.command, .shift])
        case .repeatArea: KeyCombo(keyCode: KeyCodes.two, modifiers: [.command, .shift, .option])
        case .captureActiveWindow: KeyCombo(keyCode: KeyCodes.three, modifiers: [.command, .shift, .option])
        case .captureAnyWindow: KeyCombo(keyCode: KeyCodes.four, modifiers: [.command, .shift, .option])
        case .captureScrolling: KeyCombo(keyCode: KeyCodes.six, modifiers: [.command, .shift, .option])
        case .captureDelayed: KeyCombo(keyCode: KeyCodes.five, modifiers: [.command, .shift, .option])
        case .recognizeText: KeyCombo(keyCode: KeyCodes.o, modifiers: [.command, .shift, .option])
        }
    }

    /// Stable numeric ID passed to Carbon.
    var carbonID: UInt32 { UInt32(Self.allCases.firstIndex(of: self)! + 1) }
}

/// Registers global hotkeys with Carbon's `RegisterEventHotKey` (no permission required; the
/// combination is swallowed so it doesn't also reach the frontmost app). See ARCHITECTURE.md §5.
@Observable
final class HotkeyCenter {

    /// Called on the main thread when a hotkey fires.
    @ObservationIgnored var onTrigger: ((HotkeyAction) -> Void)?

    /// Human-readable registration problems, per action (shown in Settings → Shortcuts).
    private(set) var problems: [HotkeyAction: String] = [:]
    /// Bumped whenever bindings change so observers refresh.
    private(set) var revision = 0

    @ObservationIgnored private let preferences: Preferences
    @ObservationIgnored private var registered: [HotkeyAction: EventHotKeyRef] = [:]
    @ObservationIgnored private var handler: EventHandlerRef?
    @ObservationIgnored private var suspendCount = 0
    /// Short-lived hotkeys owned by a running session (e.g. Return/Esc during scrolling capture).
    @ObservationIgnored private var temporary: [UInt32: (ref: EventHotKeyRef, action: () -> Void)] = [:]
    @ObservationIgnored private var nextTemporaryID: UInt32 = 10_000

    /// Carbon calls back through a C function; it finds the live instance here.
    @ObservationIgnored fileprivate static weak var current: HotkeyCenter?

    private static let signature: OSType = 0x534E_5059 // 'SNPY'

    init(preferences: Preferences) {
        self.preferences = preferences
    }

    func start() {
        HotkeyCenter.current = self
        installHandler()
        registerAll()
    }

    /// The combo bound to an action: the user's choice, or the factory default if never set.
    func combo(for action: HotkeyAction) -> KeyCombo? {
        preferences.hasStoredHotkey(for: action.rawValue) ? preferences.hotkey(for: action.rawValue) : action.defaultCombo
    }

    /// Changes a binding, persists it and re-registers. Returns an error message on failure.
    @discardableResult
    func setCombo(_ combo: KeyCombo?, for action: HotkeyAction) -> String? {
        if let combo, let other = HotkeyAction.allCases.first(where: { $0 != action && self.combo(for: $0) == combo }) {
            return "Already used for “\(other.title)”."
        }
        preferences.setHotkey(combo, for: action.rawValue)
        if suspendCount == 0 {
            unregister(action)
            register(action)
        }
        revision += 1
        return problems[action]
    }

    /// Temporarily removes all hotkeys (while a shortcut recorder is listening).
    func suspend() {
        suspendCount += 1
        if suspendCount == 1 { HotkeyAction.allCases.forEach(unregister) }
    }

    func resume() {
        suspendCount = max(0, suspendCount - 1)
        if suspendCount == 0 { registerAll() }
    }

    /// Display parts for a combo using the current keyboard layout, e.g. ["⇧", "⌘", "1"].
    func displayParts(for combo: KeyCombo) -> [String] {
        combo.displayParts(keyName: KeyboardLayout.character(for:))
    }

    // MARK: - Temporary hotkeys

    /// Grabs a key system-wide until `unregisterTemporary` is called — for keys like Return and
    /// Esc that should control a session while another app stays frontmost. Returns `nil` if the
    /// key couldn't be registered.
    func registerTemporary(_ combo: KeyCombo, action: @escaping () -> Void) -> UInt32? {
        installHandler()
        let id = nextTemporaryID
        nextTemporaryID += 1
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(combo.keyCode, combo.modifiers.rawValue,
                                         EventHotKeyID(signature: Self.signature, id: id),
                                         GetApplicationEventTarget(), 0, &ref)
        guard status == noErr, let ref else { return nil }
        temporary[id] = (ref, action)
        return id
    }

    func unregisterTemporary(_ id: UInt32) {
        if let entry = temporary.removeValue(forKey: id) {
            UnregisterEventHotKey(entry.ref)
        }
    }

    // MARK: - Registration

    private func registerAll() {
        for action in HotkeyAction.allCases {
            unregister(action)
            register(action)
        }
        revision += 1
    }

    private func register(_ action: HotkeyAction) {
        problems[action] = nil
        guard let combo = combo(for: action) else { return }
        var ref: EventHotKeyRef?
        let id = EventHotKeyID(signature: Self.signature, id: action.carbonID)
        let status = RegisterEventHotKey(combo.keyCode, combo.modifiers.rawValue, id,
                                         GetApplicationEventTarget(), 0, &ref)
        if status == noErr, let ref {
            registered[action] = ref
        } else if status == eventHotKeyExistsErr {
            problems[action] = "This shortcut is already used by another app."
        } else {
            problems[action] = "macOS couldn't register this shortcut (error \(status))."
        }
    }

    private func unregister(_ action: HotkeyAction) {
        if let ref = registered.removeValue(forKey: action) {
            UnregisterEventHotKey(ref)
        }
    }

    private func installHandler() {
        guard handler == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), hotkeyEventHandler, 1, &spec, nil, &handler)
    }

    fileprivate func handle(carbonID: UInt32) {
        if let entry = temporary[carbonID] {
            entry.action()
            return
        }
        guard let action = HotkeyAction.allCases.first(where: { $0.carbonID == carbonID }) else { return }
        onTrigger?(action)
    }
}

/// Carbon event callback. Hotkey events are delivered on the main thread.
private nonisolated func hotkeyEventHandler(_ next: EventHandlerCallRef?,
                                            _ event: EventRef?,
                                            _ userData: UnsafeMutableRawPointer?) -> OSStatus {
    guard let event else { return OSStatus(eventNotHandledErr) }
    var hotkeyID = EventHotKeyID()
    let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                   nil, MemoryLayout<EventHotKeyID>.size, nil, &hotkeyID)
    guard status == noErr else { return status }
    let id = hotkeyID.id
    MainActor.assumeIsolated {
        HotkeyCenter.current?.handle(carbonID: id)
    }
    return noErr
}
