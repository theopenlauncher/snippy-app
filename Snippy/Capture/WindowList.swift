// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import CoreGraphics
import SnippyCore

/// Lists on-screen application windows, front to back, in Cocoa global coordinates.
enum WindowList {

    /// Normal app windows (layer 0) on the current Spaces, excluding Snippy's own and tiny ones.
    static func onScreenWindows() -> [WindowInfo] {
        guard let raw = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                   kCGNullWindowID) as? [[String: Any]] else { return [] }
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let primaryHeight = ScreenCaptureService.currentLayout().primaryDisplayHeight
        return raw.compactMap { entry -> WindowInfo? in
            guard (entry[kCGWindowLayer as String] as? Int) == 0,
                  let id = entry[kCGWindowNumber as String] as? UInt32,
                  let pid = entry[kCGWindowOwnerPID as String] as? Int32, pid != ownPID,
                  (entry[kCGWindowAlpha as String] as? Double ?? 1) > 0.01,
                  let boundsDict = entry[kCGWindowBounds as String] as? NSDictionary,
                  let quartz = CGRect(dictionaryRepresentation: boundsDict),
                  quartz.width >= 24, quartz.height >= 24 else { return nil }
            return WindowInfo(id: id,
                              frame: ScreenGeometry.flip(quartz, primaryDisplayHeight: primaryHeight),
                              ownerPID: pid,
                              ownerName: entry[kCGWindowOwnerName as String] as? String ?? "",
                              title: entry[kCGWindowName as String] as? String ?? "")
        }
    }

    /// The front window of the frontmost app, if it has one on screen.
    static func activeWindow() -> WindowInfo? {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return nil }
        return onScreenWindows().first { $0.ownerPID == pid }
    }
}
