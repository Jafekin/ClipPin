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
    public let sourceApp: SourceAppInfo?

    public init(
        baseImage: CGImage,
        compositeImage: CGImage,
        dpiScale: CGFloat,
        document: AnnotationDocument,
        screenFrame: CGRect,
        sourceApp: SourceAppInfo? = nil
    ) {
        self.baseImage = baseImage
        self.compositeImage = compositeImage
        self.dpiScale = dpiScale
        self.document = document
        self.screenFrame = screenFrame
        self.sourceApp = sourceApp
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

    private static let nwseCursor: NSCursor = makeDiagonalResizeCursor(nwse: true)
    private static let neswCursor: NSCursor = makeDiagonalResizeCursor(nwse: false)

    var isCorner: Bool {
        switch self {
        case .topLeft, .topRight, .bottomLeft, .bottomRight:
            return true
        case .top, .bottom, .left, .right:
            return false
        }
    }

    var cursor: NSCursor {
        switch self {
        case .left, .right:
            return .resizeLeftRight
        case .top, .bottom:
            return .resizeUpDown
        case .topLeft, .bottomRight:
            return Self.nwseCursor
        case .topRight, .bottomLeft:
            return Self.neswCursor
        }
    }

    private static func makeDiagonalResizeCursor(nwse: Bool) -> NSCursor {
        let size = NSSize(width: 20, height: 20)
        let image = NSImage(size: size, flipped: false) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.translateBy(x: rect.midX, y: rect.midY)
            ctx.rotate(by: nwse ? -CGFloat.pi / 4 : CGFloat.pi / 4)

            // Crisp native-style double-headed macOS resize arrow (white halo + black fill)
            let arrow = CGMutablePath()
            let tip: CGFloat = 7.6
            let headBase: CGFloat = 3.2
            let headHalfW: CGFloat = 3.6
            let shaftHalfW: CGFloat = 1.15

            arrow.move(to: CGPoint(x: -tip, y: 0))
            arrow.addLine(to: CGPoint(x: -headBase, y: headHalfW))
            arrow.addLine(to: CGPoint(x: -headBase, y: shaftHalfW))
            arrow.addLine(to: CGPoint(x: headBase, y: shaftHalfW))
            arrow.addLine(to: CGPoint(x: headBase, y: headHalfW))
            arrow.addLine(to: CGPoint(x: tip, y: 0))
            arrow.addLine(to: CGPoint(x: headBase, y: -headHalfW))
            arrow.addLine(to: CGPoint(x: headBase, y: -shaftHalfW))
            arrow.addLine(to: CGPoint(x: -headBase, y: -shaftHalfW))
            arrow.addLine(to: CGPoint(x: -headBase, y: -headHalfW))
            arrow.closeSubpath()

            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: -0.6), blur: 1.4, color: NSColor.black.withAlphaComponent(0.35).cgColor)
            ctx.addPath(arrow)
            ctx.setLineWidth(2.1)
            ctx.setLineJoin(.round)
            ctx.setStrokeColor(NSColor.white.cgColor)
            ctx.strokePath()
            ctx.restoreGState()

            ctx.addPath(arrow)
            ctx.setFillColor(NSColor.black.cgColor)
            ctx.fillPath()
            return true
        }
        return NSCursor(image: image, hotSpot: NSPoint(x: 10, y: 10))
    }

    func isVisible(for rect: CGRect) -> Bool {
        switch self {
        case .topLeft, .topRight, .bottomLeft, .bottomRight:
            return true
        case .top, .bottom:
            return rect.width >= 72
        case .left, .right:
            return rect.height >= 72
        }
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

    /// Clamps handle centers slightly inside `containerBounds` so 8×8pt circular handles
    /// never clip into semicircles when selection reaches full-screen edges.
    func displayPoint(in rect: CGRect, clampedWithin containerBounds: CGRect, inset: CGFloat = 5.0) -> CGPoint {
        let raw = anchorPoint(in: rect)
        let minX = containerBounds.minX + inset
        let maxX = max(minX, containerBounds.maxX - inset)
        let minY = containerBounds.minY + inset
        let maxY = max(minY, containerBounds.maxY - inset)
        return CGPoint(
            x: min(max(raw.x, minX), maxX),
            y: min(max(raw.y, minY), maxY)
        )
    }

    func resizedRect(
        from startRect: CGRect,
        delta: CGPoint,
        bounds: CGRect,
        preserveAspect: Bool = false,
        minSize: CGFloat = 12
    ) -> CGRect {
        if preserveAspect && startRect.width >= 1 && startRect.height >= 1 {
            return aspectPreservedRect(from: startRect, delta: delta, bounds: bounds, minSize: minSize)
        }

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

    private func aspectPreservedRect(
        from startRect: CGRect,
        delta: CGPoint,
        bounds: CGRect,
        minSize: CGFloat
    ) -> CGRect {
        let aspect = max(0.05, min(20.0, startRect.width / max(1, startRect.height)))

        switch self {
        case .topRight, .topLeft, .bottomRight, .bottomLeft:
            let growsRight = (self == .topRight || self == .bottomRight)
            let growsUp = (self == .topRight || self == .topLeft)

            let fixedX = growsRight ? startRect.minX : startRect.maxX
            let fixedY = growsUp ? startRect.minY : startRect.maxY

            let rawW = max(minSize, growsRight ? (startRect.width + delta.x) : (startRect.width - delta.x))
            let rawH = max(minSize, growsUp ? (startRect.height + delta.y) : (startRect.height - delta.y))

            var targetW: CGFloat
            var targetH: CGFloat
            if abs(rawW - startRect.width) >= abs(rawH - startRect.height) * aspect {
                targetW = rawW
                targetH = targetW / aspect
            } else {
                targetH = rawH
                targetW = targetH * aspect
            }

            if targetW < minSize {
                targetW = minSize
                targetH = targetW / aspect
            }
            if targetH < minSize {
                targetH = minSize
                targetW = targetH * aspect
            }

            let maxAvailW = growsRight ? (bounds.maxX - fixedX) : (fixedX - bounds.minX)
            let maxAvailH = growsUp ? (bounds.maxY - fixedY) : (fixedY - bounds.minY)
            let scaleCap = min(1.0, min(max(0, maxAvailW) / max(1, targetW), max(0, maxAvailH) / max(1, targetH)))
            targetW *= scaleCap
            targetH *= scaleCap

            let x = growsRight ? fixedX : (fixedX - targetW)
            let y = growsUp ? fixedY : (fixedY - targetH)
            return CGRect(x: x, y: y, width: targetW, height: targetH).integral

        case .left, .right:
            let growsRight = (self == .right)
            let fixedX = growsRight ? startRect.minX : startRect.maxX
            let centerY = startRect.midY
            var targetW = max(minSize, growsRight ? (startRect.width + delta.x) : (startRect.width - delta.x))
            let maxAvailW = growsRight ? (bounds.maxX - fixedX) : (fixedX - bounds.minX)
            let maxHalfH = min(centerY - bounds.minY, bounds.maxY - centerY)
            targetW = min(targetW, min(maxAvailW, maxHalfH * 2.0 * aspect))
            let targetH = max(minSize, targetW / aspect)
            let x = growsRight ? fixedX : (fixedX - targetW)
            return CaptureGeometry.clampRect(
                CGRect(x: x, y: centerY - targetH * 0.5, width: targetW, height: targetH),
                to: bounds
            ).integral

        case .top, .bottom:
            let growsUp = (self == .top)
            let fixedY = growsUp ? startRect.minY : startRect.maxY
            let centerX = startRect.midX
            var targetH = max(minSize, growsUp ? (startRect.height + delta.y) : (startRect.height - delta.y))
            let maxAvailH = growsUp ? (bounds.maxY - fixedY) : (fixedY - bounds.minY)
            let maxHalfW = min(centerX - bounds.minX, bounds.maxX - centerX)
            targetH = min(targetH, min(maxAvailH, (maxHalfW * 2.0) / aspect))
            let targetW = max(minSize, targetH * aspect)
            let y = growsUp ? fixedY : (fixedY - targetH)
            return CaptureGeometry.clampRect(
                CGRect(x: centerX - targetW * 0.5, y: y, width: targetW, height: targetH),
                to: bounds
            ).integral
        }
    }
}

struct WindowSnapshot {
    let windowID: CGWindowID
    let ownerPID: pid_t
    let ownerBundleID: String?
    let ownerName: String
    let title: String
    let appIcon: NSImage?
    let appKitFrame: CGRect

    init(
        windowID: CGWindowID,
        ownerPID: pid_t,
        ownerBundleID: String? = nil,
        ownerName: String,
        title: String,
        appIcon: NSImage?,
        appKitFrame: CGRect
    ) {
        self.windowID = windowID
        self.ownerPID = ownerPID
        self.ownerBundleID = ownerBundleID
        self.ownerName = ownerName
        self.title = title
        self.appIcon = appIcon
        self.appKitFrame = appKitFrame
    }

    var sourceApp: SourceAppInfo? {
        let info = SourceAppInfo(bundleID: ownerBundleID, name: ownerName)
        return info.isEmpty ? nil : info
    }

    var asSourceCandidate: CaptureWindowCandidate {
        CaptureWindowCandidate(
            windowID: windowID,
            ownerPID: ownerPID,
            ownerBundleID: ownerBundleID,
            ownerName: ownerName,
            appKitFrame: appKitFrame
        )
    }

    var headerTitle: String {
        let cleanOwner = ownerName.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanOwner.isEmpty && !cleanTitle.isEmpty && cleanTitle != cleanOwner {
            return "\(cleanOwner) — \(cleanTitle)"
        }
        if !cleanOwner.isEmpty {
            return cleanOwner
        }
        if !cleanTitle.isEmpty {
            return cleanTitle
        }
        return "窗口"
    }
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
        "RGB(\(r), \(g), \(b))"
    }

    var compactRGBChannels: String {
        "\(r), \(g), \(b)"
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

    /// Computes the true unobstructed global AppKit frame of `screen`, excluding Menu Bar,
    /// MacBook hardware camera Notch (`safeAreaInsets`), and macOS Dock (`visibleFrame`).
    static func safeScreenFrame(for screen: NSScreen) -> CGRect {
        let full = screen.frame
        let vis = screen.visibleFrame.intersection(full)
        let insets = screen.safeAreaInsets

        let base = vis.isNull ? full : vis
        let minX = max(base.minX, full.minX + insets.left)
        let maxX = min(base.maxX, full.maxX - insets.right)
        let minY = max(base.minY, full.minY + insets.bottom)
        let maxY = min(base.maxY, full.maxY - insets.top)

        if maxX - minX >= 80 && maxY - minY >= 80 {
            return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
        }
        return base
    }

    /// Converts `safeScreenFrame(for:)` into overlay-local coordinates (`origin = .zero` at bottom-left of `overlayBounds`).
    static func safeLocalBounds(for screen: NSScreen, screenFrame: CGRect, overlayBounds: CGRect) -> CGRect {
        let full = screen.frame
        let safeGlobal = safeScreenFrame(for: screen)
        let leftInset = max(0, safeGlobal.minX - full.minX)
        let rightInset = max(0, full.maxX - safeGlobal.maxX)
        let bottomInset = max(0, safeGlobal.minY - full.minY)
        let topInset = max(0, full.maxY - safeGlobal.maxY)

        let local = CGRect(
            x: overlayBounds.minX + leftInset,
            y: overlayBounds.minY + bottomInset,
            width: overlayBounds.width - leftInset - rightInset,
            height: overlayBounds.height - bottomInset - topInset
        ).intersection(overlayBounds)

        if !local.isNull && local.width >= 80 && local.height >= 80 {
            return local
        }
        return overlayBounds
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

    /// Computes selection rectangle supporting Shift (1:1 square) and Option (symmetric center expansion).
    static func selectionRect(
        from anchor: CGPoint,
        to current: CGPoint,
        within bounds: CGRect,
        constrainSquare: Bool,
        expandFromCenter: Bool
    ) -> CGRect {
        let clampedAnchor = CGPoint(
            x: min(max(anchor.x, bounds.minX), bounds.maxX),
            y: min(max(anchor.y, bounds.minY), bounds.maxY)
        )

        if expandFromCenter {
            var halfW = abs(current.x - clampedAnchor.x)
            var halfH = abs(current.y - clampedAnchor.y)
            let maxHalfW = min(clampedAnchor.x - bounds.minX, bounds.maxX - clampedAnchor.x)
            let maxHalfH = min(clampedAnchor.y - bounds.minY, bounds.maxY - clampedAnchor.y)

            if constrainSquare {
                let halfSide = min(max(halfW, halfH), min(maxHalfW, maxHalfH))
                halfW = halfSide
                halfH = halfSide
            } else {
                halfW = min(halfW, maxHalfW)
                halfH = min(halfH, maxHalfH)
            }
            return CGRect(
                x: clampedAnchor.x - halfW,
                y: clampedAnchor.y - halfH,
                width: halfW * 2.0,
                height: halfH * 2.0
            ).intersection(bounds)
        }

        if constrainSquare {
            let rawDX = current.x - clampedAnchor.x
            let rawDY = current.y - clampedAnchor.y
            let signX: CGFloat = rawDX >= 0 ? 1 : -1
            let signY: CGFloat = rawDY >= 0 ? 1 : -1
            let maxSideX = signX > 0 ? (bounds.maxX - clampedAnchor.x) : (clampedAnchor.x - bounds.minX)
            let maxSideY = signY > 0 ? (bounds.maxY - clampedAnchor.y) : (clampedAnchor.y - bounds.minY)
            let side = min(max(abs(rawDX), abs(rawDY)), min(maxSideX, maxSideY))
            let endPt = CGPoint(x: clampedAnchor.x + signX * side, y: clampedAnchor.y + signY * side)
            return normalizedRect(from: clampedAnchor, to: endPt, within: bounds)
        }

        return normalizedRect(from: clampedAnchor, to: current, within: bounds)
    }

    /// Generates a smooth continuous-curvature rounded rectangle CGPath matching Apple `.continuous` corners.
    static func continuousRoundedPath(in rect: CGRect, radius: CGFloat) -> CGPath {
        let r = min(max(0, radius), min(rect.width, rect.height) * 0.5)
        guard r > 0.5 else {
            return CGPath(rect: rect, transform: nil)
        }

        let kLimit: CGFloat = 1.52866483
        guard min(rect.width, rect.height) >= 2.0 * kLimit * r else {
            return CGPath(roundedRect: rect, cornerWidth: r, cornerHeight: r, transform: nil)
        }

        let minX = rect.minX
        let maxX = rect.maxX
        let minY = rect.minY
        let maxY = rect.maxY

        let p  = kLimit * r
        let c1 = 1.08849296 * r
        let c2 = 0.86840694 * r
        let p1 = 0.63149379 * r
        let q1 = 0.07491139 * r
        let c3 = 0.37282383 * r
        let c4 = 0.16905956 * r

        let path = CGMutablePath()

        // Start along bottom edge moving right toward bottom-right corner (maxX, minY)
        path.move(to: CGPoint(x: minX + p, y: minY))
        path.addLine(to: CGPoint(x: maxX - p, y: minY))
        path.addCurve(
            to: CGPoint(x: maxX - p1, y: minY + q1),
            control1: CGPoint(x: maxX - c1, y: minY),
            control2: CGPoint(x: maxX - c2, y: minY)
        )
        path.addCurve(
            to: CGPoint(x: maxX - q1, y: minY + p1),
            control1: CGPoint(x: maxX - c3, y: minY + c4),
            control2: CGPoint(x: maxX - c4, y: minY + c3)
        )
        path.addCurve(
            to: CGPoint(x: maxX, y: minY + p),
            control1: CGPoint(x: maxX, y: minY + c2),
            control2: CGPoint(x: maxX, y: minY + c1)
        )

        // Right edge moving up toward top-right corner (maxX, maxY)
        path.addLine(to: CGPoint(x: maxX, y: maxY - p))
        path.addCurve(
            to: CGPoint(x: maxX - q1, y: maxY - p1),
            control1: CGPoint(x: maxX, y: maxY - c1),
            control2: CGPoint(x: maxX, y: maxY - c2)
        )
        path.addCurve(
            to: CGPoint(x: maxX - p1, y: maxY - q1),
            control1: CGPoint(x: maxX - c4, y: maxY - c3),
            control2: CGPoint(x: maxX - c3, y: maxY - c4)
        )
        path.addCurve(
            to: CGPoint(x: maxX - p, y: maxY),
            control1: CGPoint(x: maxX - c2, y: maxY),
            control2: CGPoint(x: maxX - c1, y: maxY)
        )

        // Top edge moving left toward top-left corner (minX, maxY)
        path.addLine(to: CGPoint(x: minX + p, y: maxY))
        path.addCurve(
            to: CGPoint(x: minX + p1, y: maxY - q1),
            control1: CGPoint(x: minX + c1, y: maxY),
            control2: CGPoint(x: minX + c2, y: maxY)
        )
        path.addCurve(
            to: CGPoint(x: minX + q1, y: maxY - p1),
            control1: CGPoint(x: minX + c3, y: maxY - c4),
            control2: CGPoint(x: minX + c4, y: maxY - c3)
        )
        path.addCurve(
            to: CGPoint(x: minX, y: maxY - p),
            control1: CGPoint(x: minX, y: maxY - c2),
            control2: CGPoint(x: minX, y: maxY - c1)
        )

        // Left edge moving down toward bottom-left corner (minX, minY)
        path.addLine(to: CGPoint(x: minX, y: minY + p))
        path.addCurve(
            to: CGPoint(x: minX + q1, y: minY + p1),
            control1: CGPoint(x: minX, y: minY + c1),
            control2: CGPoint(x: minX, y: minY + c2)
        )
        path.addCurve(
            to: CGPoint(x: minX + p1, y: minY + q1),
            control1: CGPoint(x: minX + c4, y: minY + c3),
            control2: CGPoint(x: minX + c3, y: minY + c4)
        )
        path.addCurve(
            to: CGPoint(x: minX + p, y: minY),
            control1: CGPoint(x: minX + c2, y: minY),
            control2: CGPoint(x: minX + c1, y: minY)
        )

        path.closeSubpath()
        return path
    }

    /// Creates a crisp @2x continuous-corner alpha mask image for `NSVisualEffectView.maskImage`
    /// so neither live WindowServer backdrops nor offscreen `cacheDisplay` ever leak corner bleed triangles.
    static func makeContinuousMaskImage(size: NSSize, cornerRadius: CGFloat) -> NSImage? {
        guard size.width >= 2, size.height >= 2 else { return nil }
        let img = NSImage(size: size, flipped: false) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.clear(rect)
            let path = continuousRoundedPath(in: rect, radius: cornerRadius)
            ctx.addPath(path)
            ctx.setFillColor(NSColor.black.cgColor)
            ctx.fillPath()
            return true
        }
        return img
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
        ctx.setFillColor(red: 0.08, green: 0.08, blue: 0.10, alpha: 1.0)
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
        overlayWindows: [NSWindow] = [],
        completion: ((Bool) -> Void)? = nil
    ) {
        let panel = NSSavePanel()
        panel.title = "保存截图"
        panel.prompt = "保存"
        panel.nameFieldStringValue = defaultFilename()
        panel.allowedContentTypes = [.png]
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 12)
        if let dir = defaultDirectoryURL() {
            panel.directoryURL = dir
        }

        // Temporarily lower ALL `.screenSaver` overlay windows so NSSavePanel and any sub-dialogs
        // (such as "新建文件夹" or overwrite alerts) always render cleanly above the frozen screen.
        var allToLower: [NSWindow] = overlayWindows
        if let parentWindow, !allToLower.contains(where: { $0 === parentWindow }) {
            allToLower.append(parentWindow)
        }
        var savedLevels: [(window: NSWindow, level: NSWindow.Level)] = []
        for win in allToLower where win.level.rawValue >= NSWindow.Level.floating.rawValue {
            savedLevels.append((win, win.level))
            win.level = .normal
        }

        NSApp.activate(ignoringOtherApps: true)
        let response = panel.runModal()

        for entry in savedLevels {
            entry.window.level = entry.level
        }

        guard response == .OK, let url = panel.url else {
            parentWindow?.makeKeyAndOrderFront(nil)
            completion?(false)
            return
        }
        guard let data = CaptureImageHelper.encodePNG(image, dpiScale: dpiScale) else {
            parentWindow?.makeKeyAndOrderFront(nil)
            completion?(false)
            return
        }
        do {
            try data.write(to: url, options: .atomic)
            ToastHUD.show(message: "已保存至 \(url.lastPathComponent)")
            completion?(true)
        } catch {
            parentWindow?.makeKeyAndOrderFront(nil)
            ToastHUD.show(message: "保存失败：\(error.localizedDescription)")
            completion?(false)
        }
    }
}

/// `NSVisualEffectView` subclass that applies an exact continuous-squircle `maskImage` and synchronized
/// `CAShapeLayer` hairline rim so corners never bleed outside rounded borders in live windows or PNG snapshots.
final class ContinuousVisualEffectView: NSVisualEffectView {
    var cornerRadius: CGFloat {
        didSet {
            guard cornerRadius != oldValue else { return }
            updateMaskAndRim()
        }
    }
    var fixedDarkBorderAlpha: CGFloat? {
        didSet { updateBorderColor() }
    }

    private let rimLayer = CAShapeLayer()
    private var lastMaskedSize: NSSize = .zero
    private var lastMaskedRadius: CGFloat = -1

    init(frame frameRect: NSRect = .zero, cornerRadius: CGFloat) {
        self.cornerRadius = cornerRadius
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = cornerRadius
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true

        rimLayer.fillColor = nil
        rimLayer.lineWidth = 0.75
        layer?.addSublayer(rimLayer)
        updateBorderColor()
        updateMaskAndRim()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        // Keep rimLayer above all subview layers
        if let sublayers = layer?.sublayers, sublayers.last !== rimLayer {
            rimLayer.removeFromSuperlayer()
            layer?.addSublayer(rimLayer)
        }
        updateMaskAndRim()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateBorderColor()
    }

    private func updateMaskAndRim() {
        layer?.cornerRadius = cornerRadius
        guard bounds.width >= 2, bounds.height >= 2 else { return }

        if bounds.size != lastMaskedSize || cornerRadius != lastMaskedRadius {
            lastMaskedSize = bounds.size
            lastMaskedRadius = cornerRadius
            maskImage = CaptureGeometry.makeContinuousMaskImage(size: bounds.size, cornerRadius: cornerRadius)
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        rimLayer.frame = bounds
        let insetRect = bounds.insetBy(dx: 0.4, dy: 0.4)
        rimLayer.path = CaptureGeometry.continuousRoundedPath(in: insetRect, radius: max(0, cornerRadius - 0.4))
        CATransaction.commit()
    }

    private func updateBorderColor() {
        if let fixedAlpha = fixedDarkBorderAlpha {
            rimLayer.strokeColor = NSColor.white.withAlphaComponent(fixedAlpha).cgColor
            return
        }
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        rimLayer.strokeColor = (isDark
            ? NSColor.white.withAlphaComponent(0.18)
            : NSColor.black.withAlphaComponent(0.12)).cgColor
    }
}
