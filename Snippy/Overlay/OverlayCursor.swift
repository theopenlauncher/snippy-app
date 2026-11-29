// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Darwin

/// The pointer shown while the capture overlay is up.
///
/// The overlay panels never activate Snippy (ARCHITECTURE.md D10), and the window server ignores
/// `NSCursor.set()` from an app that isn't frontmost — which is why the plain arrow used to stay on
/// screen. `allowBackgroundCursorChanges()` opts Snippy's window-server connection into the
/// `SetsCursorInBackground` property (the same switch other screenshot tools use), after which our
/// cursor is honoured while another app stays active.
@MainActor
enum OverlayCursor {

    /// Whether an overlay is up; stops late re-sets from landing after it has closed.
    private static var isActive = false

    /// Size of the cross relative to the system one, at a Pointer size of 1×. The final scale is
    /// this times the user's Pointer size; tuned so the cross is 85% of the system cross at 1.5×.
    private static let baseScale: CGFloat = 0.57

    /// The user's *Pointer size* (System Settings → Accessibility → Display), 1–4; 1 if unset.
    private static var userPointerSize: CGFloat {
        let value = UserDefaults(suiteName: "com.apple.universalaccess")?.double(forKey: "mouseDriverCursorSize") ?? 0
        return value > 0 ? CGFloat(min(max(value, 1), 4)) : 1
    }

    private static var cached: (pointerSize: CGFloat, cursor: NSCursor)?

    /// The system "cross" cursor, sized to the user's Pointer size. Rebuilt only when that setting
    /// changes. Drawn from the original image so every resolution of the system artwork stays crisp.
    static var crosshair: NSCursor {
        let pointerSize = userPointerSize
        if let cached, cached.pointerSize == pointerSize { return cached.cursor }
        let cursor = makeCrosshair(scale: baseScale * pointerSize)
        cached = (pointerSize, cursor)
        return cursor
    }

    private static func makeCrosshair(scale: CGFloat) -> NSCursor {
        let system = NSCursor.crosshair
        let original = system.image
        let size = NSSize(width: (original.size.width * scale).rounded(),
                          height: (original.size.height * scale).rounded())
        let image = NSImage(size: size, flipped: false) { rect in
            original.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1)
            return true
        }
        let hotSpot = NSPoint(x: system.hotSpot.x * size.width / original.size.width,
                              y: system.hotSpot.y * size.height / original.size.height)
        return NSCursor(image: image, hotSpot: hotSpot)
    }

    /// The cursor for the current overlay session; the setting is read once per session, not on
    /// every mouse move.
    private static var sessionCursor = NSCursor.crosshair

    /// Shows the overlay cursor, even though Snippy is a background app.
    static func show() {
        allowBackgroundCursorChanges()
        isActive = true
        sessionCursor = crosshair
        sessionCursor.set()
        // The frontmost app can push its own cursor back while our panels are ordering in;
        // assert ours again once that has settled.
        DispatchQueue.main.async { reassert() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { reassert() }
    }

    /// Re-applies the cursor; called on every overlay event so it can't drift back to the arrow.
    static func reassert() {
        guard isActive else { return }
        sessionCursor.set()
    }

    /// Restores the system arrow when the overlay closes.
    static func restore() {
        isActive = false
        NSCursor.arrow.set()
    }

    // MARK: - Background cursor permission (private CoreGraphics SPI, looked up at runtime)

    private typealias MainConnectionFn = @convention(c) () -> Int32
    private typealias SetPropertyFn = @convention(c) (Int32, Int32, CFString, CFTypeRef) -> Int32

    nonisolated private static let didEnableBackgroundCursor: Bool = {
        // RTLD_DEFAULT: CoreGraphics (and SkyLight behind it) is already loaded by AppKit.
        let handle = UnsafeMutableRawPointer(bitPattern: -2)
        guard let mainSym = dlsym(handle, "_CGSDefaultConnection") ?? dlsym(handle, "CGSMainConnectionID"),
              let setSym = dlsym(handle, "CGSSetConnectionProperty") else { return false }
        let mainConnection = unsafeBitCast(mainSym, to: MainConnectionFn.self)
        let setProperty = unsafeBitCast(setSym, to: SetPropertyFn.self)
        let connection = mainConnection()
        let result = setProperty(connection, connection, "SetsCursorInBackground" as CFString, kCFBooleanTrue)
        return result == 0
    }()

    /// Lets a non-frontmost Snippy change the cursor. Set once per process; harmless if unavailable
    /// (the system arrow is shown instead, as before).
    private static func allowBackgroundCursorChanges() {
        _ = didEnableBackgroundCursor
    }
}
