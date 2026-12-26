import AppKit
import CoreGraphics
import CoreImage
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
final class AnnotationRenderer {
    private struct MosaicCacheKey: Hashable {
        let mode: MosaicMode
        let strengthBucket: Int
    }

    private var ciContext: CIContext?
    private var mosaicCache: [MosaicCacheKey: CGImage] = [:]
    private var mosaicCacheOrder: [MosaicCacheKey] = []
    private let maxCachedMosaicEntries = 4

    func clearCaches() {
        mosaicCache.removeAll()
        mosaicCacheOrder.removeAll()
        ciContext?.clearCaches()
        ciContext = nil
    }

    deinit {
        clearCaches()
    }

    /// Renders `baseImage` + `document` at exact `baseImage.width × baseImage.height` native resolution.
    func renderCompositeCGImage(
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
                drawMosaicItem(item, baseImage: baseImage, in: ctx, targetSize: targetSize, unitScale: unitScale, nativeDPI: nativeDPI(baseImage: baseImage, imagePointSize: imagePointSize))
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
            // Small vertex dots for clarity while clicking segments
            ctx.saveGState()
            for pt in inProgressPolylinePoints {
                let p = pt.cgPoint(in: targetSize)
                let r = max(3.0, 3.5 * unitScale)
                ctx.setFillColor(NSColor.white.cgColor)
                ctx.fillEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2))
                ctx.setStrokeColor(style.color.cgColor)
                ctx.setLineWidth(max(1.2, 1.5 * unitScale))
                ctx.strokeEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2))
            }
            ctx.restoreGState()
        }
    }

    /// Renders interactive selection outline and handles (on-screen only).
    func drawSelectionOverlay(
        for item: AnnotationItem,
        in ctx: CGContext,
        targetSize: CGSize,
        imagePointSize: CGSize,
        unitScale: CGFloat
    ) {
        let boundsPt = AnnotationGeometry.itemBoundsPoints(item, imagePointSize: imagePointSize)
        let scaledBounds = CGRect(
            x: boundsPt.origin.x * unitScale,
            y: boundsPt.origin.y * unitScale,
            width: boundsPt.width * unitScale,
            height: boundsPt.height * unitScale
        )

        ctx.saveGState()
        ctx.setStrokeColor(NSColor.controlAccentColor.withAlphaComponent(0.9).cgColor)
        ctx.setLineWidth(1.25)
        ctx.setLineDash(phase: 0, lengths: [4, 3])
        ctx.stroke(scaledBounds.insetBy(dx: -3, dy: -3))
        ctx.setLineDash(phase: 0, lengths: [])

        for (kind, pt) in AnnotationGeometry.handles(for: item, imagePointSize: imagePointSize) {
            let viewPt = CGPoint(x: pt.x * unitScale, y: pt.y * unitScale)
            let isSecondaryHandle = (kind == .magnifierSourceRadius || kind == .magnifierLensRadius)
            let r: CGFloat = isSecondaryHandle ? 4.5 : 5.0
            let circle = CGRect(x: viewPt.x - r, y: viewPt.y - r, width: r * 2, height: r * 2)
            ctx.setFillColor(isSecondaryHandle ? NSColor.systemOrange.cgColor : NSColor.white.cgColor)
            ctx.fillEllipse(in: circle)
            ctx.setStrokeColor(NSColor.controlAccentColor.cgColor)
            ctx.setLineWidth(1.6)
            ctx.strokeEllipse(in: circle)
        }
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
            let path = CGPath(roundedRect: rect, cornerWidth: 3, cornerHeight: 3, transform: nil)

            if isRedacted {
                ctx.setStrokeColor(NSColor.systemGreen.withAlphaComponent(isHovered ? 0.95 : 0.75).cgColor)
                ctx.setLineWidth(isHovered ? 2.0 : 1.2)
                ctx.addPath(path)
                ctx.strokePath()
            } else {
                ctx.setFillColor(NSColor.systemOrange.withAlphaComponent(isHovered ? 0.25 : 0.08).cgColor)
                ctx.addPath(path)
                ctx.fillPath()
                ctx.setStrokeColor(NSColor.systemOrange.withAlphaComponent(isHovered ? 0.95 : 0.65).cgColor)
                ctx.setLineWidth(isHovered ? 1.8 : 1.0)
                ctx.setLineDash(phase: 0, lengths: [3, 2])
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

    private func drawCGImageUpright(_ image: CGImage, in rect: CGRect, context: CGContext) {
        context.saveGState()
        context.translateBy(x: rect.minX, y: rect.maxY)
        context.scaleBy(x: 1, y: -1)
        context.draw(image, in: CGRect(origin: .zero, size: rect.size))
        context.restoreGState()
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
                let rad = min(max(4.0, 8.0 * unitScale), min(r.width, r.height) * 0.28)
                path = CGPath(roundedRect: r, cornerWidth: rad, cornerHeight: rad, transform: nil)
            } else {
                path = CGPath(rect: r, transform: nil)
            }
        case .ellipse:
            path = CGPath(ellipseIn: r, transform: nil)
        }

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
                let rad = min(max(4.0, 8.0 * unitScale), min(r.width, r.height) * 0.25)
                compound.addRoundedRect(in: r, cornerWidth: rad, cornerHeight: rad)
            } else {
                compound.addRect(r)
            }
        }
        ctx.addPath(compound)
        ctx.setFillColor(first.1.withAlpha(first.2).cgColor)
        ctx.fillPath(using: .evenOdd)

        // Subtle crisp outline around each spotlight window
        for (rect, _, _, isRounded) in cutouts {
            let r = rect.cgRect(in: targetSize)
            guard r.width > 1 && r.height > 1 else { continue }
            let outline: CGPath
            if isRounded {
                let rad = min(max(4.0, 8.0 * unitScale), min(r.width, r.height) * 0.25)
                outline = CGPath(roundedRect: r, cornerWidth: rad, cornerHeight: rad, transform: nil)
            } else {
                outline = CGPath(rect: r, transform: nil)
            }
            ctx.addPath(outline)
            ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.35).cgColor)
            ctx.setLineWidth(max(1.0, 1.0 * unitScale))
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
            let rad = min(max(3.0, 6.0 * unitScale), min(r.width, r.height) * 0.25)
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

        ctx.saveGState()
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

        // Proportional tapered PixPin-style arrow polygon
        let angle = atan2(p1.y - p0.y, p1.x - p0.x)
        let headLength = min(length * 0.6, max(12.0 * unitScale, strokeW * 4.4))
        let headHalfWidth = headLength * 0.56
        let neckHalfWidth = max(strokeW * 0.55, headHalfWidth * 0.30)
        let tailHalfWidth = max(0.8 * unitScale, strokeW * 0.22)
        let neckBack = headLength * 0.74

        let ux = cos(angle), uy = sin(angle)
        let nx = -uy, ny = ux

        let neckCenter = CGPoint(x: p1.x - ux * neckBack, y: p1.y - uy * neckBack)
        let headBaseCenter = CGPoint(x: p1.x - ux * headLength, y: p1.y - uy * headLength)

        let path = CGMutablePath()
        path.move(to: CGPoint(x: p0.x + nx * tailHalfWidth, y: p0.y + ny * tailHalfWidth))
        path.addLine(to: CGPoint(x: neckCenter.x + nx * neckHalfWidth, y: neckCenter.y + ny * neckHalfWidth))
        path.addLine(to: CGPoint(x: headBaseCenter.x + nx * headHalfWidth, y: headBaseCenter.y + ny * headHalfWidth))
        path.addLine(to: p1)
        path.addLine(to: CGPoint(x: headBaseCenter.x - nx * headHalfWidth, y: headBaseCenter.y - ny * headHalfWidth))
        path.addLine(to: CGPoint(x: neckCenter.x - nx * neckHalfWidth, y: neckCenter.y - ny * neckHalfWidth))
        path.addLine(to: CGPoint(x: p0.x - nx * tailHalfWidth, y: p0.y - ny * tailHalfWidth))
        path.closeSubpath()

        ctx.setFillColor(color.cgColor)
        ctx.addPath(path)
        ctx.fillPath()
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

        ctx.saveGState()
        ctx.setStrokeColor(color.cgColor)
        ctx.setLineWidth(strokeW)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        let bodyEnd: CGPoint
        if hasArrowhead {
            let pPrev = cgPts[cgPts.count - 2]
            let pLast = cgPts[cgPts.count - 1]
            let segLen = hypot(pLast.x - pPrev.x, pLast.y - pPrev.y)
            let headLen = min(segLen * 0.65, max(11.0 * unitScale, strokeW * 4.0))
            if segLen > 2.0 {
                let ux = (pLast.x - pPrev.x) / segLen
                let uy = (pLast.y - pPrev.y) / segLen
                bodyEnd = CGPoint(x: pLast.x - ux * headLen * 0.65, y: pLast.y - uy * headLen * 0.65)
            } else {
                bodyEnd = pLast
            }
        } else {
            bodyEnd = cgPts[cgPts.count - 1]
        }

        ctx.move(to: cgPts[0])
        for i in 1..<(cgPts.count - 1) {
            ctx.addLine(to: cgPts[i])
        }
        ctx.addLine(to: bodyEnd)
        ctx.strokePath()

        if hasArrowhead {
            let pPrev = cgPts[cgPts.count - 2]
            let pLast = cgPts[cgPts.count - 1]
            let segLen = hypot(pLast.x - pPrev.x, pLast.y - pPrev.y)
            if segLen > 2.0 {
                let angle = atan2(pLast.y - pPrev.y, pLast.x - pPrev.x)
                let headLen = min(segLen * 0.65, max(11.0 * unitScale, strokeW * 4.0))
                let headHalfW = headLen * 0.56
                let ux = cos(angle), uy = sin(angle)
                let nx = -uy, ny = ux
                let baseCenter = CGPoint(x: pLast.x - ux * headLen, y: pLast.y - uy * headLen)
                let head = CGMutablePath()
                head.move(to: pLast)
                head.addLine(to: CGPoint(x: baseCenter.x + nx * headHalfW, y: baseCenter.y + ny * headHalfW))
                head.addLine(to: CGPoint(x: baseCenter.x - nx * headHalfW, y: baseCenter.y - ny * headHalfW))
                head.closeSubpath()
                ctx.setFillColor(color.cgColor)
                ctx.addPath(head)
                ctx.fillPath()
            }
        }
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
        let drawColor = isMarker ? color.withAlpha(0.42) : color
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
        let strokeW = max(1.5, CGFloat(borderWidth) * unitScale)

        let srcRectTarget = CGRect(x: sc.x - sr, y: sc.y - sr, width: sr * 2, height: sr * 2)
        let lensRectTarget = CGRect(x: lc.x - lr, y: lc.y - lr, width: lr * 2, height: lr * 2)

        ctx.saveGState()

        // Connecting leader line between source edge and lens edge
        let dx = lc.x - sc.x
        let dy = lc.y - sc.y
        let dist = hypot(dx, dy)
        if dist > sr + lr {
            let ux = dx / dist, uy = dy / dist
            let pA = CGPoint(x: sc.x + ux * sr, y: sc.y + uy * sr)
            let pB = CGPoint(x: lc.x - ux * lr, y: lc.y - uy * lr)
            ctx.setStrokeColor(borderColor.withAlpha(0.85).cgColor)
            ctx.setLineWidth(max(1.2, 1.8 * unitScale))
            ctx.move(to: pA)
            ctx.addLine(to: pB)
            ctx.strokePath()
        }

        // Source indicator ring/box
        let srcPath: CGPath = (shape == .circle)
            ? CGPath(ellipseIn: srcRectTarget, transform: nil)
            : CGPath(roundedRect: srcRectTarget, cornerWidth: 4 * unitScale, cornerHeight: 4 * unitScale, transform: nil)
        ctx.addPath(srcPath)
        ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.45).cgColor)
        ctx.setLineWidth(max(2.0, 2.5 * unitScale))
        ctx.strokePath()
        ctx.addPath(srcPath)
        ctx.setStrokeColor(borderColor.cgColor)
        ctx.setLineWidth(max(1.2, 1.5 * unitScale))
        ctx.strokePath()

        // Magnified lens with shadow
        let lensPath: CGPath = (shape == .circle)
            ? CGPath(ellipseIn: lensRectTarget, transform: nil)
            : CGPath(roundedRect: lensRectTarget, cornerWidth: 8 * unitScale, cornerHeight: 8 * unitScale, transform: nil)

        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: 3 * unitScale), blur: 10 * unitScale, color: NSColor.black.withAlphaComponent(0.35).cgColor)
        ctx.addPath(lensPath)
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.fillPath()
        ctx.restoreGState()

        // Sample source crop from full-res baseImage (top-left origin matches CGImage.cropping!)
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

        // Fill lens backdrop in case crop goes near image edge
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
            // Position cropped subrect precisely inside lensRectTarget if near edge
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
            ctx.interpolationQuality = .high
            drawCGImageUpright(cropped, in: destRect, context: ctx)
        }
        ctx.restoreGState()

        // Lens border ring
        ctx.addPath(lensPath)
        ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.35).cgColor)
        ctx.setLineWidth(strokeW + 1.5 * unitScale)
        ctx.strokePath()
        ctx.addPath(lensPath)
        ctx.setStrokeColor(borderColor.cgColor)
        ctx.setLineWidth(strokeW)
        ctx.strokePath()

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
        let maxTextWidth = max(targetSize.width - ptOrigin.x - 4 * unitScale, scaledFontSize * 4)
        let measured = (text as NSString).boundingRect(
            with: CGSize(width: maxTextWidth, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: attrs
        )
        let textRect = CGRect(
            x: ptOrigin.x,
            y: ptOrigin.y,
            width: ceil(measured.width) + 2,
            height: ceil(measured.height) + 2
        )

        ctx.saveGState()
        if hasPillBackground {
            let padX = max(6.0 * unitScale, scaledFontSize * 0.4)
            let padY = max(3.0 * unitScale, scaledFontSize * 0.22)
            let pillRect = textRect.insetBy(dx: -padX, dy: -padY)
            let luminance = 0.299 * color.red + 0.587 * color.green + 0.114 * color.blue
            let bgColor = luminance > 0.6
                ? NSColor.black.withAlphaComponent(0.72)
                : NSColor.white.withAlphaComponent(0.88)
            let pillPath = CGPath(roundedRect: pillRect, cornerWidth: 6 * unitScale, cornerHeight: 6 * unitScale, transform: nil)
            ctx.addPath(pillPath)
            ctx.setFillColor(bgColor.cgColor)
            ctx.fillPath()
        }

        let previous = NSGraphicsContext.current
        let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: true)
        NSGraphicsContext.current = nsCtx
        (text as NSString).draw(
            with: textRect,
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: attrs
        )
        NSGraphicsContext.current = previous
        ctx.restoreGState()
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
        let r = max(8.0 * unitScale, CGFloat(radiusPoints) * unitScale)
        let circle = CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)

        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: 1.5 * unitScale), blur: 4 * unitScale, color: NSColor.black.withAlphaComponent(0.28).cgColor)
        if isFilled {
            ctx.setFillColor(color.cgColor)
            ctx.fillEllipse(in: circle)
            ctx.setShadow(offset: .zero, blur: 0, color: nil)
            ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.85).cgColor)
            ctx.setLineWidth(max(1.2, 1.4 * unitScale))
            ctx.strokeEllipse(in: circle)
        } else {
            ctx.setFillColor(NSColor.white.withAlphaComponent(0.92).cgColor)
            ctx.fillEllipse(in: circle)
            ctx.setShadow(offset: .zero, blur: 0, color: nil)
            ctx.setStrokeColor(color.cgColor)
            ctx.setLineWidth(max(1.8, 2.4 * unitScale))
            ctx.strokeEllipse(in: circle)
        }

        let label = "\(number)"
        let fontSize = r * (label.count >= 2 ? 0.92 : 1.12)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: fontSize, weight: .bold),
            .foregroundColor: isFilled ? NSColor.white : color.nsColor
        ]
        let size = (label as NSString).size(withAttributes: attrs)
        let drawPt = CGPoint(x: c.x - size.width * 0.5, y: c.y - size.height * 0.5)
        let previous = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        (label as NSString).draw(at: drawPt, withAttributes: attrs)
        NSGraphicsContext.current = previous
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
            clipPath = CGPath(roundedRect: r, cornerWidth: 2 * unitScale, cornerHeight: 2 * unitScale, transform: nil)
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
