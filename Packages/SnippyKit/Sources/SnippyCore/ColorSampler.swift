// SPDX-License-Identifier: GPL-3.0-or-later
//
// Reads the color of one pixel of a capture, for the capture window's color readout.

import CoreGraphics

/// An 8-bit sRGB color with straight (not premultiplied) alpha.
public struct PixelColor: Sendable, Equatable, Hashable {
    public var red: UInt8
    public var green: UInt8
    public var blue: UInt8
    public var alpha: UInt8

    public init(red: UInt8, green: UInt8, blue: UInt8, alpha: UInt8 = 255) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    /// `#RRGGBB`, upper case. Alpha is left out.
    public var hex: String {
        "#" + [red, green, blue].map { byte in
            let digits = String(byte, radix: 16, uppercase: true)
            return digits.count == 1 ? "0" + digits : digits
        }.joined()
    }
}

public enum ColorSampler {

    /// The color of the pixel at (`x`, `y`), counted in pixels from the image's top-left corner,
    /// converted to sRGB. `nil` outside the image or where it is fully transparent.
    public static func color(in image: CGImage, x: Int, y: Int) -> PixelColor? {
        guard x >= 0, y >= 0, x < image.width, y < image.height,
              let pixel = image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)),
              let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        var bytes: [UInt8] = [0, 0, 0, 0]
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: 1, height: 1, bitsPerComponent: 8,
                                          bytesPerRow: 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.setBlendMode(.copy)
            context.interpolationQuality = .none
            context.draw(pixel, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            return true
        }
        guard drawn, bytes[3] > 0 else { return nil }
        // Undo the premultiplication.
        let alpha = Int(bytes[3])
        func straight(_ value: UInt8) -> UInt8 {
            UInt8(min(255, (Int(value) * 255 + alpha / 2) / alpha))
        }
        return PixelColor(red: straight(bytes[0]), green: straight(bytes[1]), blue: straight(bytes[2]),
                          alpha: bytes[3])
    }
}
