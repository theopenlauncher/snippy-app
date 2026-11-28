// SPDX-License-Identifier: GPL-3.0-or-later
//
// Interim brand glyph: four viewfinder corners around a dot. Drawn in code so it is crisp at
// any scale. To be replaced by the final brand artwork (mascot work is out of scope for now).

import AppKit

public enum BrandGlyph {

    /// Draws the glyph into the current graphics context, filling `rect`.
    /// - Parameters:
    ///   - lineWidthRatio: stroke width relative to the rect's side.
    ///   - dotScale: 0…1 multiplier for the centre dot (used for the pulse animation).
    public static func draw(in rect: CGRect, color: NSColor, lineWidthRatio: CGFloat = 0.11, dotScale: CGFloat = 1) {
        let side = min(rect.width, rect.height)
        let lineWidth = side * lineWidthRatio
        let inset = lineWidth / 2 + side * 0.04
        let box = CGRect(x: rect.midX - side / 2, y: rect.midY - side / 2, width: side, height: side)
            .insetBy(dx: inset, dy: inset)
        let arm = box.width * 0.30
        let radius = box.width * 0.12

        color.setStroke()
        color.setFill()

        let path = NSBezierPath()
        path.lineWidth = lineWidth
        path.lineCapStyle = .round
        path.lineJoinStyle = .round

        func corner(_ origin: CGPoint, _ dx: CGFloat, _ dy: CGFloat) {
            // Vertical arm → rounded corner → horizontal arm.
            path.move(to: CGPoint(x: origin.x, y: origin.y + dy * arm))
            path.line(to: CGPoint(x: origin.x, y: origin.y + dy * radius))
            path.curve(to: CGPoint(x: origin.x + dx * radius, y: origin.y),
                       controlPoint1: origin, controlPoint2: origin)
            path.line(to: CGPoint(x: origin.x + dx * arm, y: origin.y))
        }
        corner(CGPoint(x: box.minX, y: box.maxY), 1, -1)
        corner(CGPoint(x: box.maxX, y: box.maxY), -1, -1)
        corner(CGPoint(x: box.minX, y: box.minY), 1, 1)
        corner(CGPoint(x: box.maxX, y: box.minY), -1, 1)
        path.stroke()

        let dot = side * 0.17 * max(0, dotScale)
        NSBezierPath(ovalIn: CGRect(x: rect.midX - dot / 2, y: rect.midY - dot / 2, width: dot, height: dot)).fill()
    }

    /// Template image for the menu bar (18 × 18 pt).
    public static func menuBarImage(dotScale: CGFloat = 1) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { rect in
            draw(in: rect.insetBy(dx: 1, dy: 1), color: .black, dotScale: dotScale)
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Snippy"
        return image
    }
}
