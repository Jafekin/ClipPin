import CoreGraphics
import Foundation

/// Also compiled by the ICNS generator so a rebuild uses the same palette as the app.
public enum AppIconStyle: String, CaseIterable, Sendable {
    case porcelain, graphite, ivory

    public static let defaultsKey = "ClipPin.appIconStyle"

    public static func preferred(in defaults: UserDefaults) -> Self {
        defaults.string(forKey: defaultsKey).flatMap(Self.init(rawValue:)) ?? .porcelain
    }

    private var palette: (top: Int, bottom: Int, ink: Int) {
        switch self {
        case .porcelain: return (0xFAFBFC, 0xEAEFF5, 0x235ADF)
        case .graphite:  return (0x292F3D, 0x121622, 0xF9FBFF)
        case .ivory:     return (0xFFFDF8, 0xEDEBE4, 0x1C2534)
        }
    }

    private func color(_ rgb: Int) -> CGColor {
        CGColor(srgbRed: CGFloat((rgb >> 16) & 255) / 255,
                green: CGFloat((rgb >> 8) & 255) / 255,
                blue: CGFloat(rgb & 255) / 255, alpha: 1)
    }

    // All renditions share a 32-unit, top-left-origin drawing. The loop passes
    // through the open corner of the frame and terminates in a pin.
    public static let mark: CGPath = {
        let frame = CGMutablePath()
        frame.move(to: CGPoint(x: 12.8, y: 5.85))
        frame.addLine(to: CGPoint(x: 10.2, y: 5.85))
        frame.addCurve(to: CGPoint(x: 5.65, y: 10.4),
                       control1: CGPoint(x: 7.1, y: 5.85), control2: CGPoint(x: 5.65, y: 7.3))
        frame.addLine(to: CGPoint(x: 5.65, y: 21.8))
        frame.addCurve(to: CGPoint(x: 10.2, y: 26.35),
                       control1: CGPoint(x: 5.65, y: 24.9), control2: CGPoint(x: 7.1, y: 26.35))
        frame.addLine(to: CGPoint(x: 21.6, y: 26.35))
        frame.addCurve(to: CGPoint(x: 26.15, y: 21.8),
                       control1: CGPoint(x: 24.7, y: 26.35), control2: CGPoint(x: 26.15, y: 24.9))
        frame.addLine(to: CGPoint(x: 26.15, y: 19.2))

        let clip = CGMutablePath()
        clip.move(to: CGPoint(x: 0, y: 10.7))
        clip.addLine(to: CGPoint(x: 0, y: -4.7))
        clip.addCurve(to: CGPoint(x: -5.9, y: -4.7),
                      control1: CGPoint(x: 0, y: -8.72), control2: CGPoint(x: -5.9, y: -8.72))
        clip.addLine(to: CGPoint(x: -5.9, y: 0.8))
        clip.addCurve(to: CGPoint(x: 5.9, y: 0.8),
                      control1: CGPoint(x: -5.9, y: 8.8), control2: CGPoint(x: 5.9, y: 8.8))
        clip.addLine(to: CGPoint(x: 5.9, y: -4.7))

        let mark = CGMutablePath()
        mark.addPath(frame.copy(strokingWithWidth: 2.7, lineCap: .round, lineJoin: .round, miterLimit: 1))
        mark.addPath(clip.copy(strokingWithWidth: 2.9, lineCap: .round, lineJoin: .round, miterLimit: 1),
                     transform: CGAffineTransform(translationX: 18.8, y: 13.2).rotated(by: .pi / 4))
        return mark
    }()

    // Use the macOS keyline at large sizes and whole-pixel margins in Finder lists.
    public func render(pixels: Int) -> CGImage? {
        guard pixels > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let side = CGFloat(pixels)
        let inset = pixels <= 32 ? side / 16 : (side * 100 / 1024).rounded()
        let scale = (side - 2 * inset) / 32
        context.translateBy(x: inset, y: side - inset)
        context.scaleBy(x: scale, y: -scale)
        let tile = CGPath(roundedRect: CGRect(x: 0, y: 0, width: 32, height: 32),
                          cornerWidth: 7.1, cornerHeight: 7.1, transform: nil)
        let (top, bottom, ink) = palette
        guard let gradient = CGGradient(colorsSpace: space, colors: [color(top), color(bottom)] as CFArray,
                                        locations: nil) else { return nil }

        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: -0.8 * scale), blur: 1.2 * scale,
                          color: CGColor(srgbRed: 0, green: 0.08, blue: 0.2, alpha: 0.24))
        context.setFillColor(color(bottom))
        context.addPath(tile)
        context.fillPath()
        context.restoreGState()

        context.addPath(tile)
        context.clip()
        context.drawLinearGradient(gradient, start: CGPoint(x: 13, y: 0), end: CGPoint(x: 19, y: 32),
                                   options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        context.addPath(tile)
        context.setLineWidth(0.31)
        context.setStrokeColor(CGColor(gray: self == .graphite ? 1 : 0.1, alpha: 0.12))
        context.strokePath()
        context.addPath(Self.mark)
        context.setFillColor(color(ink))
        context.fillPath()
        return context.makeImage()
    }
}
