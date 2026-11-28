#!/usr/bin/env swift
// SPDX-License-Identifier: GPL-3.0-or-later
//
// Generates Snippy's *interim* app icon (tangerine squircle + viewfinder glyph) into
// Snippy/Assets.xcassets/AppIcon.appiconset. Final brand artwork will replace it.
//
// Usage: swift scripts/generate-app-icon.swift

import AppKit

let output = URL(fileURLWithPath: CommandLine.arguments.count > 1
    ? CommandLine.arguments[1]
    : "Snippy/Assets.xcassets/AppIcon.appiconset")

func color(_ hex: UInt32) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
}

/// Same geometry as SnippyDesign.BrandGlyph.
func drawGlyph(in rect: CGRect, color: NSColor) {
    let side = min(rect.width, rect.height)
    let lineWidth = side * 0.11
    let inset = lineWidth / 2 + side * 0.04
    let box = rect.insetBy(dx: inset, dy: inset)
    let arm = box.width * 0.30
    let radius = box.width * 0.12
    color.set()
    let path = NSBezierPath()
    path.lineWidth = lineWidth
    path.lineCapStyle = .round
    func corner(_ o: CGPoint, _ dx: CGFloat, _ dy: CGFloat) {
        path.move(to: CGPoint(x: o.x, y: o.y + dy * arm))
        path.line(to: CGPoint(x: o.x, y: o.y + dy * radius))
        path.curve(to: CGPoint(x: o.x + dx * radius, y: o.y), controlPoint1: o, controlPoint2: o)
        path.line(to: CGPoint(x: o.x + dx * arm, y: o.y))
    }
    corner(CGPoint(x: box.minX, y: box.maxY), 1, -1)
    corner(CGPoint(x: box.maxX, y: box.maxY), -1, -1)
    corner(CGPoint(x: box.minX, y: box.minY), 1, 1)
    corner(CGPoint(x: box.maxX, y: box.minY), -1, 1)
    path.stroke()
    let dot = side * 0.17
    NSBezierPath(ovalIn: CGRect(x: rect.midX - dot / 2, y: rect.midY - dot / 2, width: dot, height: dot)).fill()
}

func renderIcon(pixels: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(pixels)
    // macOS icon grid: 824/1024 body with a soft shadow.
    let body = CGRect(x: s * 100 / 1024, y: s * 100 / 1024, width: s * 824 / 1024, height: s * 824 / 1024)
    let shape = NSBezierPath(roundedRect: body, xRadius: body.width * 0.225, yRadius: body.width * 0.225)
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.28)
    shadow.shadowBlurRadius = s * 0.025
    shadow.shadowOffset = NSSize(width: 0, height: -s * 0.012)
    NSGraphicsContext.saveGraphicsState()
    shadow.set()
    color(0xF2611D).setFill()
    shape.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(starting: color(0xFF9150), ending: color(0xE4480F))!.draw(in: shape, angle: -90)
    drawGlyph(in: body.insetBy(dx: body.width * 0.22, dy: body.width * 0.22), color: .white)
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

var images: [[String: String]] = []
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
        try! renderIcon(pixels: points * scale).write(to: output.appendingPathComponent(name))
        images.append(["idiom": "mac", "scale": "\(scale)x", "size": "\(points)x\(points)", "filename": name])
    }
}
let contents: [String: Any] = ["images": images, "info": ["author": "xcode", "version": 1]]
let json = try! JSONSerialization.data(withJSONObject: contents, options: [.prettyPrinted, .sortedKeys])
try! json.write(to: output.appendingPathComponent("Contents.json"))
print("Wrote \(images.count) icon images to \(output.path)")
