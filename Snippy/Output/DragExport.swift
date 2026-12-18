// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SnippyCore

/// Drag-out of a capture as an image file, shared by the after-capture thumbnail and the viewer.
///
/// The capture is encoded once, with the user's export settings and filename template, into a
/// temporary folder; the drag carries that file's URL, so any app that accepts dropped files or
/// images (Finder, Mail, Slack, browsers, editors…) receives a real, properly named image.
@MainActor
final class DragExport {

    /// What a drag exports. Changing it (e.g. after an edit) writes a new file on the next drag.
    var capture: CapturedImage {
        didSet { cachedURL = nil }
    }
    private let preferences: Preferences
    /// The file written for the first drag, reused while it still exists.
    private var cachedURL: URL?

    init(capture: CapturedImage, preferences: Preferences) {
        self.capture = capture
        self.preferences = preferences
    }

    /// The image file to drag, written on first use.
    func fileURL() -> URL? {
        if let cachedURL, FileManager.default.fileExists(atPath: cachedURL.path) { return cachedURL }
        let options = preferences.exportOptions
        // One subfolder per drag source, so two captures with the same name never overwrite each other.
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("Snippy Drag", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let name = preferences.filenameTemplate.render(date: capture.date, appName: capture.frontmostAppName)
        let url = folder.appendingPathComponent(name).appendingPathExtension(options.format.fileExtension)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try ExportRenderer.encode(capture, options: options).write(to: url, options: .atomic)
        } catch {
            return nil
        }
        cachedURL = url
        return url
    }

    /// Starts dragging the capture file from `view`. `frame` is the drag image's rect in `view`'s
    /// coordinates. Returns `false` if the file couldn't be written.
    @discardableResult
    func beginDrag(from view: NSView, event: NSEvent, frame: CGRect, source: NSDraggingSource) -> Bool {
        guard let url = fileURL() else { return false }
        let item = NSDraggingItem(pasteboardWriter: url as NSURL)
        item.setDraggingFrame(frame, contents: NSImage(cgImage: capture.image, size: frame.size))
        view.beginDraggingSession(with: [item], event: event, source: source)
        return true
    }

    /// Removes drag files left by earlier runs. Called once at launch.
    nonisolated static func cleanUpLeftovers() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Snippy Drag", isDirectory: true)
        try? FileManager.default.removeItem(at: folder)
    }
}
