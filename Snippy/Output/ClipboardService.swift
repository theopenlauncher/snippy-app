// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SnippyCore

/// Writes images and text to the general pasteboard.
final class ClipboardService {

    private let pasteboard: NSPasteboard

    init(pasteboard: NSPasteboard = .general) {
        self.pasteboard = pasteboard
    }

    /// Copies a capture as PNG (modern apps, clipboard managers) **and** TIFF (legacy apps).
    /// Encoding runs off the main actor; a 6K PNG can take a few hundred milliseconds.
    @discardableResult
    func copy(_ capture: CapturedImage) async -> Bool {
        let image = capture.image
        let dpi = capture.dpi
        let pointSize = capture.pointSize
        let encoded = await Task.detached(priority: .userInitiated) { () -> (png: Data, tiff: Data?)? in
            guard let png = try? ImageEncoder.encode(image, as: .png, dpi: dpi) else { return nil }
            let rep = NSBitmapImageRep(cgImage: image)
            rep.size = pointSize // so the TIFF pastes at on-screen size on Retina
            return (png, rep.tiffRepresentation)
        }.value
        guard let encoded else { return false }

        let item = NSPasteboardItem()
        item.setData(encoded.png, forType: .png)
        if let tiff = encoded.tiff { item.setData(tiff, forType: .tiff) }
        pasteboard.clearContents()
        return pasteboard.writeObjects([item])
    }

    func copy(_ text: String) {
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }
}
