// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import SnippyCore
import SnippyDesign

/// The transparency checkerboard drawn behind captures in Snippy's own windows (DESIGN.md
/// `canvasBackground` / `canvasChecker`). It stays a fixed size on screen whatever the zoom, and
/// follows the light/dark appearance live.
final class CheckerboardView: NSView {

    /// Side of one square, in points.
    var tileSize: CGFloat = 8 {
        didSet { needsDisplay = true }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var isOpaque: Bool { true }
    override var isFlipped: Bool { true }
    /// Purely decorative: clicks go to whatever sits on top or underneath.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        // Dynamic colours resolve against the appearance that is current while drawing.
        SnippyColor.canvasBackgroundNS.setFill()
        dirtyRect.fill()

        let tile = max(tileSize, 1)
        let firstColumn = Int((dirtyRect.minX / tile).rounded(.down))
        let lastColumn = Int((dirtyRect.maxX / tile).rounded(.up))
        let firstRow = Int((dirtyRect.minY / tile).rounded(.down))
        let lastRow = Int((dirtyRect.maxY / tile).rounded(.up))
        let path = NSBezierPath()
        for row in firstRow..<lastRow {
            // Alternate squares: start one tile in on odd rows.
            var column = firstColumn + ((firstColumn + row) & 1 == 0 ? 0 : 1)
            while column < lastColumn {
                path.appendRect(NSRect(x: CGFloat(column) * tile, y: CGFloat(row) * tile, width: tile, height: tile))
                column += 2
            }
        }
        SnippyColor.canvasCheckerNS.setFill()
        path.fill()
    }
}

/// High-quality downsampling for on-screen previews. Letting Core Animation shrink a large
/// screenshot on the GPU (bilinear / trilinear sampling) makes text look soft or jagged; a
/// Core Graphics resample with high interpolation keeps it crisp.
enum PreviewScaler {

    /// The image shrunk to `pixelSize` (aspect preserved by the caller), or `nil` if it is
    /// already that small. Runs off the main actor.
    static func downsampled(_ image: CGImage, toPixelWidth width: Int) async -> CGImage? {
        guard width > 0, width < image.width else { return nil }
        let factor = CGFloat(width) / CGFloat(image.width)
        return await Task.detached(priority: .userInitiated) {
            ImageScaler.scaled(image, by: factor)
        }.value
    }
}
