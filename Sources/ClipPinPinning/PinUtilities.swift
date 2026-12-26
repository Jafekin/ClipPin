import AppKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

enum PinConstants {
    static let minZoom: CGFloat = 0.10
    static let maxZoom: CGFloat = 5.00
    static let minOpacity: CGFloat = 0.15
    static let maxOpacity: CGFloat = 1.00
    static let minPinDimension: CGFloat = 32.0
    static let miniBadgeHeight: CGFloat = 32.0
    static let imageMiniBadgeWidth: CGFloat = 132.0
    static let textMiniBadgeWidth: CGFloat = 148.0
    static let cornerRadius: CGFloat = 10.0
    static let textCornerRadius: CGFloat = 12.0
    static let defaultTextWidth: CGFloat = 300.0
    static let defaultTextMinHeight: CGFloat = 88.0
    static let defaultTextMaxHeight: CGFloat = 460.0
    static let baseTextFontSize: CGFloat = 14.0
    static let toolbarGap: CGFloat = 10.0
    static let cascadeOffset: CGFloat = 24.0
}

enum PinUtilities {
    static func clamp<T: Comparable>(_ value: T, min minValue: T, max maxValue: T) -> T {
        Swift.max(minValue, Swift.min(maxValue, value))
    }

    static func formatPercentage(_ value: CGFloat) -> String {
        "\(Int((value * 100).rounded()))%"
    }

    static func activeScreen(containing point: CGPoint? = nil) -> NSScreen {
        let targetPoint = point ?? NSEvent.mouseLocation
        if let screen = NSScreen.screens.first(where: { NSMouseInRect(targetPoint, $0.frame, false) }) {
            return screen
        }
        return NSScreen.main ?? NSScreen.screens[0]
    }

    static func clampedOrigin(_ origin: CGPoint, size: CGSize, within visibleFrame: NSRect) -> CGPoint {
        var x = origin.x
        var y = origin.y
        if size.width <= visibleFrame.width {
            x = clamp(x, min: visibleFrame.minX, max: visibleFrame.maxX - size.width)
        } else {
            x = visibleFrame.minX
        }
        if size.height <= visibleFrame.height {
            y = clamp(y, min: visibleFrame.minY, max: visibleFrame.maxY - size.height)
        } else {
            y = visibleFrame.maxY - size.height
        }
        return CGPoint(x: x.rounded(), y: y.rounded())
    }

    static func initialImagePlacement(
        basePointSize: CGSize,
        cascadeIndex: Int,
        near point: CGPoint? = nil
    ) -> (frame: CGRect, zoomScale: CGFloat) {
        let screen = activeScreen(containing: point)
        let visible = screen.visibleFrame
        let maxW = max(200, visible.width * 0.72)
        let maxH = max(160, visible.height * 0.72)

        let safeBaseW = max(basePointSize.width, 1)
        let safeBaseH = max(basePointSize.height, 1)
        let fitScale = min(1.0, min(maxW / safeBaseW, maxH / safeBaseH))
        let zoom = clamp(fitScale, min: PinConstants.minZoom, max: PinConstants.maxZoom)

        let displaySize = CGSize(
            width: max(PinConstants.minPinDimension, (safeBaseW * zoom).rounded()),
            height: max(PinConstants.minPinDimension, (safeBaseH * zoom).rounded())
        )
        let step = CGFloat(cascadeIndex % 8) * PinConstants.cascadeOffset
        let centerX = visible.midX - displaySize.width / 2 + step - PinConstants.cascadeOffset * 2
        let centerY = visible.midY - displaySize.height / 2 - step + PinConstants.cascadeOffset * 2
        let origin = clampedOrigin(CGPoint(x: centerX, y: centerY), size: displaySize, within: visible)
        return (CGRect(origin: origin, size: displaySize), zoom)
    }

    static func measureTextPinSize(for text: String, zoomScale: CGFloat, maxScreenWidth: CGFloat) -> CGSize {
        let fontSize = max(9.0, PinConstants.baseTextFontSize * zoomScale)
        let font = NSFont.systemFont(ofSize: fontSize, weight: .regular)
        let horizontalPadding: CGFloat = 32.0
        let verticalPadding: CGFloat = 36.0
        let targetWidth = clamp(
            PinConstants.defaultTextWidth * max(0.75, min(zoomScale, 2.0)),
            min: 180.0,
            max: min(560.0, maxScreenWidth * 0.65)
        )
        let innerWidth = max(100, targetWidth - horizontalPadding)
        let attributed = NSAttributedString(string: text, attributes: [.font: font])
        let bounding = attributed.boundingRect(
            with: CGSize(width: innerWidth, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        )
        let desiredWidth = clamp(
            max(min(bounding.width + horizontalPadding + 10, targetWidth), 180.0),
            min: 180.0,
            max: targetWidth
        )
        let desiredHeight = clamp(
            ceil(bounding.height) + verticalPadding,
            min: PinConstants.defaultTextMinHeight,
            max: PinConstants.defaultTextMaxHeight
        )
        return CGSize(width: desiredWidth.rounded(), height: desiredHeight.rounded())
    }

    static func initialTextPlacement(
        text: String,
        near point: CGPoint?,
        cascadeIndex: Int
    ) -> CGRect {
        let screen = activeScreen(containing: point)
        let visible = screen.visibleFrame
        let size = measureTextPinSize(for: text, zoomScale: 1.0, maxScreenWidth: visible.width)
        let step = CGFloat(cascadeIndex % 8) * PinConstants.cascadeOffset
        let rawOrigin: CGPoint
        if let point {
            rawOrigin = CGPoint(x: point.x - size.width / 2, y: point.y - size.height / 2)
        } else {
            rawOrigin = CGPoint(
                x: visible.midX - size.width / 2 + step - PinConstants.cascadeOffset * 2,
                y: visible.midY - size.height / 2 - step + PinConstants.cascadeOffset * 2
            )
        }
        let origin = clampedOrigin(rawOrigin, size: size, within: visible)
        return CGRect(origin: origin, size: size)
    }

    static func pngData(from cgImage: CGImage, dpiScale: CGFloat) -> Data? {
        let dpi = max(72.0, Double(dpiScale) * 72.0)
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(
            data,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            return nil
        }
        let props: [CFString: Any] = [
            kCGImagePropertyDPIWidth: dpi,
            kCGImagePropertyDPIHeight: dpi
        ]
        CGImageDestinationAddImage(dest, cgImage, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return data as Data
    }

    static func loadCGImageAndDPI(from url: URL) -> (image: CGImage, dpiScale: CGFloat)? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return nil
        }
        var dpiScale: CGFloat = 2.0
        if let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let dpiWidth = props[kCGImagePropertyDPIWidth] as? Double,
           dpiWidth >= 72.0 {
            dpiScale = CGFloat((dpiWidth / 72.0).rounded())
            if dpiScale < 1.0 { dpiScale = 1.0 }
        }
        return (cgImage, dpiScale)
    }

    static func defaultPNGFileName() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        return "ClipPin_Pin_\(formatter.string(from: Date())).png"
    }

    static func singleLineSnippet(from text: String, maxLength: Int = 18) -> String {
        let collapsed = text
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\t", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if collapsed.isEmpty { return "空文本" }
        if collapsed.count <= maxLength { return collapsed }
        return String(collapsed.prefix(maxLength)) + "…"
    }

    static func makeThumbnail(from cgImage: CGImage, maxPixelSize: CGFloat = 48) -> NSImage {
        let width = CGFloat(cgImage.width)
        let height = CGFloat(cgImage.height)
        let scale = min(1.0, maxPixelSize / max(max(width, height), 1))
        let targetW = max(1, Int((width * scale).rounded()))
        let targetH = max(1, Int((height * scale).rounded()))
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: targetW,
            pixelsHigh: targetH,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        )
        let image = NSImage(size: NSSize(width: max(1.0, CGFloat(targetW) / 2.0), height: max(1.0, CGFloat(targetH) / 2.0)))
        if let rep, let ctx = NSGraphicsContext(bitmapImageRep: rep) {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = ctx
            ctx.cgContext.interpolationQuality = .high
            ctx.cgContext.draw(cgImage, in: CGRect(x: 0, y: 0, width: targetW, height: targetH))
            NSGraphicsContext.restoreGraphicsState()
            image.addRepresentation(rep)
        } else {
            return NSImage(cgImage: cgImage, size: NSSize(width: 24, height: 24))
        }
        return image
    }

    static func viewRect(fromVisionNormalized rect: CGRect, in bounds: CGRect) -> CGRect {
        CGRect(
            x: bounds.minX + rect.origin.x * bounds.width,
            y: bounds.minY + rect.origin.y * bounds.height,
            width: rect.width * bounds.width,
            height: rect.height * bounds.height
        )
    }

    static func visionTimestamp() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter.string(from: Date())
    }
}
