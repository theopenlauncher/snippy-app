// SPDX-License-Identifier: GPL-3.0-or-later
import CoreGraphics
import Foundation

/// The kinds of capture Snippy can perform. New cases are added as their milestones ship.
public enum CaptureKind: String, Sendable, Codable, CaseIterable {
    /// The whole display under the pointer.
    case fullscreen
    /// Every display combined into one image.
    case allDisplays
    /// A rectangle chosen on the frozen overlay (or repeated from the last one).
    case area
    /// A single window, captured whole even if other windows cover it.
    case window
    /// A region scrolled through and stitched into one tall image.
    case scrolling
}

/// A finished capture plus the context needed to export it correctly.
public struct CapturedImage: @unchecked Sendable {
    // CGImage is immutable and safe to share across threads.
    public let image: CGImage
    /// Pixels per point of the source display (2 on Retina).
    public let scale: CGFloat
    /// Global Cocoa rect (points) that was captured.
    public let sourceRect: CGRect
    public let displayID: UInt32?
    public let kind: CaptureKind
    public let date: Date
    /// Frontmost application when the capture was taken (for the `%n` filename token).
    public let frontmostAppName: String?

    public init(image: CGImage,
                scale: CGFloat,
                sourceRect: CGRect,
                displayID: UInt32?,
                kind: CaptureKind,
                date: Date = Date(),
                frontmostAppName: String? = nil) {
        self.image = image
        self.scale = max(scale, 1)
        self.sourceRect = sourceRect
        self.displayID = displayID
        self.kind = kind
        self.date = date
        self.frontmostAppName = frontmostAppName
    }

    public var pixelSize: CGSize { CGSize(width: image.width, height: image.height) }

    /// Size in points — how big the content looked on screen.
    public var pointSize: CGSize { CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale) }

    /// DPI metadata to embed so the image opens at its on-screen size (144 for Retina).
    public var dpi: Double { 72 * Double(scale) }
}

/// Produces the final pixels and metadata for export according to `ExportOptions`.
public enum ExportRenderer {
    public struct Output: @unchecked Sendable {
        public let image: CGImage
        public let dpi: Double
    }

    public static func prepare(_ capture: CapturedImage, options: ExportOptions) -> Output {
        if options.downscaleRetina, capture.scale > 1,
           let scaled = ImageScaler.scaled(capture.image, by: 1 / capture.scale) {
            return Output(image: scaled, dpi: 72)
        }
        return Output(image: capture.image, dpi: capture.dpi)
    }

    /// Encodes a capture for saving or dragging.
    public static func encode(_ capture: CapturedImage, options: ExportOptions) throws -> Data {
        let output = prepare(capture, options: options)
        return try ImageEncoder.encode(output.image, as: options.format,
                                       quality: options.jpegQuality, dpi: output.dpi)
    }
}

/// Chooses a file URL that doesn't overwrite an existing file: `Name.png`, `Name 2.png`, …
public enum UniqueFileURL {
    public static func make(in folder: URL,
                            baseName: String,
                            fileExtension: String,
                            exists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }) -> URL {
        let first = folder.appendingPathComponent(baseName).appendingPathExtension(fileExtension)
        if !exists(first) { return first }
        var index = 2
        while true {
            let candidate = folder.appendingPathComponent("\(baseName) \(index)").appendingPathExtension(fileExtension)
            if !exists(candidate) { return candidate }
            index += 1
        }
    }
}
