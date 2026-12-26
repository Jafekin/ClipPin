import AppKit
import CoreGraphics

final class MagnifierHUDView: NSView {
    /// Exact 11 × 16pt = 176×176 square pixel grid + 8pt side margins + 76pt info footer -> zero Moiré & generous hint margins.
    static let hudSize = NSSize(width: 192, height: 260)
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
        layer?.cornerRadius = 12
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        shadow = {
            let s = NSShadow()
            s.shadowBlurRadius = 18
            s.shadowOffset = NSSize(width: 0, height: -5)
            s.shadowColor = NSColor(white: 0, alpha: 0.48)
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

    /// Computes a smart frame next to `localPoint` strictly clamped inside `safeBounds`
    /// (never hiding under Menu Bar, MacBook Notch, or Dock, and avoiding `avoidRect` & cursor).
    static func suggestedFrame(
        aroundLocalPoint point: CGPoint,
        in safeBounds: CGRect,
        avoiding avoidRect: CGRect? = nil
    ) -> CGRect {
        let size = hudSize
        let offsetX: CGFloat = 20
        let offsetY: CGFloat = 20
        let edgeMargin: CGFloat = 8

        let minX = safeBounds.minX + edgeMargin
        let maxX = max(minX, safeBounds.maxX - size.width - edgeMargin)
        let minY = safeBounds.minY + edgeMargin
        let maxY = max(minY, safeBounds.maxY - size.height - edgeMargin)

        var x = point.x + offsetX
        if x + size.width + edgeMargin > safeBounds.maxX {
            x = point.x - offsetX - size.width
        }
        var y = point.y - offsetY - size.height
        if y < minY {
            y = point.y + offsetY
        }

        x = min(max(x, minX), maxX)
        y = min(max(y, minY), maxY)

        var candidate = CGRect(x: round(x), y: round(y), width: size.width, height: size.height)

        // Avoid overlapping the window header / dimensions pill when hovering near top of a window.
        if let pill = avoidRect, candidate.intersects(pill.insetBy(dx: -6, dy: -6)) {
            let belowPillY = pill.minY - 10 - size.height
            let rightOfPillX = pill.maxX + 12
            if rightOfPillX <= maxX && !(CGRect(x: rightOfPillX, y: candidate.minY, width: size.width, height: size.height)
                .insetBy(dx: -8, dy: -8).contains(point)) {
                candidate.origin.x = round(rightOfPillX)
            } else if belowPillY >= minY {
                candidate.origin.y = round(belowPillY)
            }
        }

        // If clamping near corners pushed the HUD onto the cursor itself, flip horizontally away.
        if candidate.insetBy(dx: -10, dy: -10).contains(point) {
            let altLeft = point.x - offsetX - size.width
            let altRight = point.x + offsetX
            if altLeft >= minX {
                candidate.origin.x = round(altLeft)
            } else if altRight <= maxX {
                candidate.origin.x = round(altRight)
            }
        }
        return candidate
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        // 1. Dark slate frosted glass card backing with continuous corners
        let cardPath = CaptureGeometry.continuousRoundedPath(in: bounds, radius: 12)
        ctx.saveGState()
        ctx.addPath(cardPath)
        ctx.setFillColor(NSColor(srgbRed: 0.08, green: 0.09, blue: 0.12, alpha: 0.93).cgColor)
        ctx.fillPath()
        ctx.restoreGState()

        // Exact 11 × 16.0pt = 176×176 square grid
        let pad: CGFloat = 8
        let gridDim: CGFloat = 176
        let gridRect = CGRect(x: pad, y: bounds.height - pad - gridDim, width: gridDim, height: gridDim)
        let gridPath = CaptureGeometry.continuousRoundedPath(in: gridRect, radius: 7)

        // 2. 11×11 nearest-neighbor zoomed pixel grid
        ctx.saveGState()
        ctx.addPath(gridPath)
        ctx.clip()

        ctx.setFillColor(red: 0.05, green: 0.06, blue: 0.08, alpha: 1.0)
        ctx.fill(gridRect)

        if let img = patchImage {
            ctx.interpolationQuality = .none
            ctx.draw(img, in: gridRect)
        }

        let cellSize = gridDim / CGFloat(Self.gridSize) // Exact 14.0pt

        // Subtle pixel gridlines on crisp half-pixel boundaries
        ctx.setStrokeColor(red: 1, green: 1, blue: 1, alpha: 0.10)
        ctx.setLineWidth(0.5)
        for i in 1..<Self.gridSize {
            let x = gridRect.minX + CGFloat(i) * cellSize
            ctx.move(to: CGPoint(x: x, y: gridRect.minY))
            ctx.addLine(to: CGPoint(x: x, y: gridRect.maxY))
            let y = gridRect.minY + CGFloat(i) * cellSize
            ctx.move(to: CGPoint(x: gridRect.minX, y: y))
            ctx.addLine(to: CGPoint(x: gridRect.maxX, y: y))
        }
        ctx.strokePath()

        // Subtle crosshair row & column highlight bands (excluding center pixel itself so sampled color stays pure)
        let centerIdx = CGFloat(Self.gridSize / 2)
        let centerCell = CGRect(
            x: gridRect.minX + centerIdx * cellSize,
            y: gridRect.minY + centerIdx * cellSize,
            width: cellSize,
            height: cellSize
        )
        let bandColor = NSColor(srgbRed: 0.25, green: 0.65, blue: 1.0, alpha: 0.14).cgColor
        ctx.setFillColor(bandColor)
        ctx.fill(CGRect(x: gridRect.minX, y: centerCell.minY, width: centerCell.minX - gridRect.minX, height: cellSize))
        ctx.fill(CGRect(x: centerCell.maxX, y: centerCell.minY, width: gridRect.maxX - centerCell.maxX, height: cellSize))
        ctx.fill(CGRect(x: centerCell.minX, y: gridRect.minY, width: cellSize, height: centerCell.minY - gridRect.minY))
        ctx.fill(CGRect(x: centerCell.minX, y: centerCell.maxY, width: cellSize, height: gridRect.maxY - centerCell.maxY))

        // High-contrast double-ring center pixel reticle (legible on both pure white and pure black pixels)
        ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.88).cgColor)
        ctx.setLineWidth(1.2)
        ctx.stroke(centerCell.insetBy(dx: -1.1, dy: -1.1))

        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.98).cgColor)
        ctx.setLineWidth(1.6)
        ctx.stroke(centerCell.insetBy(dx: 0.2, dy: 0.2))
        ctx.restoreGState()

        // Crisp grid rim border
        ctx.saveGState()
        ctx.addPath(gridPath)
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.18).cgColor)
        ctx.setLineWidth(0.75)
        ctx.strokePath()
        ctx.restoreGState()

        // 3. Row 1 (y = 53): Cursor pixel coordinates + optional selection W×H
        let coordFont = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .medium)
        let coordAttrs: [NSAttributedString.Key: Any] = [
            .font: coordFont,
            .foregroundColor: NSColor(white: 0.86, alpha: 1.0)
        ]
        let posStr = "X \(Int(cursorPixelPos.x))  Y \(Int(cursorPixelPos.y))"
        (posStr as NSString).draw(at: NSPoint(x: 10, y: 54), withAttributes: coordAttrs)

        if let sel = selectionPixelSize, sel.width >= 1, sel.height >= 1 {
            let sizeStr = "\(Int(round(sel.width)))×\(Int(round(sel.height)))"
            let sizeAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 10.0, weight: .semibold),
                .foregroundColor: NSColor(srgbRed: 0.45, green: 0.78, blue: 1.0, alpha: 1.0)
            ]
            let sWidth = ceil((sizeStr as NSString).size(withAttributes: sizeAttrs).width)
            (sizeStr as NSString).draw(at: NSPoint(x: bounds.width - 10 - sWidth, y: 54.5), withAttributes: sizeAttrs)
        }

        // 4. Row 2 (y = 30): Live color swatch + Color value + HEX/RGB format badge
        let swatchRect = CGRect(x: 10, y: 30, width: 15, height: 15)
        let swatchPath = CaptureGeometry.continuousRoundedPath(in: swatchRect, radius: 4)
        let innerSwatchPath = CaptureGeometry.continuousRoundedPath(in: swatchRect.insetBy(dx: 0.75, dy: 0.75), radius: 3.3)
        ctx.saveGState()
        ctx.addPath(swatchPath)
        ctx.setFillColor(sampledColor.nsColor.cgColor)
        ctx.fillPath()
        ctx.addPath(innerSwatchPath)
        ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.28).cgColor)
        ctx.setLineWidth(0.6)
        ctx.strokePath()
        ctx.addPath(swatchPath)
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.46).cgColor)
        ctx.setLineWidth(1.0)
        ctx.strokePath()
        ctx.restoreGState()

        let valueText = useRGBFormat ? sampledColor.compactRGBChannels : sampledColor.hexString
        let valueAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: useRGBFormat ? 10.5 : 11.5, weight: .semibold),
            .foregroundColor: NSColor.white
        ]
        let valueSize = (valueText as NSString).size(withAttributes: valueAttrs)
        (valueText as NSString).draw(
            at: NSPoint(x: 31, y: 30 + round((15 - valueSize.height) * 0.5)),
            withAttributes: valueAttrs
        )

        // Format badge pill ("HEX" or "RGB") on right
        let badgeLabel = useRGBFormat ? "RGB" : "HEX"
        let badgeAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 9.0, weight: .bold),
            .foregroundColor: NSColor(srgbRed: 0.54, green: 0.82, blue: 1.0, alpha: 1.0)
        ]
        let badgeTextSize = (badgeLabel as NSString).size(withAttributes: badgeAttrs)
        let badgeW = max(30, ceil(badgeTextSize.width) + 10)
        let badgeH: CGFloat = 15
        let badgeRect = CGRect(x: bounds.width - 10 - badgeW, y: 30, width: badgeW, height: badgeH)
        let badgePath = CaptureGeometry.continuousRoundedPath(in: badgeRect, radius: 4.5)
        ctx.saveGState()
        ctx.addPath(badgePath)
        ctx.setFillColor(NSColor(srgbRed: 0.16, green: 0.54, blue: 1.0, alpha: 0.24).cgColor)
        ctx.fillPath()
        ctx.addPath(badgePath)
        ctx.setStrokeColor(NSColor(srgbRed: 0.42, green: 0.75, blue: 1.0, alpha: 0.36).cgColor)
        ctx.setLineWidth(0.6)
        ctx.strokePath()
        ctx.restoreGState()

        (badgeLabel as NSString).draw(
            at: NSPoint(
                x: badgeRect.minX + (badgeW - badgeTextSize.width) * 0.5,
                y: badgeRect.minY + round((badgeH - badgeTextSize.height) * 0.5)
            ),
            withAttributes: badgeAttrs
        )

        // 5. Hairline divider
        ctx.saveGState()
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.11).cgColor)
        ctx.setLineWidth(0.5)
        ctx.move(to: CGPoint(x: 10, y: 23.5))
        ctx.addLine(to: CGPoint(x: bounds.width - 10, y: 23.5))
        ctx.strokePath()
        ctx.restoreGState()

        // 6. Row 3 Footer: Clean hotkey & 1px arrow-nudge hint with >=10pt horizontal margins and zero clipping
        let fullHint = "Shift 切换 · C 复制 · 方向键微调"
        let fallbackHint = "Shift 切换 · C 复制色值"
        let hintAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 10.0, weight: .medium),
            .foregroundColor: NSColor(white: 0.66, alpha: 1.0)
        ]
        let fullSize = (fullHint as NSString).size(withAttributes: hintAttrs)
        let chosenHint: String
        let hintSize: NSSize
        if ceil(fullSize.width) <= bounds.width - 20.0 {
            chosenHint = fullHint
            hintSize = fullSize
        } else {
            chosenHint = fallbackHint
            hintSize = (fallbackHint as NSString).size(withAttributes: hintAttrs)
        }
        (chosenHint as NSString).draw(
            at: NSPoint(x: round((bounds.width - hintSize.width) * 0.5), y: 6.5),
            withAttributes: hintAttrs
        )

        // 7. Outer glass rim border
        ctx.saveGState()
        ctx.addPath(CaptureGeometry.continuousRoundedPath(in: bounds.insetBy(dx: 0.5, dy: 0.5), radius: 11.5))
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.20).cgColor)
        ctx.setLineWidth(1.0)
        ctx.strokePath()
        ctx.restoreGState()
    }
}
