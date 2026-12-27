import AppKit
import ClipPinCore

extension AppIconStyle {
    var displayName: String {
        switch self {
        case .porcelain: return "瓷白蓝"
        case .graphite: return "石墨白"
        case .ivory: return "米白墨"
        }
    }
}

enum AppBrandIcon {
    static var appIcon: NSImage { image(for: AppSettings.shared.appIconStyle) }

    // Small previews stay cheap when Settings re-renders. Only the active style
    // needs a high-resolution rendition for NSApplication.
    static func image(for style: AppIconStyle, pointSize: CGFloat = 256) -> NSImage {
        let size = NSSize(width: pointSize, height: pointSize)
        let image = NSImage(size: size, flipped: false) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            let pixels = Int(abs(context.convertToDeviceSpace(rect).width).rounded())
            guard let bitmap = style.render(pixels: max(16, pixels)) else { return false }
            context.draw(bitmap, in: rect)
            return true
        }
        image.accessibilityDescription = style.displayName
        return image
    }

    static let statusIconPointSize = NSSize(width: 18, height: 18)
    static let conflictAccentCenterUnflipped = NSPoint(x: 14.5, y: 3.5)
    static let conflictDotRadius: CGFloat = 2.6

    static func renderStatusBarIcon(showConflictBadge: Bool, colorStyle: AppIconStyle? = nil) -> NSImage {
        let size = statusIconPointSize
        let image = NSImage(size: size, flipped: false) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            if let colorStyle {
                Self.image(for: colorStyle, pointSize: size.width).draw(in: NSRect(origin: .zero, size: size))
            } else {
                context.saveGState()
                context.translateBy(x: size.width / 2, y: size.height / 2)
                context.scaleBy(x: 0.64, y: -0.64)
                context.translateBy(x: -16, y: -16)
                context.addPath(AppIconStyle.mark)
                context.setFillColor(CGColor(gray: 0, alpha: 1))
                context.fillPath()
                context.restoreGState()
            }

            // AppKit tints the template. The orange dot is a separate, click-through view.
            if showConflictBadge {
                let center = conflictAccentCenterUnflipped
                let radius = conflictDotRadius + 1
                context.saveGState()
                context.setBlendMode(.clear)
                context.fillEllipse(in: CGRect(x: center.x - radius, y: center.y - radius,
                                                width: radius * 2, height: radius * 2))
                context.restoreGState()
            }
            return true
        }
        image.isTemplate = colorStyle == nil
        return image
    }
}

/// Let the status button receive clicks anywhere, including on the badge.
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
