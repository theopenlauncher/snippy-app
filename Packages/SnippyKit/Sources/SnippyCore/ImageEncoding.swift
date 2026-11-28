// SPDX-License-Identifier: GPL-3.0-or-later
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// File formats Snippy can write.
public enum ImageFormat: String, CaseIterable, Sendable, Codable, Identifiable {
    case png
    case jpeg
    case heic

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .png: "PNG"
        case .jpeg: "JPEG"
        case .heic: "HEIC"
        }
    }

    public var fileExtension: String {
        switch self {
        case .png: "png"
        case .jpeg: "jpg"
        case .heic: "heic"
        }
    }

    public var utType: UTType {
        switch self {
        case .png: .png
        case .jpeg: .jpeg
        case .heic: .heic
        }
    }

    /// Whether quality settings apply (lossy formats).
    public var isLossy: Bool { self != .png }

    /// Whether this Mac can encode the format (HEIC needs hardware/OS support).
    public var isSupportedForWriting: Bool {
        let supported = CGImageDestinationCopyTypeIdentifiers() as? [String] ?? []
        return supported.contains(utType.identifier)
    }

    /// Infers a format from a file extension such as `JPG` or `.png`.
    public init?(fileExtension: String) {
        let ext = fileExtension.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        switch ext {
        case "png": self = .png
        case "jpg", "jpeg": self = .jpeg
        case "heic", "heif": self = .heic
        default: return nil
        }
    }
}

public enum ImageEncodingError: Error, Equatable, LocalizedError {
    case unsupportedFormat(ImageFormat)
    case encodingFailed

    public var errorDescription: String? {
        switch self {
        case .unsupportedFormat(let format):
            "This Mac can't write \(format.displayName) images. Choose another format in Settings → Output."
        case .encodingFailed:
            "The image couldn't be encoded."
        }
    }
}

/// Encodes `CGImage`s with ImageIO.
public enum ImageEncoder {

    /// Encodes an image.
    /// - Parameters:
    ///   - image: Pixel data to encode.
    ///   - format: Output format.
    ///   - quality: 0…1 compression quality for lossy formats (ignored for PNG).
    ///   - dpi: Resolution metadata. Use `72 × scale` so Retina captures open at their point size.
    public static func encode(_ image: CGImage,
                              as format: ImageFormat,
                              quality: Double = 0.9,
                              dpi: Double = 72) throws -> Data {
        guard format.isSupportedForWriting else { throw ImageEncodingError.unsupportedFormat(format) }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data as CFMutableData, format.utType.identifier as CFString, 1, nil) else {
            throw ImageEncodingError.encodingFailed
        }
        var properties: [CFString: Any] = [
            kCGImagePropertyDPIWidth: dpi,
            kCGImagePropertyDPIHeight: dpi,
        ]
        if format.isLossy {
            properties[kCGImageDestinationLossyCompressionQuality] = min(max(quality, 0), 1)
        }
        if format == .png {
            // PNG stores density as pixels per metre in the pHYs chunk; ImageIO maps DPI to it.
            properties[kCGImagePropertyPNGDictionary] = [
                kCGImagePropertyPNGXPixelsPerMeter: Int((dpi / 0.0254).rounded()),
                kCGImagePropertyPNGYPixelsPerMeter: Int((dpi / 0.0254).rounded()),
            ]
        }
        // JPEG has no alpha; flatten onto white so transparent areas don't turn black.
        let source = (format == .jpeg && image.hasAlpha) ? (ImageScaler.flattened(image) ?? image) : image
        CGImageDestinationAddImage(destination, source, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw ImageEncodingError.encodingFailed }
        return data as Data
    }
}

/// Resampling helpers backed by Core Graphics.
public enum ImageScaler {

    /// Returns the image scaled by `factor` (e.g. 0.5 to turn a 2× capture into 1×) using
    /// high-quality interpolation. Returns the original image when `factor` is 1.
    public static func scaled(_ image: CGImage, by factor: CGFloat) -> CGImage? {
        guard factor > 0 else { return nil }
        if factor == 1 { return image }
        let width = max(1, Int((CGFloat(image.width) * factor).rounded()))
        let height = max(1, Int((CGFloat(image.height) * factor).rounded()))
        return redraw(image, width: width, height: height, background: nil)
    }

    /// Composites an image onto an opaque background (white by default).
    public static func flattened(_ image: CGImage, background: CGColor = CGColor(gray: 1, alpha: 1)) -> CGImage? {
        redraw(image, width: image.width, height: image.height, background: background)
    }

    private static func redraw(_ image: CGImage, width: Int, height: Int, background: CGColor?) -> CGImage? {
        let colorSpace = image.colorSpace.flatMap { $0.model == .rgb ? $0 : nil }
            ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        let rect = CGRect(x: 0, y: 0, width: width, height: height)
        if let background {
            context.setFillColor(background)
            context.fill(rect)
        }
        context.draw(image, in: rect)
        return context.makeImage()
    }
}

public extension CGImage {
    /// Whether the image has an alpha channel that could contain transparency.
    var hasAlpha: Bool {
        switch alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: false
        default: true
        }
    }
}
