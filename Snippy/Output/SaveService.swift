// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SnippyCore
import UniformTypeIdentifiers

/// Saves captures to the configured folder, or wherever the user picks with Save As.
final class SaveService {

    enum SaveError: LocalizedError {
        case folderUnavailable(URL, Error)
        case writeFailed(URL, Error)
        case encoding(Error)

        var errorDescription: String? {
            switch self {
            case .folderUnavailable(let folder, let error):
                "The folder “\(SaveService.displayPath(folder))” isn't available (\(error.localizedDescription)). Choose another folder in Settings → Output."
            case .writeFailed(let url, let error):
                "Snippy couldn't write “\(url.lastPathComponent)”: \(error.localizedDescription)"
            case .encoding(let error):
                error.localizedDescription
            }
        }
    }

    private let preferences: Preferences

    init(preferences: Preferences) {
        self.preferences = preferences
    }

    /// Saves to the screenshots folder using the filename template and format from preferences.
    func save(_ capture: CapturedImage) async throws -> URL {
        let folder = preferences.saveFolder
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            throw SaveError.folderUnavailable(folder, error)
        }
        let options = preferences.exportOptions
        let name = preferences.filenameTemplate.render(date: capture.date, appName: capture.frontmostAppName)
        let url = UniqueFileURL.make(in: folder, baseName: name, fileExtension: options.format.fileExtension)
        try await write(capture, options: options, to: url)
        return url
    }

    /// Presents a save panel (as a sheet when a window is given). The format follows the typed
    /// extension (e.g. `.jpg`), falling back to the preferred format. Returns `nil` if cancelled.
    func saveAs(_ capture: CapturedImage, from window: NSWindow?) async throws -> URL? {
        let options = preferences.exportOptions
        let panel = NSSavePanel()
        panel.title = "Save Screenshot"
        panel.allowedContentTypes = ImageFormat.allCases.filter(\.isSupportedForWriting).map(\.utType)
        panel.allowsOtherFileTypes = false
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.directoryURL = preferences.saveFolder
        let name = preferences.filenameTemplate.render(date: capture.date, appName: capture.frontmostAppName)
        panel.nameFieldStringValue = "\(name).\(options.format.fileExtension)"

        let response: NSApplication.ModalResponse
        if let window {
            response = await panel.beginSheetModal(for: window)
        } else {
            response = panel.runModal()
        }
        guard response == .OK, let url = panel.url else { return nil }

        var chosen = options
        chosen.format = ImageFormat(fileExtension: url.pathExtension) ?? options.format
        try await write(capture, options: chosen, to: url, allowOverwrite: true) // the panel confirmed replacing
        return url
    }

    private func write(_ capture: CapturedImage, options: ExportOptions, to url: URL, allowOverwrite: Bool = false) async throws {
        let data: Data
        do {
            data = try await Task.detached(priority: .userInitiated) {
                try ExportRenderer.encode(capture, options: options)
            }.value
        } catch {
            throw SaveError.encoding(error)
        }
        do {
            if allowOverwrite {
                try data.write(to: url, options: .atomic)
            } else {
                try Self.writeAtomicallyWithoutOverwriting(data, to: url)
            }
        } catch {
            throw SaveError.writeFailed(url, error)
        }
    }

    /// Foundation traps if `.atomic` and `.withoutOverwriting` are combined, so get both by writing
    /// a hidden temporary file next to the destination and moving it into place. `moveItem` fails
    /// rather than replacing an existing file.
    private static func writeAtomicallyWithoutOverwriting(_ data: Data, to url: URL) throws {
        let temporary = url.deletingLastPathComponent()
            .appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString).tmp")
        try data.write(to: temporary, options: .withoutOverwriting)
        do {
            try FileManager.default.moveItem(at: temporary, to: url)
        } catch {
            try? FileManager.default.removeItem(at: temporary)
            throw error
        }
    }

    /// `~/Pictures/Snippy/Name.png`-style path for messages.
    nonisolated static func displayPath(_ url: URL) -> String {
        (url.path as NSString).abbreviatingWithTildeInPath
    }
}
