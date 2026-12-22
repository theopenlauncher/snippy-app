// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import ImageIO
import SnippyCore

final class AppDelegate: NSObject, NSApplicationDelegate {

    private var environment: AppEnvironment?

    func applicationDidFinishLaunching(_ notification: Notification) {
        #if DEBUG
        if let directory = SnapshotRenderer.requestedDirectory {
            SnapshotRenderer.renderAll(environment: AppEnvironment(), to: directory)
            NSApp.terminate(nil)
            return
        }
        #endif
        // A debug run that opens an image (below) may run next to an installed copy.
        if !debugOpensImage, SingleInstance.handOffToRunningInstance() {
            NSApp.terminate(nil)
            return
        }
        let environment = AppEnvironment()
        self.environment = environment
        environment.start()
        #if DEBUG
        openRequestedImage(in: environment)
        #endif
    }

    private var debugOpensImage: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("--open-image")
        #else
        false
        #endif
    }

    #if DEBUG
    /// Debug-only: `--open-image /path/to/image.png` opens that image in a capture window as if
    /// it had just been taken, to try the capture window without Screen Recording permission.
    private func openRequestedImage(in environment: AppEnvironment) {
        let args = ProcessInfo.processInfo.arguments
        guard let index = args.firstIndex(of: "--open-image"), index + 1 < args.count else { return }
        let url = URL(fileURLWithPath: args[index + 1])
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return }
        let scale = NSScreen.main?.backingScaleFactor ?? 2
        let size = CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
        environment.openViewer(for: CapturedImage(image: image, scale: scale, sourceRect: CGRect(origin: .zero, size: size),
                                                  displayID: NSScreen.main?.displayID, kind: .area))
    }
    #endif

    /// Launching Snippy again (Finder, Spotlight, Dock) while it runs shows the last screenshot if
    /// it was taken or closed within the past hour, otherwise Settings — the way back in when the
    /// menu-bar icon isn't visible.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { environment?.handleReopen() }
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }
}

/// Ensures only one copy of Snippy runs. Two instances would fight over global hotkeys.
enum SingleInstance {
    /// Returns `true` if another instance was found and activated (this one should quit).
    static func handOffToRunningInstance() -> Bool {
        guard let bundleID = Bundle.main.bundleIdentifier else { return false }
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .filter { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier && !$0.isTerminated }
        guard let other = others.first else { return false }
        other.activate()
        return true
    }

    /// Quits and starts a fresh instance once this process has exited. Needed after granting
    /// Screen Recording, which macOS often applies only to newly launched processes.
    static func relaunch() {
        let pid = ProcessInfo.processInfo.processIdentifier
        let path = Bundle.main.bundlePath
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        // Wait for this process to exit (max ~10 s), then reopen the same bundle.
        task.arguments = ["-c", "for i in $(seq 1 100); do kill -0 \(pid) 2>/dev/null || break; sleep 0.1; done; /usr/bin/open \"$0\"", path]
        do {
            try task.run()
            NSApp.terminate(nil)
        } catch {
            let alert = NSAlert()
            alert.messageText = "Couldn't relaunch Snippy"
            alert.informativeText = "Quit Snippy and open it again to apply the new permission.\n\n\(error.localizedDescription)"
            alert.runModal()
        }
    }
}
