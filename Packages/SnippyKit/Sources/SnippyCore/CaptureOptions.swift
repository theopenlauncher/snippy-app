// SPDX-License-Identifier: GPL-3.0-or-later
import CoreGraphics
import Foundation

/// Whether the mouse pointer appears in captures.
public enum PointerMode: String, Sendable, CaseIterable, Identifiable {
    case always
    case never
    /// Shown only in delayed captures, where the pointer is usually part of what's being shown
    /// (a hover state, a tooltip). Hidden whenever the pointer was just used to pick the area or
    /// window, because then it's only in the way.
    case automatic

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .always: "Always"
        case .never: "Never"
        case .automatic: "Automatic"
        }
    }

    public func includesPointer(delayed: Bool) -> Bool {
        switch self {
        case .always: true
        case .never: false
        case .automatic: delayed
        }
    }
}

/// What goes behind a captured window.
public enum WindowBackground: String, Sendable, CaseIterable, Identifiable {
    /// The desktop picture, with a margin so the window's shadow shows.
    case wallpaper
    /// Transparent, keeping the window's soft shadow (PNG/HEIC keep the alpha channel).
    case transparent
    /// A solid colour of your choice, with a margin.
    case solidColor
    /// Just the window, no shadow and no margin.
    case trimShadow

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .wallpaper: "Wallpaper"
        case .transparent: "Transparent (keep shadow)"
        case .solidColor: "Solid colour"
        case .trimShadow: "Trim shadow"
        }
    }

    /// Whether the window should be captured with its shadow.
    public var keepsShadow: Bool { self != .trimShadow }

    /// Whether a margin and backdrop are drawn around the window.
    public var addsBackdrop: Bool { self == .wallpaper || self == .solidColor }
}

/// An sRGB colour stored as `#RRGGBB`.
public struct SRGBColor: Sendable, Equatable, Hashable {
    public var red: CGFloat
    public var green: CGFloat
    public var blue: CGFloat

    public init(red: CGFloat, green: CGFloat, blue: CGFloat) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    public init?(hex: String) {
        var text = hex.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("#") { text.removeFirst() }
        guard text.count == 6, let value = UInt32(text, radix: 16) else { return nil }
        self.init(red: CGFloat((value >> 16) & 0xFF) / 255,
                  green: CGFloat((value >> 8) & 0xFF) / 255,
                  blue: CGFloat(value & 0xFF) / 255)
    }

    public var hex: String {
        func byte(_ c: CGFloat) -> Int { Int((min(max(c, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", byte(red), byte(green), byte(blue))
    }

    public var cgColor: CGColor {
        CGColor(srgbRed: red, green: green, blue: blue, alpha: 1)
    }
}

/// Delays offered for *Delayed capture*.
public enum CaptureDelay {
    public static let options: [Int] = [3, 5, 10]
    public static let defaultSeconds = 5

    /// Falls back to the default for values that aren't offered.
    public static func sanitized(_ seconds: Int) -> Int {
        options.contains(seconds) ? seconds : defaultSeconds
    }
}

/// How long the after-capture thumbnail stays up. `0` means it stays until closed.
public enum ThumbnailAutoHide {
    public static let options: [Int] = [5, 10, 30, 0]
    public static let defaultSeconds = 10

    public static func sanitized(_ seconds: Int) -> Int {
        options.contains(seconds) ? seconds : defaultSeconds
    }

    public static func title(_ seconds: Int) -> String {
        seconds == 0 ? "Never" : "After \(seconds) seconds"
    }
}

/// Draws the chosen background behind a window capture.
public enum WindowBackgroundComposer {

    /// Margin around the window, in points, for backgrounds that add a backdrop.
    public static let marginPoints: CGFloat = 48

    /// - Parameters:
    ///   - window: the window as captured (with its shadow on transparent pixels, unless trimmed).
    ///   - scale: pixels per point of the capture.
    ///   - wallpaper: desktop picture for `.wallpaper`; when missing, `color` is used instead.
    public static func compose(window: CGImage, background: WindowBackground, scale: CGFloat,
                               color: SRGBColor, wallpaper: CGImage?) -> CGImage {
        guard background.addsBackdrop else { return window }
        let margin = Int((marginPoints * max(scale, 1)).rounded())
        let width = window.width + margin * 2
        let height = window.height + margin * 2
        let space = window.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let context = RegionCompositor.makeContext(width: width, height: height, colorSpace: space) else {
            return window
        }
        let canvas = CGRect(x: 0, y: 0, width: width, height: height)
        if background == .wallpaper, let wallpaper {
            context.interpolationQuality = .high
            context.draw(wallpaper, in: aspectFill(CGSize(width: wallpaper.width, height: wallpaper.height), in: canvas))
        } else {
            context.setFillColor(color.cgColor)
            context.fill(canvas)
        }
        context.draw(window, in: CGRect(x: margin, y: margin, width: window.width, height: window.height))
        return context.makeImage() ?? window
    }

    /// The rect that covers `bounds` with content of `size`, keeping its aspect ratio (centred,
    /// overflowing on one axis).
    public static func aspectFill(_ size: CGSize, in bounds: CGRect) -> CGRect {
        guard size.width > 0, size.height > 0 else { return bounds }
        let factor = max(bounds.width / size.width, bounds.height / size.height)
        let fitted = CGSize(width: size.width * factor, height: size.height * factor)
        return CGRect(x: bounds.midX - fitted.width / 2, y: bounds.midY - fitted.height / 2,
                      width: fitted.width, height: fitted.height)
    }
}
