import AppKit
import CoreGraphics

final class MagnifierHUDView: NSView {
    static let hudSize = NSSize(width: 154, height: 196)
    static let gridSize = 11

    private var patchImage: CGImage?
    private var cursorPixelPos: CGPoint = .zero
    private var selectionPixelSize: CGSize?
    private var sampledColor: SampledColor = SampledColor(r: 0, g: 0, b: 0)
    private var useRGBFormat: Bool = false

    override var isFlipped: Bool { false }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 11
        layer?.masksToBounds = true
        layer?.borderWidth = 1.0
        layer?.borderColor = NSColor(white: 1.0, alpha: 0.22).cgColor
        shadow = {
            let s = NSShadow()
            s.shadowBlurRadius = 16
            s.shadowOffset = NSSize(width: 0, height: -4)
            s.shadowColor = NSColor(white: 0, alpha: 0.45)
            return s
        }()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(
        patchImage: CGImage?,
        cursorPixelPos: CGPoint,
        selectionPixelSize: CGSize?,
        sampledColor: SampledColor,
        useRGBFormat: Bool
    ) {
        self.patchImage = patchImage
        self.cursorPixelPos = cursorPixelPos
        self.selectionPixelSize = selectionPixelSize
        self.sampledColor = sampledColor
        self.useRGBFormat = useRGBFormat
        needsDisplay = true
    }

    func clearImageBuffer() {
        patchImage = nil
    }

    /// Computes a smart frame next to `localPoint` that flips horizontally/vertically near screen edges.
    static func suggestedFrame(aroundLocalPoint point: CGPoint, in containerBounds: CGRect) -> CGRect {
        let size = hudSize
        let offsetX: CGFloat = 18
        let offsetY: CGFloat = 18
        let edgeMargin: CGFloat = 8

        var x = point.x + offsetX
        if x + size.width + edgeMargin > containerBounds.maxX {
            x = point.x - offsetX - size.width
        }
        var y = point.y - offsetY - size.height
        if y < containerBounds.minY + edgeMargin {
            y = point.y + offsetY
        }

        x = min(max(x, containerBounds.minX + edgeMargin), containerBounds.maxX - size.width - edgeMargin)
        y = min(max(y, containerBounds.minY + edgeMargin), containerBounds.maxY - size.height - edgeMargin)
        return CGRect(x: round(x), y: round(y), width: size.width, height: size.height)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        // Dark translucent slate backing
        let bgPath = NSBezierPath(roundedRect: bounds, xRadius: 11, yRadius: 11)
        NSColor(calibratedRed: 0.09, green: 0.10, blue: 0.13, alpha: 0.90).setFill()
        bgPath.fill()

        let gridRect = CGRect(x: 6, y: bounds.height - 6 - 110, width: bounds.width - 12, height: 110)

        // Draw 11×11 nearest-neighbor zoomed pixel grid
        ctx.saveGState()
        let clipPath = CGPath(roundedRect: gridRect, cornerWidth: 6, cornerHeight: 6, transform: nil)
        ctx.addPath(clipPath)
        ctx.clip()

        ctx.setFillColor(red: 0.06, green: 0.06, blue: 0.08, alpha: 1.0)
        ctx.fill(gridRect)

        if let img = patchImage {
            ctx.interpolationQuality = .none
            ctx.draw(img, in: gridRect)
        }

        // Subtle pixel gridlines
        let cellW = gridRect.width / CGFloat(Self.gridSize)
        let cellH = gridRect.height / CGFloat(Self.gridSize)
        ctx.setStrokeColor(red: 1, green: 1, blue: 1, alpha: 0.08)
        ctx.setLineWidth(0.5)
        for i in 1..<Self.gridSize {
            let x = gridRect.minX + CGFloat(i) * cellW
            ctx.move(to: CGPoint(x: x, y: gridRect.minY))
            ctx.addLine(to: CGPoint(x: x, y: gridRect.maxY))
            let y = gridRect.minY + CGFloat(i) * cellH
            ctx.move(to: CGPoint(x: gridRect.minX, y: y))
            ctx.addLine(to: CGPoint(x: gridRect.maxX, y: y))
        }
        ctx.strokePath()

        // Crosshair bands & highlighted center pixel
        let centerIdx = CGFloat(Self.gridSize / 2)
        let centerCell = CGRect(
            x: gridRect.minX + centerIdx * cellW,
            y: gridRect.minY + centerIdx * cellH,
            width: cellW,
            height: cellH
        )
        ctx.setFillColor(red: 0.25, green: 0.62, blue: 1.0, alpha: 0.20)
        ctx.fill(CGRect(x: gridRect.minX, y: centerCell.minY, width: gridRect.width, height: cellH))
        ctx.fill(CGRect(x: centerCell.minX, y: gridRect.minY, width: cellW, height: gridRect.height))

        ctx.setStrokeColor(red: 1, green: 1, blue: 1, alpha: 0.95)
        ctx.setLineWidth(1.8)
        ctx.stroke(centerCell)
        ctx.setStrokeColor(red: 0.16, green: 0.56, blue: 1.0, alpha: 1.0)
        ctx.setLineWidth(1.0)
        ctx.stroke(centerCell.insetBy(dx: -0.9, dy: -0.9))
        ctx.restoreGState()

        // Grid frame stroke
        ctx.setStrokeColor(red: 1, green: 1, blue: 1, alpha: 0.18)
        ctx.setLineWidth(0.75)
        ctx.addPath(clipPath)
        ctx.strokePath()

        // Row 1: Coordinates (X, Y) and optional selection W × H
        let monoFont = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .medium)
        let infoColor = NSColor(white: 0.92, alpha: 1.0)
        let dimColor = NSColor(white: 0.65, alpha: 1.0)

        let posStr = "(\(Int(cursorPixelPos.x)), \(Int(cursorPixelPos.y)))"
        let posAttrs: [NSAttributedString.Key: Any] = [.font: monoFont, .foregroundColor: infoColor]
        (posStr as NSString).draw(at: NSPoint(x: 9, y: 58), withAttributes: posAttrs)

        if let sel = selectionPixelSize, sel.width >= 1, sel.height >= 1 {
            let sizeStr = "\(Int(round(sel.width)))×\(Int(round(sel.height)))"
            let sizeAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 10.0, weight: .semibold),
                .foregroundColor: NSColor(calibratedRed: 0.42, green: 0.76, blue: 1.0, alpha: 1.0)
            ]
            let sWidth = (sizeStr as NSString).size(withAttributes: sizeAttrs).width
            (sizeStr as NSString).draw(at: NSPoint(x: bounds.width - 9 - sWidth, y: 58.5), withAttributes: sizeAttrs)
        }

        // Row 2: Live color swatch + HEX / RGB text
        let swatchRect = CGRect(x: 9, y: 34, width: 14, height: 14)
        let swatchPath = NSBezierPath(roundedRect: swatchRect, xRadius: 3.5, yRadius: 3.5)
        sampledColor.nsColor.setFill()
        swatchPath.fill()
        NSColor(white: 1.0, alpha: 0.35).setStroke()
        swatchPath.lineWidth = 0.75
        swatchPath.stroke()

        let colorText = sampledColor.formatted(asRGB: useRGBFormat)
        let colorAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 11.0, weight: .semibold),
            .foregroundColor: NSColor.white
        ]
        (colorText as NSString).draw(at: NSPoint(x: 28, y: 34.5), withAttributes: colorAttrs)

        // Divider
        ctx.setStrokeColor(red: 1, green: 1, blue: 1, alpha: 0.10)
        ctx.setLineWidth(0.5)
        ctx.move(to: CGPoint(x: 9, y: 25))
        ctx.addLine(to: CGPoint(x: bounds.width - 9, y: 25))
        ctx.strokePath()

        // Row 3: Concise hotkey hints
        let hintText = "Shift \(useRGBFormat ? "HEX" : "RGB") · C 复制色值"
        let hintAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 9.5, weight: .regular),
            .foregroundColor: dimColor
        ]
        let hintSize = (hintText as NSString).size(withAttributes: hintAttrs)
        (hintText as NSString).draw(at: NSPoint(x: (bounds.width - hintSize.width) / 2, y: 8.5), withAttributes: hintAttrs)

        // Outer hairline border
        ctx.setStrokeColor(red: 1, green: 1, blue: 1, alpha: 0.18)
        ctx.setLineWidth(1.0)
        ctx.addPath(CGPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), cornerWidth: 11, cornerHeight: 11, transform: nil))
        ctx.strokePath()
    }
}
