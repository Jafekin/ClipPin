import AppKit
import CoreGraphics
import CoreImage
import CoreText
import Foundation

/// Detected OCR text line box for AutoMosaic smart redaction.
public struct AutoMosaicTextBox: Equatable, Sendable {
    public let id: String
    public let rect: NormalizedRect // top-left origin 0...1
    public let text: String

    public init(id: String, rect: NormalizedRect, text: String) {
        self.id = id
        self.rect = rect
        self.text = text
    }
}

/// Shared vector + CoreImage renderer used by both the interactive canvas and full-resolution export.
public final class AnnotationRenderer {
    private struct MosaicCacheKey: Hashable {
        let mode: MosaicMode
        let strengthBucket: Int
    }

    private var ciContext: CIContext?
    private var mosaicCache: [MosaicCacheKey: CGImage] = [:]
    private var mosaicCacheOrder: [MosaicCacheKey] = []
    private let maxCachedMosaicEntries = 4

    public init() {}

    public func clearCaches() {
        mosaicCache.removeAll()
        mosaicCacheOrder.removeAll()
        ciContext?.clearCaches()
        ciContext = nil
    }

    deinit {
        clearCaches()
    }

    /// Renders `baseImage` + `document` at exact `baseImage.width × baseImage.height` native resolution.
    public func renderCompositeCGImage(
        baseImage: CGImage,
        dpiScale: CGFloat,
        document: AnnotationDocument
    ) -> CGImage {
        let width = max(1, baseImage.width)
        let height = max(1, baseImage.height)
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue

        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return baseImage
        }

        ctx.interpolationQuality = .high
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)

        let targetSize = CGSize(width: width, height: height)
        let effectiveDPI = max(dpiScale, 1.0)
        let imagePointSize = CGSize(
            width: CGFloat(width) / effectiveDPI,
            height: CGFloat(height) / effectiveDPI
        )

        // Draw base image upright in standard CGContext space first.
        ctx.draw(baseImage, in: CGRect(origin: .zero, size: targetSize))

        // Flip to top-left origin so drawing matches the flipped AppKit canvas identically.
        ctx.saveGState()
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: 1, y: -1)

        renderDocument(
            document,
            baseImage: baseImage,
            in: ctx,
            targetSize: targetSize,
            imagePointSize: imagePointSize,
            unitScale: effectiveDPI,
            drawBaseImage: false
        )

        ctx.restoreGState()
        return ctx.makeImage() ?? baseImage
    }

    /// Renders inside an already top-left-flipped `CGContext` (such as `AnnotationCanvasView`).
    func renderDocument(
        _ document: AnnotationDocument,
        baseImage: CGImage,
        in ctx: CGContext,
        targetSize: CGSize,
        imagePointSize: CGSize,
        unitScale: CGFloat,
        drawBaseImage: Bool,
        previewItem: AnnotationItem? = nil,
        inProgressPolylinePoints: [NormalizedPoint] = [],
        inProgressPolylineStyle: (color: AnnotationColor, width: Double, hasHead: Bool)? = nil,
        editingTextItemID: UUID? = nil
    ) {
        let bounds = CGRect(origin: .zero, size: targetSize)

        if drawBaseImage {
            drawCGImageUpright(baseImage, in: bounds, context: ctx)
        }

        var allItems = document.items
        if let previewItem {
            allItems.append(previewItem)
        }

        // Layer 1: Mosaic redactions (directly alter underlying base pixels)
        for item in allItems {
            switch item.payload {
            case .mosaicRect, .mosaicBrush:
                drawMosaicItem(
                    item,
                    baseImage: baseImage,
                    in: ctx,
                    targetSize: targetSize,
                    unitScale: unitScale,
                    nativeDPI: nativeDPI(baseImage: baseImage, imagePointSize: imagePointSize)
                )
            default:
                break
            }
        }

        // Layer 2: Watermark (above base/mosaic, below spotlight/callouts so annotations stay readable)
        if let watermark = document.watermark, watermark.isVisible {
            drawWatermark(watermark, in: ctx, targetSize: targetSize, unitScale: unitScale)
        }

        // Layer 3: Spotlight cutout masks (combined via even-odd so multiple cutouts stay transparent)
        let cutoutItems = allItems.compactMap { item -> (NormalizedRect, AnnotationColor, Double, Bool)? in
            if case let .spotlight(mode, rect, color, opacity, isRounded) = item.payload, mode == .cutoutDim {
                return (rect, color, opacity, isRounded)
            }
            return nil
        }
        if !cutoutItems.isEmpty {
            drawCombinedCutoutSpotlights(cutoutItems, in: ctx, targetSize: targetSize, unitScale: unitScale)
        }

        // Layer 4: Highlight fills & all vector annotations in z-order
        for item in allItems {
            if let editingID = editingTextItemID, item.id == editingID {
                continue
            }
            switch item.payload {
            case .mosaicRect, .mosaicBrush:
                break
            case let .spotlight(mode, rect, color, opacity, isRounded):
                if mode == .highlightFill {
                    drawHighlightSpotlight(rect: rect, color: color, opacity: opacity, isRounded: isRounded, in: ctx, targetSize: targetSize, unitScale: unitScale)
                }
            case let .shape(kind, rect, color, lineWidth, isFilled, isRounded):
                drawShape(kind: kind, rect: rect, color: color, lineWidth: lineWidth, isFilled: isFilled, isRounded: isRounded, in: ctx, targetSize: targetSize, unitScale: unitScale)
            case let .arrow(start, end, color, lineWidth, hasHead):
                drawArrow(start: start, end: end, color: color, lineWidth: lineWidth, hasArrowhead: hasHead, in: ctx, targetSize: targetSize, unitScale: unitScale)
            case let .polyline(points, color, lineWidth, hasHead):
                drawPolyline(points: points, color: color, lineWidth: lineWidth, hasArrowhead: hasHead, in: ctx, targetSize: targetSize, unitScale: unitScale)
            case let .stroke(points, isMarker, color, lineWidth):
                drawStroke(points: points, isMarker: isMarker, color: color, lineWidth: lineWidth, in: ctx, targetSize: targetSize, unitScale: unitScale)
            case let .magnifier(srcCenter, srcRatio, lensCenter, lensRatio, zoom, shape, borderColor, borderWidth):
                drawMagnifier(
                    baseImage: baseImage,
                    sourceCenter: srcCenter,
                    sourceRadiusRatio: srcRatio,
                    lensCenter: lensCenter,
                    lensRadiusRatio: lensRatio,
                    zoom: zoom,
                    shape: shape,
                    borderColor: borderColor,
                    borderWidth: borderWidth,
                    in: ctx,
                    targetSize: targetSize,
                    unitScale: unitScale
                )
            case let .text(origin, text, fontSize, isBold, color, hasPill):
                drawText(
                    text: text,
                    origin: origin,
                    fontSize: fontSize,
                    isBold: isBold,
                    color: color,
                    hasPillBackground: hasPill,
                    in: ctx,
                    targetSize: targetSize,
                    imagePointSize: imagePointSize,
                    unitScale: unitScale
                )
            case let .serial(center, number, radiusPoints, color, isFilled):
                drawSerial(center: center, number: number, radiusPoints: radiusPoints, color: color, isFilled: isFilled, in: ctx, targetSize: targetSize, unitScale: unitScale)
            }
        }

        // Layer 5: Live polyline in-progress rubber-band preview
        if !inProgressPolylinePoints.isEmpty, let style = inProgressPolylineStyle {
            drawPolyline(
                points: inProgressPolylinePoints,
                color: style.color,
                lineWidth: style.width,
                hasArrowhead: style.hasHead,
                in: ctx,
                targetSize: targetSize,
                unitScale: unitScale
            )
            ctx.saveGState()
            for pt in inProgressPolylinePoints {
                let p = pt.cgPoint(in: targetSize)
                let r = max(3.2, 3.6 * unitScale)
                ctx.setFillColor(NSColor.white.cgColor)
                ctx.fillEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2))
                ctx.setStrokeColor(style.color.cgColor)
                ctx.setLineWidth(max(1.3, 1.5 * unitScale))
                ctx.strokeEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2))
            }
            ctx.restoreGState()
        }
    }

    /// Renders interactive selection outline and crisp `7.5pt` white circular handles (on-screen only).
    func drawSelectionOverlay(
        for item: AnnotationItem,
        in ctx: CGContext,
        targetSize: CGSize,
        imagePointSize: CGSize,
        unitScale: CGFloat
    ) {
        let accent = NSColor.controlAccentColor.usingColorSpace(.sRGB) ?? NSColor.systemBlue
        ctx.saveGState()

        switch item.payload {
        case let .arrow(start, end, _, _, _):
            let p0 = start.cgPoint(in: targetSize)
            let p1 = end.cgPoint(in: targetSize)
            ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.65).cgColor)
            ctx.setLineWidth(2.0)
            ctx.move(to: p0)
            ctx.addLine(to: p1)
            ctx.strokePath()
            ctx.setStrokeColor(accent.withAlphaComponent(0.92).cgColor)
            ctx.setLineWidth(1.15)
            ctx.setLineDash(phase: 0, lengths: [4, 2.5])
            ctx.move(to: p0)
            ctx.addLine(to: p1)
            ctx.strokePath()
            ctx.setLineDash(phase: 0, lengths: [])

        case let .polyline(points, _, _, _):
            if points.count >= 2 {
                let pts = points.map { $0.cgPoint(in: targetSize) }
                ctx.setStrokeColor(accent.withAlphaComponent(0.85).cgColor)
                ctx.setLineWidth(1.15)
                ctx.setLineDash(phase: 0, lengths: [4, 2.5])
                ctx.move(to: pts[0])
                for p in pts.dropFirst() { ctx.addLine(to: p) }
                ctx.strokePath()
                ctx.setLineDash(phase: 0, lengths: [])
            }

        case .magnifier:
            // Magnifier has dedicated source & lens rings; render clean radius guide whiskers to handles.
            let minDim = min(targetSize.width, targetSize.height)
            if case let .magnifier(src, srcR, lens, lensR, _, _, _, _) = item.payload {
                let sc = src.cgPoint(in: targetSize)
                let lc = lens.cgPoint(in: targetSize)
                let sr = CGFloat(srcR) * minDim
                let lr = CGFloat(lensR) * minDim
                ctx.setStrokeColor(accent.withAlphaComponent(0.75).cgColor)
                ctx.setLineWidth(1.1)
                ctx.setLineDash(phase: 0, lengths: [3, 2.5])
                ctx.strokeEllipse(in: CGRect(x: sc.x - sr - 2, y: sc.y - sr - 2, width: (sr + 2) * 2, height: (sr + 2) * 2))
                ctx.strokeEllipse(in: CGRect(x: lc.x - lr - 3, y: lc.y - lr - 3, width: (lr + 3) * 2, height: (lr + 3) * 2))
                ctx.setLineDash(phase: 0, lengths: [])
            }

        default:
            let boundsPt = AnnotationGeometry.itemBoundsPoints(item, imagePointSize: imagePointSize)
            let scaledBounds = CGRect(
                x: boundsPt.origin.x * unitScale,
                y: boundsPt.origin.y * unitScale,
                width: boundsPt.width * unitScale,
                height: boundsPt.height * unitScale
            ).insetBy(dx: -2.5, dy: -2.5)
            let framePath = CGPath(roundedRect: scaledBounds, cornerWidth: 3.5, cornerHeight: 3.5, transform: nil)

            ctx.addPath(framePath)
            ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.55).cgColor)
            ctx.setLineWidth(2.1)
            ctx.strokePath()

            ctx.addPath(framePath)
            ctx.setStrokeColor(accent.withAlphaComponent(0.95).cgColor)
            ctx.setLineWidth(1.2)
            ctx.setLineDash(phase: 0, lengths: [4.5, 2.8])
            ctx.strokePath()
            ctx.setLineDash(phase: 0, lengths: [])
        }

        // Crisp 7.5pt circular white handles with controlAccentColor border and soft drop shadow
        for (kind, pt) in AnnotationGeometry.handles(for: item, imagePointSize: imagePointSize) {
            let viewPt = CGPoint(x: pt.x * unitScale, y: pt.y * unitScale)
            let isSecondaryHandle = (kind == .magnifierSourceRadius || kind == .magnifierLensRadius)
            let diameter: CGFloat = isSecondaryHandle ? 6.8 : 7.5
            let r = diameter * 0.5
            let circle = CGRect(x: viewPt.x - r, y: viewPt.y - r, width: diameter, height: diameter)

            ctx.saveGState()
            ctx.setShadow(
                offset: CGSize(width: 0, height: 1.0),
                blur: 2.6,
                color: NSColor.black.withAlphaComponent(0.32).cgColor
            )
            ctx.setFillColor((isSecondaryHandle ? NSColor.systemOrange : NSColor.white).cgColor)
            ctx.fillEllipse(in: circle)
            ctx.restoreGState()

            ctx.setStrokeColor(accent.cgColor)
            ctx.setLineWidth(1.55)
            ctx.strokeEllipse(in: circle)
        }
        ctx.restoreGState()
    }

    /// Renders crisp ephemeral `1pt` dashed cyan/accent magnetic alignment guide lines wrapped in a
    /// `0.5pt` dark contrast halo (`2pt` outer stroke) across the aligned axis (on-screen only, never baked into exports).
    func drawAlignmentGuides(
        _ guides: [MagneticAlignmentGuide],
        in ctx: CGContext,
        targetSize: CGSize
    ) {
        guard !guides.isEmpty, targetSize.width > 1, targetSize.height > 1 else { return }

        let accent = NSColor.controlAccentColor.usingColorSpace(.sRGB) ?? NSColor.systemBlue
        let cyanR = 0.06 * 0.75 + Double(accent.redComponent) * 0.25
        let cyanG = 0.84 * 0.75 + Double(accent.greenComponent) * 0.25
        let cyanB = 1.00 * 0.75 + Double(accent.blueComponent) * 0.25
        let guideColor = NSColor(srgbRed: cyanR, green: cyanG, blue: cyanB, alpha: 0.97)
        let haloColor = NSColor.black.withAlphaComponent(0.52)
        let dashLengths: [CGFloat] = [4.5, 3.0]

        ctx.saveGState()
        ctx.setLineCap(.butt)

        for guide in guides {
            let startPt: CGPoint
            let endPt: CGPoint
            switch guide.axis {
            case .vertical:
                // Half-point alignment (`floor + 0.5`) lands a 1.0pt stroke on exact integer pixel boundaries at BOTH @1x and @2x Retina!
                let rawX = CGFloat(guide.normalizedPosition) * targetSize.width
                let x = min(max(floor(rawX) + 0.5, 0.5), targetSize.width - 0.5)
                startPt = CGPoint(x: x, y: 0)
                endPt = CGPoint(x: x, y: targetSize.height)
            case .horizontal:
                let rawY = CGFloat(guide.normalizedPosition) * targetSize.height
                let y = min(max(floor(rawY) + 0.5, 0.5), targetSize.height - 0.5)
                startPt = CGPoint(x: 0, y: y)
                endPt = CGPoint(x: targetSize.width, y: y)
            }

            // 0.5pt outer dark contrast halo around 1.0pt core -> 2.0pt dashed under-stroke
            ctx.setStrokeColor(haloColor.cgColor)
            ctx.setLineWidth(2.0)
            ctx.setLineDash(phase: 0, lengths: dashLengths)
            ctx.move(to: startPt)
            ctx.addLine(to: endPt)
            ctx.strokePath()

            // Crisp 1.0pt dashed cyan/accent guide core
            ctx.setStrokeColor(guideColor.cgColor)
            ctx.setLineWidth(1.0)
            ctx.setLineDash(phase: 0, lengths: dashLengths)
            ctx.move(to: startPt)
            ctx.addLine(to: endPt)
            ctx.strokePath()
        }

        ctx.setLineDash(phase: 0, lengths: [])
        ctx.restoreGState()
    }

    /// Renders detected OCR text boxes when `autoMosaic` tool is active (on-screen only).
    func drawAutoMosaicOverlay(
        boxes: [AutoMosaicTextBox],
        redactedIDs: Set<String>,
        hoveredID: String?,
        in ctx: CGContext,
        targetSize: CGSize
    ) {
        ctx.saveGState()
        for box in boxes {
            let rect = box.rect.cgRect(in: targetSize).insetBy(dx: -2, dy: -1)
            let isRedacted = redactedIDs.contains(box.id)
            let isHovered = (hoveredID == box.id)
            let path = CGPath(roundedRect: rect, cornerWidth: 3.5, cornerHeight: 3.5, transform: nil)

            if isRedacted {
                ctx.setStrokeColor(NSColor.systemGreen.withAlphaComponent(isHovered ? 0.95 : 0.78).cgColor)
                ctx.setLineWidth(isHovered ? 2.0 : 1.25)
                ctx.addPath(path)
                ctx.strokePath()
            } else {
                ctx.setFillColor(NSColor.systemOrange.withAlphaComponent(isHovered ? 0.25 : 0.09).cgColor)
                ctx.addPath(path)
                ctx.fillPath()
                ctx.setStrokeColor(NSColor.systemOrange.withAlphaComponent(isHovered ? 0.95 : 0.68).cgColor)
                ctx.setLineWidth(isHovered ? 1.8 : 1.05)
                ctx.setLineDash(phase: 0, lengths: [3.5, 2.2])
                ctx.addPath(path)
                ctx.strokePath()
                ctx.setLineDash(phase: 0, lengths: [])
            }
        }
        ctx.restoreGState()
    }

    // MARK: - Primitives

    private func nativeDPI(baseImage: CGImage, imagePointSize: CGSize) -> CGFloat {
        max(1.0, CGFloat(baseImage.width) / max(imagePointSize.width, 1.0))
    }

    private func colorLuminance(_ color: AnnotationColor) -> Double {
        0.299 * color.red + 0.587 * color.green + 0.114 * color.blue
    }

    private func applyAdaptiveCalloutShadow(
        for color: AnnotationColor,
        in ctx: CGContext,
        unitScale: CGFloat,
        elevation: CGFloat = 1.0
    ) {
        let lum = colorLuminance(color)
        // Bright colors (white, yellow) need a slightly crisper dark shadow halo so they pop on white UI screenshots.
        let alpha: CGFloat = lum > 0.74 ? 0.40 : (lum > 0.45 ? 0.30 : 0.24)
        ctx.setShadow(
            offset: CGSize(width: 0, height: 1.2 * elevation * unitScale),
            blur: max(2.0, 3.2 * elevation * unitScale),
            color: NSColor.black.withAlphaComponent(alpha).cgColor
        )
    }

    private func drawCGImageUpright(_ image: CGImage, in rect: CGRect, context: CGContext) {
        context.saveGState()
        context.translateBy(x: rect.minX, y: rect.maxY)
        context.scaleBy(x: 1, y: -1)
        context.draw(image, in: CGRect(origin: .zero, size: rect.size))
        context.restoreGState()
    }

    private func smoothSpotlightCornerRadius(for rect: CGRect, unitScale: CGFloat) -> CGFloat {
        let minSide = min(rect.width, rect.height)
        return min(max(5.0 * unitScale, minSide * 0.11), minSide * 0.30, 18.0 * unitScale)
    }

    private func drawShape(
        kind: AnnotationShapeKind,
        rect: NormalizedRect,
        color: AnnotationColor,
        lineWidth: Double,
        isFilled: Bool,
        isRounded: Bool,
        in ctx: CGContext,
        targetSize: CGSize,
        unitScale: CGFloat
    ) {
        let r = rect.cgRect(in: targetSize)
        guard r.width >= 0.5 || r.height >= 0.5 else { return }

        ctx.saveGState()
        let path: CGPath
        switch kind {
        case .rectangle:
            if isRounded {
                let rad = min(max(4.5, 8.5 * unitScale), min(r.width, r.height) * 0.26)
                path = CGPath(roundedRect: r, cornerWidth: rad, cornerHeight: rad, transform: nil)
            } else {
                path = CGPath(rect: r, transform: nil)
            }
        case .ellipse:
            path = CGPath(ellipseIn: r, transform: nil)
        }

        applyAdaptiveCalloutShadow(for: color, in: ctx, unitScale: unitScale, elevation: 0.9)
        if isFilled {
            ctx.setFillColor(color.cgColor)
            ctx.addPath(path)
            ctx.fillPath()
        } else {
            ctx.setStrokeColor(color.cgColor)
            ctx.setLineWidth(max(1.0, CGFloat(lineWidth) * unitScale))
            ctx.setLineJoin(.round)
            ctx.addPath(path)
            ctx.strokePath()
        }
        ctx.restoreGState()
    }

    private func drawCombinedCutoutSpotlights(
        _ cutouts: [(NormalizedRect, AnnotationColor, Double, Bool)],
        in ctx: CGContext,
        targetSize: CGSize,
        unitScale: CGFloat
    ) {
        guard let first = cutouts.first else { return }
        ctx.saveGState()
        let compound = CGMutablePath()
        compound.addRect(CGRect(origin: .zero, size: targetSize))
        for (rect, _, _, isRounded) in cutouts {
            let r = rect.cgRect(in: targetSize)
            guard r.width > 1 && r.height > 1 else { continue }
            if isRounded {
                let rad = smoothSpotlightCornerRadius(for: r, unitScale: unitScale)
                compound.addRoundedRect(in: r, cornerWidth: rad, cornerHeight: rad)
            } else {
                compound.addRect(r)
            }
        }
        ctx.addPath(compound)
        ctx.setFillColor(first.1.withAlpha(first.2).cgColor)
        ctx.fillPath(using: .evenOdd)

        // Dual-rim highlight around each spotlight cutout (subtle outer dark separation + crisp inner white rim)
        for (rect, _, _, isRounded) in cutouts {
            let r = rect.cgRect(in: targetSize)
            guard r.width > 1 && r.height > 1 else { continue }

            let outerRect = r.insetBy(dx: -0.6 * unitScale, dy: -0.6 * unitScale)
            let outerPath: CGPath
            let innerPath: CGPath
            if isRounded {
                let rad = smoothSpotlightCornerRadius(for: r, unitScale: unitScale)
                outerPath = CGPath(roundedRect: outerRect, cornerWidth: rad + 0.6 * unitScale, cornerHeight: rad + 0.6 * unitScale, transform: nil)
                innerPath = CGPath(roundedRect: r, cornerWidth: rad, cornerHeight: rad, transform: nil)
            } else {
                outerPath = CGPath(rect: outerRect, transform: nil)
                innerPath = CGPath(rect: r, transform: nil)
            }

            ctx.addPath(outerPath)
            ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.26).cgColor)
            ctx.setLineWidth(max(0.8, 1.0 * unitScale))
            ctx.strokePath()

            ctx.addPath(innerPath)
            ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.54).cgColor)
            ctx.setLineWidth(max(1.0, 1.15 * unitScale))
            ctx.strokePath()
        }
        ctx.restoreGState()
    }

    private func drawHighlightSpotlight(
        rect: NormalizedRect,
        color: AnnotationColor,
        opacity: Double,
        isRounded: Bool,
        in ctx: CGContext,
        targetSize: CGSize,
        unitScale: CGFloat
    ) {
        let r = rect.cgRect(in: targetSize)
        guard r.width > 1 && r.height > 1 else { return }
        ctx.saveGState()
        let path: CGPath
        if isRounded {
            let rad = smoothSpotlightCornerRadius(for: r, unitScale: unitScale) * 0.7
            path = CGPath(roundedRect: r, cornerWidth: rad, cornerHeight: rad, transform: nil)
        } else {
            path = CGPath(rect: r, transform: nil)
        }
        let effectiveColor = (color == .black) ? AnnotationColor.yellow : color
        ctx.addPath(path)
        ctx.setFillColor(effectiveColor.withAlpha(min(max(opacity, 0.12), 0.75)).cgColor)
        ctx.fillPath()
        ctx.restoreGState()
    }

    private func drawArrow(
        start: NormalizedPoint,
        end: NormalizedPoint,
        color: AnnotationColor,
        lineWidth: Double,
        hasArrowhead: Bool,
        in ctx: CGContext,
        targetSize: CGSize,
        unitScale: CGFloat
    ) {
        let p0 = start.cgPoint(in: targetSize)
        let p1 = end.cgPoint(in: targetSize)
        let length = hypot(p1.x - p0.x, p1.y - p0.y)
        guard length >= 1.5 else { return }

        let strokeW = max(1.5, CGFloat(lineWidth) * unitScale)
        let lum = colorLuminance(color)

        ctx.saveGState()
        applyAdaptiveCalloutShadow(for: color, in: ctx, unitScale: unitScale, elevation: 1.05)

        if !hasArrowhead {
            ctx.setStrokeColor(color.cgColor)
            ctx.setLineWidth(strokeW)
            ctx.setLineCap(.round)
            ctx.move(to: p0)
            ctx.addLine(to: p1)
            ctx.strokePath()
            ctx.restoreGState()
            return
        }

        let arrowPath = AnnotationGeometry.taperedArrowPolygon(
            start: p0,
            end: p1,
            lineWidth: lineWidth,
            unitScale: unitScale
        )

        ctx.setFillColor(color.cgColor)
        ctx.addPath(arrowPath)
        ctx.fillPath()

        // Crisp hairline contrast rim for high-luminance arrows (white / bright yellow) so edges stay razor-sharp
        if lum > 0.78 {
            ctx.setShadow(offset: .zero, blur: 0, color: nil)
            ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.18).cgColor)
            ctx.setLineWidth(max(0.5, 0.65 * unitScale))
            ctx.setLineJoin(.round)
            ctx.addPath(arrowPath)
            ctx.strokePath()
        }

        ctx.restoreGState()
    }

    private func drawPolyline(
        points: [NormalizedPoint],
        color: AnnotationColor,
        lineWidth: Double,
        hasArrowhead: Bool,
        in ctx: CGContext,
        targetSize: CGSize,
        unitScale: CGFloat
    ) {
        guard points.count >= 2 else { return }
        let cgPts = points.map { $0.cgPoint(in: targetSize) }
        let strokeW = max(1.5, CGFloat(lineWidth) * unitScale)

        let barbedHead: (headPath: CGPath, shaftEnd: CGPoint)?
        if hasArrowhead {
            barbedHead = AnnotationGeometry.barbedArrowheadPolygon(
                from: cgPts[cgPts.count - 2],
                to: cgPts[cgPts.count - 1],
                lineWidth: lineWidth,
                unitScale: unitScale
            )
        } else {
            barbedHead = nil
        }

        ctx.saveGState()
        applyAdaptiveCalloutShadow(for: color, in: ctx, unitScale: unitScale, elevation: 1.0)
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)

        ctx.setStrokeColor(color.cgColor)
        ctx.setLineWidth(strokeW)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        let bodyEnd = barbedHead?.shaftEnd ?? cgPts[cgPts.count - 1]
        ctx.move(to: cgPts[0])
        for i in 1..<(cgPts.count - 1) {
            ctx.addLine(to: cgPts[i])
        }
        ctx.addLine(to: bodyEnd)
        ctx.strokePath()

        if let barbedHead {
            ctx.setFillColor(color.cgColor)
            ctx.addPath(barbedHead.headPath)
            ctx.fillPath()
        }

        ctx.endTransparencyLayer()
        ctx.restoreGState()
    }

    private func smoothPath(for points: [CGPoint]) -> CGPath {
        let path = CGMutablePath()
        guard let first = points.first else { return path }
        path.move(to: first)
        if points.count == 1 {
            path.addLine(to: CGPoint(x: first.x + 0.1, y: first.y + 0.1))
            return path
        }
        if points.count == 2 {
            path.addLine(to: points[1])
            return path
        }
        for i in 1..<(points.count - 1) {
            let mid = CGPoint(
                x: (points[i].x + points[i + 1].x) * 0.5,
                y: (points[i].y + points[i + 1].y) * 0.5
            )
            path.addQuadCurve(to: mid, control: points[i])
        }
        if let last = points.last {
            path.addLine(to: last)
        }
        return path
    }

    private func drawStroke(
        points: [NormalizedPoint],
        isMarker: Bool,
        color: AnnotationColor,
        lineWidth: Double,
        in ctx: CGContext,
        targetSize: CGSize,
        unitScale: CGFloat
    ) {
        guard !points.isEmpty else { return }
        let cgPts = points.map { $0.cgPoint(in: targetSize) }
        let path = smoothPath(for: cgPts)

        ctx.saveGState()
        if !isMarker {
            applyAdaptiveCalloutShadow(for: color, in: ctx, unitScale: unitScale, elevation: 0.7)
        }
        let drawColor = isMarker ? color.withAlpha(0.40) : color
        ctx.setStrokeColor(drawColor.cgColor)
        ctx.setLineWidth(max(1.0, CGFloat(lineWidth) * unitScale))
        ctx.setLineCap(isMarker ? .butt : .round)
        ctx.setLineJoin(.round)
        ctx.addPath(path)
        ctx.strokePath()
        ctx.restoreGState()
    }

    private func drawMagnifier(
        baseImage: CGImage,
        sourceCenter: NormalizedPoint,
        sourceRadiusRatio: Double,
        lensCenter: NormalizedPoint,
        lensRadiusRatio: Double,
        zoom: Double,
        shape: MagnifierShape,
        borderColor: AnnotationColor,
        borderWidth: Double,
        in ctx: CGContext,
        targetSize: CGSize,
        unitScale: CGFloat
    ) {
        let minDim = min(targetSize.width, targetSize.height)
        let sc = sourceCenter.cgPoint(in: targetSize)
        let sr = max(6.0, CGFloat(sourceRadiusRatio) * minDim)
        let lc = lensCenter.cgPoint(in: targetSize)
        let lr = max(14.0, CGFloat(lensRadiusRatio) * minDim)
        let strokeW = max(2.0 * unitScale, CGFloat(borderWidth) * unitScale)
        let isLightBorder = colorLuminance(borderColor) > 0.82

        let srcRectTarget = CGRect(x: sc.x - sr, y: sc.y - sr, width: sr * 2, height: sr * 2)
        let lensRectTarget = CGRect(x: lc.x - lr, y: lc.y - lr, width: lr * 2, height: lr * 2)
        let lensCorner = min(10.0 * unitScale, lr * 0.28)
        let srcCorner = min(5.0 * unitScale, sr * 0.28)

        ctx.saveGState()

        // Clean dual-layer connecting leader line between source edge and lens edge (no muddy black halo)
        let dx = lc.x - sc.x
        let dy = lc.y - sc.y
        let dist = hypot(dx, dy)
        if dist > sr + lr {
            let ux = dx / dist, uy = dy / dist
            let pA = CGPoint(x: sc.x + ux * sr, y: sc.y + uy * sr)
            let pB = CGPoint(x: lc.x - ux * lr, y: lc.y - uy * lr)

            ctx.saveGState()
            ctx.setShadow(
                offset: CGSize(width: 0, height: 1.0 * unitScale),
                blur: 2.2 * unitScale,
                color: NSColor.black.withAlphaComponent(0.20).cgColor
            )
            ctx.setStrokeColor(borderColor.withAlpha(0.95).cgColor)
            ctx.setLineWidth(max(1.5, 1.9 * unitScale))
            ctx.setLineCap(.round)
            ctx.move(to: pA)
            ctx.addLine(to: pB)
            ctx.strokePath()
            ctx.restoreGState()
        }

        // Source indicator crisp dual color + white ring (zero muddy dark halo)
        let srcPath: CGPath = (shape == .circle)
            ? CGPath(ellipseIn: srcRectTarget, transform: nil)
            : CGPath(roundedRect: srcRectTarget, cornerWidth: srcCorner, cornerHeight: srcCorner, transform: nil)
        ctx.saveGState()
        ctx.setShadow(
            offset: CGSize(width: 0, height: 1.0 * unitScale),
            blur: 2.5 * unitScale,
            color: NSColor.black.withAlphaComponent(0.20).cgColor
        )
        ctx.addPath(srcPath)
        ctx.setStrokeColor(borderColor.withAlpha(0.96).cgColor)
        ctx.setLineWidth(max(1.5, 1.75 * unitScale))
        ctx.strokePath()
        ctx.restoreGState()

        let srcInnerInset = max(1.2, 1.45 * unitScale)
        let srcInnerRect = srcRectTarget.insetBy(dx: srcInnerInset, dy: srcInnerInset)
        if srcInnerRect.width > 4 && srcInnerRect.height > 4 {
            let srcInnerPath: CGPath = (shape == .circle)
                ? CGPath(ellipseIn: srcInnerRect, transform: nil)
                : CGPath(
                    roundedRect: srcInnerRect,
                    cornerWidth: max(1.5, srcCorner - srcInnerInset),
                    cornerHeight: max(1.5, srcCorner - srcInnerInset),
                    transform: nil
                )
            ctx.addPath(srcInnerPath)
            let innerRingColor = isLightBorder
                ? NSColor.black.withAlphaComponent(0.22)
                : NSColor.white.withAlphaComponent(0.86)
            ctx.setStrokeColor(innerRingColor.cgColor)
            ctx.setLineWidth(max(0.85, 1.0 * unitScale))
            ctx.setLineDash(phase: 0, lengths: [3.5 * unitScale, 2.5 * unitScale])
            ctx.strokePath()
            ctx.setLineDash(phase: 0, lengths: [])
        }

        // Realistic loupe lens with soft elevation drop shadow
        let lensPath: CGPath = (shape == .circle)
            ? CGPath(ellipseIn: lensRectTarget, transform: nil)
            : CGPath(roundedRect: lensRectTarget, cornerWidth: lensCorner, cornerHeight: lensCorner, transform: nil)

        ctx.saveGState()
        ctx.setShadow(
            offset: CGSize(width: 0, height: 4.5 * unitScale),
            blur: 14.0 * unitScale,
            color: NSColor.black.withAlphaComponent(0.36).cgColor
        )
        ctx.addPath(lensPath)
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.fillPath()
        ctx.restoreGState()

        // Sample source crop from full-res baseImage (top-left origin matches CGImage.cropping)
        let imgW = CGFloat(baseImage.width)
        let imgH = CGFloat(baseImage.height)
        let imgMin = min(imgW, imgH)
        let clampedZoom = max(1.5, min(zoom, 6.0))
        let cropHalf = max(4.0, CGFloat(lensRadiusRatio / clampedZoom) * imgMin)
        let cropCenterX = CGFloat(sourceCenter.x) * imgW
        let cropCenterY = CGFloat(sourceCenter.y) * imgH

        ctx.saveGState()
        ctx.addPath(lensPath)
        ctx.clip()

        ctx.setFillColor(NSColor(white: 0.14, alpha: 1.0).cgColor)
        ctx.fill(lensRectTarget)

        let rawCrop = CGRect(
            x: cropCenterX - cropHalf,
            y: cropCenterY - cropHalf,
            width: cropHalf * 2,
            height: cropHalf * 2
        )
        let imgBounds = CGRect(x: 0, y: 0, width: imgW, height: imgH)
        let validCrop = rawCrop.intersection(imgBounds).integral
        if !validCrop.isNull && validCrop.width >= 1 && validCrop.height >= 1,
           let cropped = baseImage.cropping(to: validCrop) {
            let rx = (validCrop.minX - rawCrop.minX) / rawCrop.width
            let ry = (validCrop.minY - rawCrop.minY) / rawCrop.height
            let rw = validCrop.width / rawCrop.width
            let rh = validCrop.height / rawCrop.height
            let destRect = CGRect(
                x: lensRectTarget.minX + rx * lensRectTarget.width,
                y: lensRectTarget.minY + ry * lensRectTarget.height,
                width: rw * lensRectTarget.width,
                height: rh * lensRectTarget.height
            )
            ctx.interpolationQuality = clampedZoom >= 3.5 ? .none : .high
            drawCGImageUpright(cropped, in: destRect, context: ctx)
        }

        // Optical top-left glass specular arc highlight along upper-left perimeter (keeps center pixels 100% pure)
        if shape == .circle && lr > 16.0 * unitScale {
            let softArcRadius = max(4.0, lr - strokeW * 0.5 - 3.6 * unitScale)
            let softArc = CGMutablePath()
            softArc.addArc(
                center: lc,
                radius: softArcRadius,
                startAngle: -CGFloat.pi * 0.87,
                endAngle: -CGFloat.pi * 0.20,
                clockwise: false
            )
            ctx.addPath(softArc)
            ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.16).cgColor)
            ctx.setLineWidth(max(2.2 * unitScale, lr * 0.065))
            ctx.setLineCap(.round)
            ctx.strokePath()

            let crispArcRadius = max(4.0, lr - strokeW * 0.5 - 2.2 * unitScale)
            let crispArc = CGMutablePath()
            crispArc.addArc(
                center: lc,
                radius: crispArcRadius,
                startAngle: -CGFloat.pi * 0.82,
                endAngle: -CGFloat.pi * 0.26,
                clockwise: false
            )
            ctx.addPath(crispArc)
            ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.45).cgColor)
            ctx.setLineWidth(max(1.0, 1.25 * unitScale))
            ctx.setLineCap(.round)
            ctx.strokePath()
        } else if shape == .rectangle && lr > 16.0 * unitScale {
            let sheenInset = strokeW * 0.5 + 2.4 * unitScale
            let sheenRect = lensRectTarget.insetBy(dx: sheenInset, dy: sheenInset)
            let sheen = CGMutablePath()
            sheen.move(to: CGPoint(x: sheenRect.minX, y: sheenRect.minY + sheenRect.height * 0.42))
            sheen.addLine(to: CGPoint(x: sheenRect.minX, y: sheenRect.minY + max(2, lensCorner - sheenInset)))
            sheen.addQuadCurve(
                to: CGPoint(x: sheenRect.minX + max(2, lensCorner - sheenInset), y: sheenRect.minY),
                control: CGPoint(x: sheenRect.minX, y: sheenRect.minY)
            )
            sheen.addLine(to: CGPoint(x: sheenRect.minX + sheenRect.width * 0.55, y: sheenRect.minY))
            ctx.addPath(sheen)
            ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.40).cgColor)
            ctx.setLineWidth(max(1.0, 1.25 * unitScale))
            ctx.setLineCap(.round)
            ctx.strokePath()
        }
        ctx.restoreGState()

        // Crisp outer colored bezel + separate inner white glass bezel ring
        if isLightBorder {
            let outerHairlineRect = lensRectTarget.insetBy(dx: -strokeW * 0.5 - 0.3 * unitScale, dy: -strokeW * 0.5 - 0.3 * unitScale)
            let outerHairlinePath: CGPath = (shape == .circle)
                ? CGPath(ellipseIn: outerHairlineRect, transform: nil)
                : CGPath(roundedRect: outerHairlineRect, cornerWidth: lensCorner + strokeW * 0.5, cornerHeight: lensCorner + strokeW * 0.5, transform: nil)
            ctx.addPath(outerHairlinePath)
            ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.18).cgColor)
            ctx.setLineWidth(max(0.5, 0.65 * unitScale))
            ctx.strokePath()
        }

        ctx.addPath(lensPath)
        ctx.setStrokeColor(borderColor.cgColor)
        ctx.setLineWidth(strokeW)
        ctx.strokePath()

        if isLightBorder {
            let grooveInset = strokeW * 0.5 + 0.35 * unitScale
            let grooveRect = lensRectTarget.insetBy(dx: grooveInset, dy: grooveInset)
            if grooveRect.width > 4 && grooveRect.height > 4 {
                let groovePath: CGPath = (shape == .circle)
                    ? CGPath(ellipseIn: grooveRect, transform: nil)
                    : CGPath(roundedRect: grooveRect, cornerWidth: max(2.0, lensCorner - grooveInset), cornerHeight: max(2.0, lensCorner - grooveInset), transform: nil)
                ctx.addPath(groovePath)
                ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.18).cgColor)
                ctx.setLineWidth(max(0.6, 0.75 * unitScale))
                ctx.strokePath()
            }
        }

        let innerBezelInset = strokeW * 0.5 + (isLightBorder ? 1.15 : 0.85) * unitScale
        let innerBezelRect = lensRectTarget.insetBy(dx: innerBezelInset, dy: innerBezelInset)
        if innerBezelRect.width > 4 && innerBezelRect.height > 4 {
            let innerBezelPath: CGPath = (shape == .circle)
                ? CGPath(ellipseIn: innerBezelRect, transform: nil)
                : CGPath(
                    roundedRect: innerBezelRect,
                    cornerWidth: max(2.0, lensCorner - innerBezelInset),
                    cornerHeight: max(2.0, lensCorner - innerBezelInset),
                    transform: nil
                )
            ctx.addPath(innerBezelPath)
            ctx.setStrokeColor(NSColor.white.withAlphaComponent(isLightBorder ? 0.78 : 0.90).cgColor)
            ctx.setLineWidth(max(1.0, 1.25 * unitScale))
            ctx.strokePath()
        }

        ctx.restoreGState()
    }

    private func drawText(
        text: String,
        origin: NormalizedPoint,
        fontSize: Double,
        isBold: Bool,
        color: AnnotationColor,
        hasPillBackground: Bool,
        in ctx: CGContext,
        targetSize: CGSize,
        imagePointSize: CGSize,
        unitScale: CGFloat
    ) {
        guard !text.isEmpty else { return }
        let ptOrigin = origin.cgPoint(in: targetSize)
        let scaledFontSize = max(8.0, CGFloat(fontSize) * unitScale)
        let attrs = AnnotationGeometry.textAttributes(
            fontSize: scaledFontSize,
            isBold: isBold,
            color: color.nsColor
        )
        let maxTextWidth = max(targetSize.width - ptOrigin.x - 4.0 * unitScale, scaledFontSize * 4.0)
        let layout = AnnotationGeometry.textOpticalPillRect(
            text: text,
            originPt: ptOrigin,
            fontSize: scaledFontSize,
            isBold: isBold,
            hasPillBackground: hasPillBackground,
            maxTextWidth: maxTextWidth
        )
        let pillRect = layout.pillRect
        let textDrawRect = layout.textDrawRect

        ctx.saveGState()
        if hasPillBackground {
            let baseMetrics = AnnotationGeometry.textPillMetrics(fontSize: CGFloat(fontSize), hasPillBackground: true)
            let corner = min(baseMetrics.cornerRadius * unitScale, pillRect.height * 0.48)
            let luminance = colorLuminance(color)
            let isDarkPill = luminance > 0.6
            let bgColor = isDarkPill
                ? NSColor(calibratedWhite: 0.08, alpha: 0.84)
                : NSColor.white.withAlphaComponent(0.93)
            let pillPath = CGPath(roundedRect: pillRect, cornerWidth: corner, cornerHeight: corner, transform: nil)

            ctx.saveGState()
            ctx.setShadow(
                offset: CGSize(width: 0, height: 1.6 * unitScale),
                blur: 4.8 * unitScale,
                color: NSColor.black.withAlphaComponent(0.24).cgColor
            )
            ctx.addPath(pillPath)
            ctx.setFillColor(bgColor.cgColor)
            ctx.fillPath()
            ctx.restoreGState()

            // Subtle dual 0.5pt Retina hairlines (outer dark separation + inner glass rim)
            let outerStroke = 0.5 * unitScale
            let outerRect = pillRect.insetBy(dx: -outerStroke * 0.5, dy: -outerStroke * 0.5)
            let outerPath = CGPath(
                roundedRect: outerRect,
                cornerWidth: corner + outerStroke * 0.5,
                cornerHeight: corner + outerStroke * 0.5,
                transform: nil
            )
            ctx.addPath(outerPath)
            ctx.setStrokeColor(NSColor.black.withAlphaComponent(isDarkPill ? 0.30 : 0.11).cgColor)
            ctx.setLineWidth(outerStroke)
            ctx.strokePath()

            let innerStroke = 0.5 * unitScale
            let innerRect = pillRect.insetBy(dx: innerStroke * 0.5, dy: innerStroke * 0.5)
            if innerRect.width > 2 && innerRect.height > 2 {
                let innerPath = CGPath(
                    roundedRect: innerRect,
                    cornerWidth: max(1.0, corner - innerStroke * 0.5),
                    cornerHeight: max(1.0, corner - innerStroke * 0.5),
                    transform: nil
                )
                ctx.addPath(innerPath)
                ctx.setStrokeColor((isDarkPill
                    ? NSColor.white.withAlphaComponent(0.13)
                    : NSColor.white.withAlphaComponent(0.65)).cgColor)
                ctx.setLineWidth(innerStroke)
                ctx.strokePath()
            }
        } else {
            applyAdaptiveCalloutShadow(for: color, in: ctx, unitScale: unitScale, elevation: 0.85)
        }

        let previous = NSGraphicsContext.current
        let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: true)
        NSGraphicsContext.current = nsCtx
        (text as NSString).draw(
            with: textDrawRect,
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: attrs
        )
        NSGraphicsContext.current = previous
        ctx.restoreGState()
    }

    private func roundedBoldFont(size: CGFloat) -> NSFont {
        let base = NSFont.systemFont(ofSize: size, weight: .bold)
        if let roundedDesc = base.fontDescriptor.withDesign(.rounded),
           let rounded = NSFont(descriptor: roundedDesc, size: size) {
            return rounded
        }
        return base
    }

    private func drawSerial(
        center: NormalizedPoint,
        number: Int,
        radiusPoints: Double,
        color: AnnotationColor,
        isFilled: Bool,
        in ctx: CGContext,
        targetSize: CGSize,
        unitScale: CGFloat
    ) {
        let c = center.cgPoint(in: targetSize)
        let r = max(8.5 * unitScale, CGFloat(radiusPoints) * unitScale)
        let circle = CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)

        ctx.saveGState()
        if isFilled {
            let ringWidth = max(1.6, 1.9 * unitScale)
            let outerCircle = circle.insetBy(dx: -ringWidth * 0.5, dy: -ringWidth * 0.5)

            // Soft badge drop shadow under white outer ring
            ctx.saveGState()
            ctx.setShadow(
                offset: CGSize(width: 0, height: 1.8 * unitScale),
                blur: 4.8 * unitScale,
                color: NSColor.black.withAlphaComponent(0.32).cgColor
            )
            ctx.setFillColor(NSColor.white.cgColor)
            ctx.fillEllipse(in: circle.insetBy(dx: -ringWidth, dy: -ringWidth))
            ctx.restoreGState()

            // Crisp filled interior + white outer ring
            ctx.setFillColor(color.cgColor)
            ctx.fillEllipse(in: circle)

            ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.96).cgColor)
            ctx.setLineWidth(ringWidth)
            ctx.strokeEllipse(in: outerCircle)
        } else {
            ctx.saveGState()
            ctx.setShadow(
                offset: CGSize(width: 0, height: 1.6 * unitScale),
                blur: 4.2 * unitScale,
                color: NSColor.black.withAlphaComponent(0.24).cgColor
            )
            ctx.setFillColor(NSColor.white.withAlphaComponent(0.95).cgColor)
            ctx.fillEllipse(in: circle)
            ctx.restoreGState()

            ctx.setStrokeColor(color.cgColor)
            ctx.setLineWidth(max(1.9, 2.4 * unitScale))
            ctx.strokeEllipse(in: circle)
        }

        // Auto-scaling SF Rounded Bold numeral optically centered via exact CoreText glyph ink bounds
        let label = "\(number)"
        let scaleRatio: CGFloat
        switch label.count {
        case 1: scaleRatio = 1.12
        case 2: scaleRatio = 0.88
        default: scaleRatio = 0.68
        }
        var fontSize = max(7.0, r * scaleRatio)
        var font = roundedBoldFont(size: fontSize)
        let textColor = isFilled
            ? (colorLuminance(color) > 0.80 ? NSColor(calibratedWhite: 0.10, alpha: 1.0) : NSColor.white)
            : color.nsColor

        var attrStr = NSAttributedString(
            string: label,
            attributes: [.font: font, .foregroundColor: textColor]
        )
        var ctLine = CTLineCreateWithAttributedString(attrStr)
        var glyphBounds = CTLineGetBoundsWithOptions(ctLine, [.useGlyphPathBounds])
        let maxAllowedWidth = r * 1.48
        if glyphBounds.width > maxAllowedWidth && glyphBounds.width > 0.1 {
            fontSize *= (maxAllowedWidth / glyphBounds.width)
            font = roundedBoldFont(size: fontSize)
            attrStr = NSAttributedString(
                string: label,
                attributes: [.font: font, .foregroundColor: textColor]
            )
            ctLine = CTLineCreateWithAttributedString(attrStr)
            glyphBounds = CTLineGetBoundsWithOptions(ctLine, [.useGlyphPathBounds])
        }

        ctx.saveGState()
        ctx.translateBy(x: c.x, y: c.y)
        ctx.scaleBy(x: 1, y: -1)
        ctx.textMatrix = .identity
        ctx.textPosition = CGPoint(x: -glyphBounds.midX, y: -glyphBounds.midY)
        CTLineDraw(ctLine, ctx)
        ctx.restoreGState()

        ctx.restoreGState()
    }

    private func drawWatermark(
        _ watermark: AnnotationWatermark,
        in ctx: CGContext,
        targetSize: CGSize,
        unitScale: CGFloat
    ) {
        let text = watermark.text
        let fontSize = max(8.0 * unitScale, CGFloat(watermark.fontSize) * unitScale)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: fontSize, weight: .semibold),
            .foregroundColor: watermark.color.withAlpha(watermark.opacity).nsColor
        ]
        let size = (text as NSString).size(withAttributes: attrs)
        let stepX = max(size.width + fontSize * 3.0, fontSize * 5.0)
        let stepY = max(size.height + fontSize * 2.8, fontSize * 4.2)
        let diag = hypot(targetSize.width, targetSize.height)

        ctx.saveGState()
        ctx.clip(to: CGRect(origin: .zero, size: targetSize))
        ctx.translateBy(x: targetSize.width * 0.5, y: targetSize.height * 0.5)
        ctx.rotate(by: CGFloat(watermark.rotationDegrees) * .pi / 180.0)

        let previous = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)

        var y = -diag * 0.75
        var rowIndex = 0
        while y <= diag * 0.75 {
            var x = -diag * 0.75 + (rowIndex % 2 == 0 ? 0 : stepX * 0.5)
            while x <= diag * 0.75 {
                (text as NSString).draw(at: CGPoint(x: x, y: y), withAttributes: attrs)
                x += stepX
            }
            y += stepY
            rowIndex += 1
        }

        NSGraphicsContext.current = previous
        ctx.restoreGState()
    }

    private func drawMosaicItem(
        _ item: AnnotationItem,
        baseImage: CGImage,
        in ctx: CGContext,
        targetSize: CGSize,
        unitScale: CGFloat,
        nativeDPI: CGFloat
    ) {
        let mode: MosaicMode
        let strength: Double
        let clipPath: CGPath

        switch item.payload {
        case let .mosaicRect(rect, m, s, _):
            let r = rect.cgRect(in: targetSize)
            guard r.width > 1 && r.height > 1 else { return }
            mode = m
            strength = s
            clipPath = CGPath(roundedRect: r, cornerWidth: 2.5 * unitScale, cornerHeight: 2.5 * unitScale, transform: nil)
        case let .mosaicBrush(points, m, s, brushWidth):
            guard !points.isEmpty else { return }
            mode = m
            strength = s
            let cgPts = points.map { $0.cgPoint(in: targetSize) }
            let stroked = smoothPath(for: cgPts)
            let w = max(6.0 * unitScale, CGFloat(brushWidth) * unitScale)
            clipPath = stroked.copy(strokingWithWidth: w, lineCap: .round, lineJoin: .round, miterLimit: 2)
        default:
            return
        }

        // Compute filter strength in baseImage pixels so screen & composite export look identical.
        let strengthPx = max(2, Int((strength * Double(nativeDPI)).rounded()))
        guard let filtered = filteredMosaicImage(baseImage: baseImage, mode: mode, strengthPx: strengthPx) else {
            return
        }

        ctx.saveGState()
        ctx.addPath(clipPath)
        ctx.clip()
        drawCGImageUpright(filtered, in: CGRect(origin: .zero, size: targetSize), context: ctx)
        ctx.restoreGState()
    }

    private func filteredMosaicImage(baseImage: CGImage, mode: MosaicMode, strengthPx: Int) -> CGImage? {
        let bucket = max(2, (strengthPx / 2) * 2)
        let key = MosaicCacheKey(mode: mode, strengthBucket: bucket)
        if let cached = mosaicCache[key] {
            return cached
        }

        let context: CIContext
        if let existing = ciContext {
            context = existing
        } else {
            let created = CIContext(options: [.cacheIntermediates: false])
            ciContext = created
            context = created
        }

        return autoreleasepool {
            let ciInput = CIImage(cgImage: baseImage)
            let extent = ciInput.extent
            let outputCI: CIImage?
            switch mode {
            case .pixelate:
                let filter = CIFilter(name: "CIPixellate")
                filter?.setValue(ciInput, forKey: kCIInputImageKey)
                let scale = max(4.0, min(Double(bucket), Double(min(baseImage.width, baseImage.height)) * 0.5))
                filter?.setValue(scale, forKey: kCIInputScaleKey)
                filter?.setValue(CIVector(x: extent.midX, y: extent.midY), forKey: kCIInputCenterKey)
                outputCI = filter?.outputImage?.cropped(to: extent)
            case .blur:
                let clamped = ciInput.clampedToExtent()
                let filter = CIFilter(name: "CIGaussianBlur")
                filter?.setValue(clamped, forKey: kCIInputImageKey)
                filter?.setValue(max(2.0, Double(bucket) * 0.65), forKey: kCIInputRadiusKey)
                outputCI = filter?.outputImage?.cropped(to: extent)
            }

            guard let finalCI = outputCI,
                  let cgOut = context.createCGImage(finalCI, from: extent) else {
                return nil
            }

            if mosaicCacheOrder.count >= maxCachedMosaicEntries {
                let oldest = mosaicCacheOrder.removeFirst()
                mosaicCache.removeValue(forKey: oldest)
            }
            mosaicCache[key] = cgOut
            mosaicCacheOrder.append(key)
            return cgOut
        }
    }
}
