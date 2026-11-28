// SPDX-License-Identifier: GPL-3.0-or-later
//
// Design tokens. See DESIGN.md — keep the two in sync.

import AppKit
import SwiftUI

// MARK: - Colour

public enum SnippyColor {

    /// Brand accent "Snippy Tangerine". Used on Snippy-owned surfaces (overlay, editor, toasts).
    public static let accentNS = NSColor.dynamic(light: 0xF2611D, dark: 0xFF7A33)
    public static let accent = Color(nsColor: accentNS)
    public static let accentSoft = Color(nsColor: .dynamic(light: 0xF2611D, lightAlpha: 0.14, dark: 0xFF7A33, darkAlpha: 0.22))
    public static let onAccent = Color(nsColor: .dynamic(light: 0xFFFFFF, dark: 0x1A0B02))

    public static let canvasBackgroundNS = NSColor.dynamic(light: 0xE9E9EC, dark: 0x1B1B1F)
    public static let canvasCheckerNS = NSColor.dynamic(light: 0xDCDCE0, dark: 0x232328)
    public static let canvasBackground = Color(nsColor: canvasBackgroundNS)

    public static let textPrimary = Color(nsColor: .labelColor)
    public static let textSecondary = Color(nsColor: .secondaryLabelColor)
    public static let textTertiary = Color(nsColor: .tertiaryLabelColor)
    public static let separator = Color(nsColor: .separatorColor)

    public static let success = Color(nsColor: .systemGreen)
    public static let warning = Color(nsColor: .systemOrange)
    public static let danger = Color(nsColor: .systemRed)

    /// Default annotation palette (DESIGN.md §2.4).
    public static let annotationPalette: [(name: String, hex: UInt32)] = [
        ("Signal Red", 0xFF3B30), ("Tangerine", 0xFF8A00), ("Sun", 0xFFCC00),
        ("Leaf", 0x34C759), ("Lagoon", 0x00B7C3), ("Sky", 0x0A84FF),
        ("Iris", 0x7D5CFF), ("Ink", 0x1C1C1E), ("Paper", 0xFFFFFF),
    ]
}

public extension NSColor {
    /// sRGB colour from a 0xRRGGBB literal.
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
                  green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255,
                  alpha: alpha)
    }

    /// A colour that resolves differently in light and dark appearances.
    static func dynamic(light: UInt32, lightAlpha: CGFloat = 1, dark: UInt32, darkAlpha: CGFloat = 1) -> NSColor {
        NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua, .vibrantDark, .accessibilityHighContrastDarkAqua]) != .aqua
            return isDark ? NSColor(hex: dark, alpha: darkAlpha) : NSColor(hex: light, alpha: lightAlpha)
        }
    }
}

// MARK: - Spacing, radius

public enum SnippySpacing {
    public static let xxs: CGFloat = 2
    public static let xs: CGFloat = 4
    public static let s: CGFloat = 8
    public static let m: CGFloat = 12
    public static let l: CGFloat = 16
    public static let xl: CGFloat = 24
    public static let xxl: CGFloat = 32
}

public enum SnippyRadius {
    public static let small: CGFloat = 4
    public static let control: CGFloat = 6
    public static let panel: CGFloat = 10
    public static let hud: CGFloat = 14
}

// MARK: - Typography

public enum SnippyFont {
    public static let title = Font.title3.weight(.semibold)
    public static let headline = Font.headline
    public static let body = Font.body
    public static let callout = Font.callout
    public static let caption = Font.caption
    public static let readout = Font.system(.body, design: .monospaced).weight(.semibold).monospacedDigit()
    public static let keycap = Font.system(size: 11, weight: .medium, design: .rounded)
}

// MARK: - Motion

public enum SnippyMotion {
    public static let quick = Animation.easeOut(duration: 0.12)
    public static let standard = Animation.easeInOut(duration: 0.20)
    public static let toast = Animation.spring(response: 0.35, dampingFraction: 0.8)
    public static let emphasisDuration: TimeInterval = 0.45

    /// Whether the user asked macOS to reduce motion.
    @MainActor public static var reduceMotion: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    /// Returns `animation`, or a short cross-fade when Reduce Motion is on.
    @MainActor public static func respecting(_ animation: Animation) -> Animation {
        reduceMotion ? .linear(duration: 0.1) : animation
    }
}
