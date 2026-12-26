import AppKit
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import ClipPinCore
import ClipPinAnnotation

public struct CapturedPinPayload {
    public let baseImage: CGImage
    public let compositeImage: CGImage
    public let dpiScale: CGFloat
    public let document: AnnotationDocument
    public let screenFrame: CGRect

    public init(
        baseImage: CGImage,
        compositeImage: CGImage,
        dpiScale: CGFloat,
        document: AnnotationDocument,
        screenFrame: CGRect
    ) {
        self.baseImage = baseImage
        self.compositeImage = compositeImage
        self.dpiScale = dpiScale
        self.document = document
        self.screenFrame = screenFrame
    }
}

enum CaptureMode {
    case edit
    case immediateCopy
}

enum ResizeHandle: CaseIterable {
    case topLeft, top, topRight
    case left, right
    case bottomLeft, bottom, bottomRight

    var cursor: NSCursor {
        switch self {
        case .left, .right:
            return .resizeLeftRight
        case .top, .bottom:
            return .resizeUpDown
        case .topLeft, .bottomRight:
            return diagonalCursor(nwse: true)
        case .topRight, .bottomLeft:
            return diagonalCursor(nwse: false)
        }
    }

    private func diagonalCursor(nwse: Bool) -> NSCursor {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: false) { rect in
            NSGraphicsContext.current?.cgContext.translateBy(x: rect.midX, y: rect.midY)
            NSGraphicsContext.current?.cgContext.rotate(by: nwse ? -CGFloat.pi / 4 : CGFloat.pi / 4)
            let path = NSBezierPath()
            path.move(to: NSPoint(x: -6, y: 0))
            path.line(to: NSPoint(x: 6, y: 0))
            path.move(to: NSPoint(x: -3.5, y: 2.5))
            path.line(to: NSPoint(x: -6, y: 0))
            path.line(to: NSPoint(x: -3.5, y: -2.5))
            path.move(to: NSPoint(x: 3.5, y: 2.5))
            path.line(to: NSPoint(x: 6, y: 0))
            path.line(to: NSPoint(x: 3.5, y: -2.5))
            path.lineWidth = 2.8
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            NSColor.white.setStroke()
            path.stroke()
            path.lineWidth = 1.4
            NSColor.black.setStroke()
            path.stroke()
            return true
        }
        return NSCursor(image: image, hotSpot: NSPoint(x: 9, y: 9))
    }

    func anchorPoint(in rect: CGRect) -> CGPoint {
        switch self {
        case .topLeft:     return CGPoint(x: rect.minX, y: rect.maxY)
        case .top:         return CGPoint(x: rect.midX, y: rect.maxY)
        case .topRight:    return CGPoint(x: rect.maxX, y: rect.maxY)
        case .left:        return CGPoint(x: rect.minX, y: rect.midY)
        case .right:       return CGPoint(x: rect.maxX, y: rect.midY)
        case .bottomLeft:  return CGPoint(x: rect.minX, y: rect.minY)
        case .bottom:      return CGPoint(x: rect.midX, y: rect.minY)
        case .bottomRight: return CGPoint(x: rect.maxX, y: rect.minY)
        }
    }

    func resizedRect(from startRect: CGRect, delta: CGPoint, bounds: CGRect, minSize: CGFloat = 12) -> CGRect {
        var minX = startRect.minX
        var maxX = startRect.maxX
        var minY = startRect.minY
        var maxY = startRect.maxY

        switch self {
        case .left, .topLeft, .bottomLeft:
            minX = min(max(bounds.minX, startRect.minX + delta.x), maxX - minSize)
        case .right, .topRight, .bottomRight:
            maxX = max(min(bounds.maxX, startRect.maxX + delta.x), minX + minSize)
        case .top, .bottom:
            break
        }

        switch self {
        case .top, .topLeft, .topRight:
            maxY = max(min(bounds.maxY, startRect.maxY + delta.y), minY + minSize)
        case .bottom, .bottomLeft, .bottomRight:
            minY = min(max(bounds.minY, startRect.minY + delta.y), maxY - minSize)
        case .left, .right:
            break
        }

        return CGRect(x: minX, y: minY, width: max(0, maxX - minX), height: max(0, maxY - minY)).integral
    }
}

struct WindowSnapshot {
    let windowID: CGWindowID
    let ownerPID: pid_t
    let ownerName: String
    let title: String
    let appKitFrame: CGRect
}

struct SampledColor {
    let r: UInt8
    let g: UInt8
    let b: UInt8

    var nsColor: NSColor {
        NSColor(srgbRed: CGFloat(r) / 255.0, green: CGFloat(g) / 255.0, blue: CGFloat(b) / 255.0, alpha: 1.0)
    }

    var hexString: String {
        String(format: "#%02X%02X%02X", r, g, b)
    }

    var rgbString: String {
        "RGB(\(r),\(g),\(b))"
    }

    func formatted(asRGB: Bool) -> String {
        asRGB ? rgbString : hexString
    }
}

enum CaptureGeometry {
    static func screenDisplayID(for screen: NSScreen) -> CGDirectDisplayID {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? CGMainDisplayID()
    }

    static func primaryDisplayHeight() -> CGFloat {
        let mainID = CGMainDisplayID()
        if let primary = NSScreen.screens.first(where: { screenDisplayID(for: $0) == mainID }) {
            return primary.frame.height
        }
        return NSScreen.screens.first?.frame.height ?? 0
    }

    static func quartzToAppKit(rect: CGRect, primaryHeight: CGFloat? = nil) -> CGRect {
        let h = primaryHeight ?? primaryDisplayHeight()
        return CGRect(x: rect.origin.x, y: h - rect.origin.y - rect.height, width: rect.width, height: rect.height)
    }

    static func appKitToQuartz(rect: CGRect, primaryHeight: CGFloat? = nil) -> CGRect {
        let h = primaryHeight ?? primaryDisplayHeight()
        return CGRect(x: rect.origin.x, y: h - rect.origin.y - rect.height, width: rect.width, height: rect.height)
    }

    /// Converts an AppKit global rect into display-local Quartz coordinates (origin top-left of that screen).
    static func appKitToDisplayLocalQuartz(rect: CGRect, screenFrame: CGRect) -> CGRect {
        let localX = rect.origin.x - screenFrame.origin.x
        let localY = screenFrame.height - (rect.origin.y - screenFrame.origin.y) - rect.height
        return CGRect(x: localX, y: localY, width: rect.width, height: rect.height)
    }

    static func clampRect(_ rect: CGRect, to bounds: CGRect) -> CGRect {
        var r = rect.standardized
        if r.width > bounds.width { r.size.width = bounds.width }
        if r.height > bounds.height { r.size.height = bounds.height }
        if r.minX < bounds.minX { r.origin.x = bounds.minX }
        if r.minY < bounds.minY { r.origin.y = bounds.minY }
        if r.maxX > bounds.maxX { r.origin.x = bounds.maxX - r.width }
        if r.maxY > bounds.maxY { r.origin.y = bounds.maxY - r.height }
        return r
    }

    static func normalizedRect(from a: CGPoint, to b: CGPoint, within bounds: CGRect) -> CGRect {
        let clampedA = CGPoint(x: min(max(a.x, bounds.minX), bounds.maxX), y: min(max(a.y, bounds.minY), bounds.maxY))
        let clampedB = CGPoint(x: min(max(b.x, bounds.minX), bounds.maxX), y: min(max(b.y, bounds.minY), bounds.maxY))
        let rect = CGRect(
            x: min(clampedA.x, clampedB.x),
            y: min(clampedA.y, clampedB.y),
            width: abs(clampedB.x - clampedA.x),
            height: abs(clampedB.y - clampedA.y)
        )
        return rect.intersection(bounds)
    }

    static func pixelRect(forLocalRect localRect: CGRect, screenFrame: CGRect, imageWidth: Int, imageHeight: Int) -> CGRect {
        let scaleX = CGFloat(imageWidth) / max(1, screenFrame.width)
        let scaleY = CGFloat(imageHeight) / max(1, screenFrame.height)
        let px = round(localRect.origin.x * scaleX)
        let py = round((screenFrame.height - localRect.maxY) * scaleY)
        let pw = round(localRect.width * scaleX)
        let ph = round(localRect.height * scaleY)
        let raw = CGRect(x: px, y: py, width: pw, height: ph)
        let imgBounds = CGRect(x: 0, y: 0, width: imageWidth, height: imageHeight)
        return raw.intersection(imgBounds)
    }
}

enum CaptureImageHelper {
    static func crop(image: CGImage, localRect: CGRect, screenFrame: CGRect) -> CGImage? {
        let pxRect = CaptureGeometry.pixelRect(
            forLocalRect: localRect,
            screenFrame: screenFrame,
            imageWidth: image.width,
            imageHeight: image.height
        )
        guard pxRect.width >= 1, pxRect.height >= 1 else { return nil }
        return image.cropping(to: pxRect)
    }

    /// Samples a small (e.g. 11×11) nearest-neighbor pixel patch around `localPoint` (AppKit bottom-left screen coords)
    /// into sRGB 8-bit RGBA bytes without retaining any full-screen decoded buffer.
    static func samplePatch(
        from image: CGImage,
        atLocalPoint localPoint: CGPoint,
        screenFrame: CGRect,
        gridSize: Int = 11
    ) -> (patchImage: CGImage, centerColor: SampledColor)? {
        let w = image.width
        let h = image.height
        guard w > 0, h > 0, gridSize > 0 else { return nil }

        let scaleX = CGFloat(w) / max(1, screenFrame.width)
        let scaleY = CGFloat(h) / max(1, screenFrame.height)
        let centerX = min(max(Int(floor(localPoint.x * scaleX)), 0), w - 1)
        let centerY = min(max(Int(floor((screenFrame.height - localPoint.y) * scaleY)), 0), h - 1)
        let half = gridSize / 2

        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        var pixels = [UInt8](repeating: 0, count: gridSize * gridSize * 4)

        guard let ctx = CGContext(
            data: &pixels,
            width: gridSize,
            height: gridSize,
            bitsPerComponent: 8,
            bytesPerRow: gridSize * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }

        // Fill outside-edge background with dark slate so edges of screen look crisp.
        ctx.setFillColor(red: 0.08, green: 0.08, blue: 0.1, alpha: 1.0)
        ctx.fill(CGRect(x: 0, y: 0, width: gridSize, height: gridSize))

        let srcX0 = centerX - half
        let srcY0 = centerY - half
        let clampedX0 = max(0, srcX0)
        let clampedY0 = max(0, srcY0)
        let clampedX1 = min(w, srcX0 + gridSize)
        let clampedY1 = min(h, srcY0 + gridSize)

        if clampedX1 > clampedX0 && clampedY1 > clampedY0,
           let cropped = image.cropping(to: CGRect(x: clampedX0, y: clampedY0, width: clampedX1 - clampedX0, height: clampedY1 - clampedY0)) {
            let dstX = clampedX0 - srcX0
            // CGContext origin is bottom-left; cropped top-left row `clampedY0` sits at top of destination patch.
            let dstY = gridSize - (clampedY1 - srcY0)
            ctx.interpolationQuality = .none
            ctx.draw(cropped, in: CGRect(x: dstX, y: dstY, width: clampedX1 - clampedX0, height: clampedY1 - clampedY0))
        }

        let centerIndex = (half * gridSize + half) * 4
        let color = SampledColor(
            r: pixels[centerIndex],
            g: pixels[centerIndex + 1],
            b: pixels[centerIndex + 2]
        )
        guard let patchCG = ctx.makeImage() else { return nil }
        return (patchCG, color)
    }

    static func encodePNG(_ cgImage: CGImage, dpiScale: CGFloat) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
            return nil
        }
        let dpi = max(72.0, 72.0 * dpiScale)
        let props: [CFString: Any] = [
            kCGImagePropertyDPIWidth: dpi,
            kCGImagePropertyDPIHeight: dpi,
            kCGImagePropertyPNGDictionary: [
                kCGImagePropertyPNGXPixelsPerMeter: Int(round(dpi / 0.0254)),
                kCGImagePropertyPNGYPixelsPerMeter: Int(round(dpi / 0.0254))
            ]
        ]
        CGImageDestinationAddImage(dest, cgImage, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return data as Data
    }
}

enum CaptureSavePanel {
    static func defaultFilename() -> String {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        return "ClipPin_\(fmt.string(from: Date())).png"
    }

    static func defaultDirectoryURL() -> URL? {
        let configured = (AppSettings.shared.autoSaveDirectoryPath as NSString).expandingTildeInPath
        let configuredURL = URL(fileURLWithPath: configured, isDirectory: true)
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: configuredURL.path, isDirectory: &isDir), isDir.boolValue {
            return configuredURL
        }
        let fallback = (("~/Pictures/截图") as NSString).expandingTildeInPath
        let fallbackURL = URL(fileURLWithPath: fallback, isDirectory: true)
        if FileManager.default.fileExists(atPath: fallbackURL.path, isDirectory: &isDir), isDir.boolValue {
            return fallbackURL
        }
        return FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask).first
    }

    static func saveWithPanel(
        image: CGImage,
        dpiScale: CGFloat,
        parentWindow: NSWindow? = nil,
        completion: ((Bool) -> Void)? = nil
    ) {
        let panel = NSSavePanel()
        panel.title = "保存截图"
        panel.prompt = "保存"
        panel.nameFieldStringValue = defaultFilename()
        panel.allowedContentTypes = [.png]
        panel.canCreateDirectories = true
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 2)
        if let dir = defaultDirectoryURL() {
            panel.directoryURL = dir
        }

        let handler: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let url = panel.url else {
                completion?(false)
                return
            }
            guard let data = CaptureImageHelper.encodePNG(image, dpiScale: dpiScale) else {
                completion?(false)
                return
            }
            do {
                try data.write(to: url, options: .atomic)
                ToastHUD.show(message: "已保存至 \(url.lastPathComponent)")
                completion?(true)
            } catch {
                ToastHUD.show(message: "保存失败：\(error.localizedDescription)")
                completion?(false)
            }
        }

        // Temporarily lower overlay panel level so NSSavePanel stays cleanly above screenSaver overlays.
        let savedLevel = parentWindow?.level
        if let parentWindow, parentWindow.level.rawValue >= NSWindow.Level.screenSaver.rawValue {
            parentWindow.level = .floating
        }
        NSApp.activate(ignoringOtherApps: true)
        let response = panel.runModal()
        if let parentWindow, let savedLevel {
            parentWindow.level = savedLevel
        }
        handler(response)
    }
}
