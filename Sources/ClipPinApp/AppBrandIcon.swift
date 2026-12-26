import AppKit
import CoreGraphics

enum AppBrandIcon {
    /// Returns a crisp `@2x` ClipPin brand icon, loading `AppIcon.icns` from the app bundle when present
    /// and falling back to an identical in-memory CoreGraphics vector render during unbundled CLI builds.
    static let appIcon: NSImage = {
        if let icnsURL = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
           let bundled = NSImage(contentsOf: icnsURL),
           bundled.isValid {
            return bundled
        }
        return renderVectorAppIcon(pointSize: 256)
    }()

    static func renderVectorAppIcon(pointSize: CGFloat = 256) -> NSImage {
        let pixels = max(64, Int(pointSize * 2))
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
        ) else {
            return NSApp.applicationIconImage
        }

        let scale = CGFloat(pixels) / 1024.0
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        if let ctx = NSGraphicsContext.current?.cgContext {
            ctx.clear(CGRect(x: 0, y: 0, width: pixels, height: pixels))
            ctx.scaleBy(x: scale, y: scale)

            let squircleRect = CGRect(x: 92, y: 92, width: 840, height: 840)
            let squircle = CGPath(roundedRect: squircleRect, cornerWidth: 188, cornerHeight: 188, transform: nil)

            ctx.saveGState()
            ctx.setShadow(
                offset: CGSize(width: 0, height: -18),
                blur: 34,
                color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.28)
            )
            ctx.addPath(squircle)
            ctx.setFillColor(red: 0.10, green: 0.16, blue: 0.30, alpha: 1.0)
            ctx.fillPath()
            ctx.restoreGState()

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

            ctx.setFillColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.08)
            ctx.fillEllipse(in: CGRect(x: 40, y: 540, width: 944, height: 560))

            ctx.addPath(squircle)
            ctx.setStrokeColor(red: 1, green: 1, blue: 1, alpha: 0.25)
            ctx.setLineWidth(6)
            ctx.strokePath()

            // Back frosted sheet
            ctx.saveGState()
            ctx.translateBy(x: 438, y: 522)
            ctx.rotate(by: -0.09)
            let backSheet = CGPath(
                roundedRect: CGRect(x: -180, y: -230, width: 350, height: 460),
                cornerWidth: 46,
                cornerHeight: 46,
                transform: nil
            )
            ctx.addPath(backSheet)
            ctx.setFillColor(red: 1, green: 1, blue: 1, alpha: 0.24)
            ctx.fillPath()
            ctx.restoreGState()

            // Foreground crisp clipboard card
            let cardRect = CGRect(x: 270, y: 236, width: 400, height: 504)
            let cardPath = CGPath(roundedRect: cardRect, cornerWidth: 50, cornerHeight: 50, transform: nil)
            ctx.saveGState()
            ctx.setShadow(
                offset: CGSize(width: 0, height: -14),
                blur: 30,
                color: CGColor(srgbRed: 0.02, green: 0.06, blue: 0.16, alpha: 0.34)
            )
            ctx.addPath(cardPath)
            ctx.setFillColor(red: 0.985, green: 0.992, blue: 1.0, alpha: 1.0)
            ctx.fillPath()
            ctx.restoreGState()

            // Top clasp pill
            let claspRect = CGRect(x: 380, y: 704, width: 180, height: 68)
            let claspPath = CGPath(roundedRect: claspRect, cornerWidth: 34, cornerHeight: 34, transform: nil)
            ctx.saveGState()
            ctx.setShadow(
                offset: CGSize(width: 0, height: -6),
                blur: 12,
                color: CGColor(srgbRed: 0.02, green: 0.06, blue: 0.16, alpha: 0.22)
            )
            ctx.addPath(claspPath)
            ctx.setFillColor(red: 0.18, green: 0.48, blue: 0.78, alpha: 1.0)
            ctx.fillPath()
            ctx.restoreGState()

            ctx.setFillColor(red: 0.94, green: 0.98, blue: 1.0, alpha: 0.95)
            ctx.fillEllipse(in: CGRect(x: 452, y: 720, width: 36, height: 36))

            // Document lines
            ctx.setLineCap(.round)
            ctx.setStrokeColor(red: 0.16, green: 0.28, blue: 0.44, alpha: 0.34)
            ctx.setLineWidth(28)
            ctx.move(to: CGPoint(x: 342, y: 604))
            ctx.addLine(to: CGPoint(x: 598, y: 604))
            ctx.move(to: CGPoint(x: 342, y: 526))
            ctx.addLine(to: CGPoint(x: 560, y: 526))
            ctx.move(to: CGPoint(x: 342, y: 448))
            ctx.addLine(to: CGPoint(x: 500, y: 448))
            ctx.strokePath()

            // Capture crosshair coral-amber badge
            let badgeRect = CGRect(x: 536, y: 194, width: 258, height: 258)
            ctx.saveGState()
            ctx.setShadow(
                offset: CGSize(width: 0, height: -12),
                blur: 24,
                color: CGColor(srgbRed: 0.05, green: 0.08, blue: 0.18, alpha: 0.38)
            )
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

            ctx.addEllipse(in: badgeRect)
            ctx.setStrokeColor(red: 1, green: 1, blue: 1, alpha: 0.94)
            ctx.setLineWidth(12)
            ctx.strokePath()

            let cx = badgeRect.midX
            let cy = badgeRect.midY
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
        }
        NSGraphicsContext.restoreGraphicsState()

        rep.size = NSSize(width: pointSize, height: pointSize)
        let img = NSImage(size: NSSize(width: pointSize, height: pointSize))
        img.addRepresentation(rep)
        return img
    }

    static let statusIconPointSize = NSSize(width: 18, height: 18)
    static let conflictAccentCenterUnflipped = NSPoint(x: 13.5, y: 4.1)
    static let conflictDotDiameter: CGFloat = 5.2
    static var conflictDotRadius: CGFloat { conflictDotDiameter * 0.5 }

    /// Renders a razor-sharp `18×18pt` (`36×36px @2x`) pure template (`isTemplate = true`) macOS menu bar icon
    /// with true transparent `.clear` knockouts around the top clasp and bottom-right crosshair / conflict dot slot.
    /// Keeping `isTemplate = true` even when `showConflictBadge == true` ensures macOS WindowServer tints the icon
    /// white or black dynamically for every desktop wallpaper and menu-bar vibrancy state, while `StatusItemConflictDotView`
    /// overlays the vivid `systemOrange` badge dot inside the knockout.
    static func renderStatusBarIcon(showConflictBadge: Bool) -> NSImage {
        let size = statusIconPointSize
        let image = NSImage(size: size, flipped: false) { _ in
            guard let cg = NSGraphicsContext.current?.cgContext else { return false }

            let inkColor: NSColor = .black

            // 1. Clipboard outer body
            let bodyRect = NSRect(x: 2.75, y: 2.25, width: 10.5, height: 12.25)
            let bodyPath = NSBezierPath(roundedRect: bodyRect, xRadius: 2.3, yRadius: 2.3)
            bodyPath.lineWidth = 1.45
            inkColor.setStroke()
            bodyPath.stroke()

            // 2. Content lines inside clipboard
            let lines = NSBezierPath()
            lines.move(to: NSPoint(x: 5.3, y: 9.85))
            lines.line(to: NSPoint(x: 10.4, y: 9.85))
            lines.move(to: NSPoint(x: 5.3, y: 7.15))
            lines.line(to: NSPoint(x: 8.7, y: 7.15))
            lines.lineWidth = 1.3
            lines.lineCapStyle = .round
            inkColor.setStroke()
            lines.stroke()

            // 3. Punch transparent knockout behind top clasp so top border doesn't bleed through
            let claspRect = NSRect(x: 5.75, y: 13.35, width: 4.5, height: 2.4)
            cg.saveGState()
            cg.setBlendMode(.clear)
            let claspKnockout = NSBezierPath(
                roundedRect: claspRect.insetBy(dx: -0.85, dy: -0.6),
                xRadius: 1.5,
                yRadius: 1.5
            )
            claspKnockout.fill()
            cg.restoreGState()

            let claspPath = NSBezierPath(roundedRect: claspRect, xRadius: 1.1, yRadius: 1.1)
            inkColor.setFill()
            claspPath.fill()

            // 4. Punch transparent knockout in bottom-right corner for crosshair or amber conflict dot overlay
            let accentCenter = conflictAccentCenterUnflipped
            let knockoutRadius: CGFloat = showConflictBadge ? 3.65 : 3.45
            cg.saveGState()
            cg.setBlendMode(.clear)
            let cornerKnockout = NSBezierPath(
                ovalIn: NSRect(
                    x: accentCenter.x - knockoutRadius,
                    y: accentCenter.y - knockoutRadius,
                    width: knockoutRadius * 2,
                    height: knockoutRadius * 2
                )
            )
            cornerKnockout.fill()
            cg.restoreGState()

            if !showConflictBadge {
                let arm: CGFloat = 2.2
                let plus = NSBezierPath()
                plus.move(to: NSPoint(x: accentCenter.x, y: accentCenter.y - arm))
                plus.line(to: NSPoint(x: accentCenter.x, y: accentCenter.y + arm))
                plus.move(to: NSPoint(x: accentCenter.x - arm, y: accentCenter.y))
                plus.line(to: NSPoint(x: accentCenter.x + arm, y: accentCenter.y))
                plus.lineWidth = 1.45
                plus.lineCapStyle = .round
                inkColor.setStroke()
                plus.stroke()
            }

            return true
        }
        image.isTemplate = true
        return image
    }
}

/// Hit-transparent (`hitTest -> nil`) `5.2×5.2pt` `systemOrange` circular dot subview mounted on
/// `NSStatusBarButton` when a hotkey conflict is detected, aligned concentrically inside the template icon's
/// bottom-right `.clear` circular knockout regardless of `isFlipped` or menu bar height.
final class StatusItemConflictDotView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func isAccessibilityElement() -> Bool {
        false
    }

    override func draw(_ dirtyRect: NSRect) {
        let iconSize = AppBrandIcon.statusIconPointSize
        let originX = (bounds.width - iconSize.width) * 0.5
        let originY = (bounds.height - iconSize.height) * 0.5
        let cx = originX + AppBrandIcon.conflictAccentCenterUnflipped.x
        let cy = isFlipped
            ? (originY + (iconSize.height - AppBrandIcon.conflictAccentCenterUnflipped.y))
            : (originY + AppBrandIcon.conflictAccentCenterUnflipped.y)
        let r = AppBrandIcon.conflictDotRadius
        let dotRect = NSRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2)
        NSColor.systemOrange.setFill()
        NSBezierPath(ovalIn: dotRect).fill()
    }
}
