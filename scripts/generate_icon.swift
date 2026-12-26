#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: generate_icon.swift <output-AppIcon.icns>\n", stderr)
    exit(1)
}

let outputURL = URL(fileURLWithPath: CommandLine.arguments[1])
let tempDir = FileManager.default.temporaryDirectory
    .appendingPathComponent("clippin-icon-\(UUID().uuidString)", isDirectory: true)
let iconsetURL = tempDir.appendingPathComponent("AppIcon.iconset", isDirectory: true)

try FileManager.default.createDirectory(at: iconsetURL, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: tempDir) }

struct IconEntry {
    let filename: String
    let pixels: Int
}

let entries: [IconEntry] = [
    .init(filename: "icon_16x16.png", pixels: 16),
    .init(filename: "icon_16x16@2x.png", pixels: 32),
    .init(filename: "icon_32x32.png", pixels: 32),
    .init(filename: "icon_32x32@2x.png", pixels: 64),
    .init(filename: "icon_128x128.png", pixels: 128),
    .init(filename: "icon_128x128@2x.png", pixels: 256),
    .init(filename: "icon_256x256.png", pixels: 256),
    .init(filename: "icon_256x256@2x.png", pixels: 512),
    .init(filename: "icon_512x512.png", pixels: 512),
    .init(filename: "icon_512x512@2x.png", pixels: 1024)
]

func renderIcon(pixels: Int) -> Data? {
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixels,
        pixelsHigh: pixels,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else { return nil }

    let scale = CGFloat(pixels) / 1024.0

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    guard let ctx = NSGraphicsContext.current?.cgContext else {
        NSGraphicsContext.restoreGraphicsState()
        return nil
    }

    ctx.clear(CGRect(x: 0, y: 0, width: pixels, height: pixels))
    ctx.scaleBy(x: scale, y: scale)

    // macOS standard icon inset inside 1024x1024 canvas
    let squircleRect = CGRect(x: 100, y: 100, width: 824, height: 824)
    let squircle = CGPath(roundedRect: squircleRect, cornerWidth: 185, cornerHeight: 185, transform: nil)

    // Soft outer shadow
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -18), blur: 36, color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.28))
    ctx.addPath(squircle)
    ctx.setFillColor(red: 0.11, green: 0.16, blue: 0.29, alpha: 1.0)
    ctx.fillPath()
    ctx.restoreGState()

    // Gradient fill inside squircle (deep slate indigo → bright ocean teal)
    ctx.saveGState()
    ctx.addPath(squircle)
    ctx.clip()

    let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    let bgColors = [
        CGColor(srgbRed: 0.08, green: 0.13, blue: 0.27, alpha: 1.0),
        CGColor(srgbRed: 0.10, green: 0.30, blue: 0.56, alpha: 1.0),
        CGColor(srgbRed: 0.14, green: 0.58, blue: 0.78, alpha: 1.0)
    ] as CFArray
    if let grad = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 0.58, 1.0]) {
        ctx.drawLinearGradient(grad, start: CGPoint(x: 180, y: 900), end: CGPoint(x: 840, y: 110), options: [])
    }

    // Subtle top ambient sheen
    ctx.setFillColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.08)
    ctx.fillEllipse(in: CGRect(x: 40, y: 540, width: 944, height: 560))

    // Hairline inner highlight border
    ctx.addPath(squircle)
    ctx.setStrokeColor(red: 1, green: 1, blue: 1, alpha: 0.24)
    ctx.setLineWidth(6)
    ctx.strokePath()

    // Back layered sheet (subtle frosted glass card)
    ctx.saveGState()
    ctx.translateBy(x: 440, y: 520)
    ctx.rotate(by: -0.09)
    let backSheet = CGPath(roundedRect: CGRect(x: -180, y: -230, width: 350, height: 460), cornerWidth: 46, cornerHeight: 46, transform: nil)
    ctx.addPath(backSheet)
    ctx.setFillColor(red: 1, green: 1, blue: 1, alpha: 0.24)
    ctx.fillPath()
    ctx.restoreGState()

    // Foreground crisp white clipboard card
    let cardRect = CGRect(x: 274, y: 238, width: 396, height: 500)
    let cardPath = CGPath(roundedRect: cardRect, cornerWidth: 50, cornerHeight: 50, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 32, color: CGColor(srgbRed: 0.02, green: 0.06, blue: 0.16, alpha: 0.34))
    ctx.addPath(cardPath)
    ctx.setFillColor(red: 0.985, green: 0.992, blue: 1.0, alpha: 1.0)
    ctx.fillPath()
    ctx.restoreGState()

    // Top clip clasp pill
    let claspRect = CGRect(x: 382, y: 702, width: 180, height: 68)
    let claspPath = CGPath(roundedRect: claspRect, cornerWidth: 34, cornerHeight: 34, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -6), blur: 12, color: CGColor(srgbRed: 0.02, green: 0.06, blue: 0.16, alpha: 0.22))
    ctx.addPath(claspPath)
    ctx.setFillColor(red: 0.18, green: 0.48, blue: 0.78, alpha: 1.0)
    ctx.fillPath()
    ctx.restoreGState()

    // Inner dot on clasp
    ctx.setFillColor(red: 0.94, green: 0.98, blue: 1.0, alpha: 0.95)
    ctx.fillEllipse(in: CGRect(x: 454, y: 718, width: 36, height: 36))

    // Clean minimalist document lines inside clipboard
    ctx.setLineCap(.round)
    ctx.setStrokeColor(red: 0.16, green: 0.28, blue: 0.44, alpha: 0.32)
    ctx.setLineWidth(28)
    ctx.move(to: CGPoint(x: 344, y: 604))
    ctx.addLine(to: CGPoint(x: 598, y: 604))
    ctx.move(to: CGPoint(x: 344, y: 526))
    ctx.addLine(to: CGPoint(x: 560, y: 526))
    ctx.move(to: CGPoint(x: 344, y: 448))
    ctx.addLine(to: CGPoint(x: 500, y: 448))
    ctx.strokePath()

    // Overlapping bright capture-crosshair badge (coral-orange → warm amber gradient)
    let badgeRect = CGRect(x: 536, y: 196, width: 258, height: 258)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 24, color: CGColor(srgbRed: 0.05, green: 0.08, blue: 0.18, alpha: 0.38))
    ctx.fillEllipse(in: badgeRect)
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addEllipse(in: badgeRect)
    ctx.clip()
    let badgeColors = [
        CGColor(srgbRed: 1.0, green: 0.44, blue: 0.28, alpha: 1.0),
        CGColor(srgbRed: 1.0, green: 0.28, blue: 0.38, alpha: 1.0)
    ] as CFArray
    if let bGrad = CGGradient(colorsSpace: colorSpace, colors: badgeColors, locations: [0.0, 1.0]) {
        ctx.drawLinearGradient(bGrad, start: CGPoint(x: 540, y: 450), end: CGPoint(x: 790, y: 200), options: [])
    }
    ctx.restoreGState()

    // Crisp white outer ring on badge
    ctx.addEllipse(in: badgeRect)
    ctx.setStrokeColor(red: 1, green: 1, blue: 1, alpha: 0.92)
    ctx.setLineWidth(12)
    ctx.strokePath()

    // Crisp capture crosshair inside badge
    let cx: CGFloat = badgeRect.midX
    let cy: CGFloat = badgeRect.midY
    ctx.setStrokeColor(red: 1, green: 1, blue: 1, alpha: 1.0)
    ctx.setLineWidth(20)
    ctx.setLineCap(.round)
    ctx.move(to: CGPoint(x: cx, y: cy - 66))
    ctx.addLine(to: CGPoint(x: cx, y: cy - 26))
    ctx.move(to: CGPoint(x: cx, y: cy + 26))
    ctx.addLine(to: CGPoint(x: cx, y: cy + 66))
    ctx.move(to: CGPoint(x: cx - 66, y: cy))
    ctx.addLine(to: CGPoint(x: cx - 26, y: cy))
    ctx.move(to: CGPoint(x: cx + 26, y: cy))
    ctx.addLine(to: CGPoint(x: cx + 66, y: cy))
    ctx.strokePath()

    ctx.setFillColor(red: 1, green: 1, blue: 1, alpha: 1.0)
    ctx.fillEllipse(in: CGRect(x: cx - 18, y: cy - 18, width: 36, height: 36))

    ctx.restoreGState()
    NSGraphicsContext.restoreGraphicsState()

    return rep.representation(using: .png, properties: [:])
}

for entry in entries {
    guard let data = renderIcon(pixels: entry.pixels) else {
        fputs("Failed to render \(entry.filename)\n", stderr)
        exit(1)
    }
    let fileURL = iconsetURL.appendingPathComponent(entry.filename)
    try data.write(to: fileURL, options: .atomic)
}

try FileManager.default.createDirectory(
    at: outputURL.deletingLastPathComponent(),
    withIntermediateDirectories: true
)
if FileManager.default.fileExists(atPath: outputURL.path) {
    try FileManager.default.removeItem(at: outputURL)
}

let process = Process()
process.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
process.arguments = ["-c", "icns", iconsetURL.path, "-o", outputURL.path]
try process.run()
process.waitUntilExit()

guard process.terminationStatus == 0 else {
    fputs("iconutil exited with status \(process.terminationStatus)\n", stderr)
    exit(process.terminationStatus)
}

print("Generated icon at \(outputURL.path)")
