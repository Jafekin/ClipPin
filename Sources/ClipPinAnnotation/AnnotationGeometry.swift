import AppKit
import CoreGraphics
import CoreText
import Foundation

public enum AnnotationHandleKind: Equatable, Sendable {
    case none
    case move
    case topLeft
    case topRight
    case bottomLeft
    case bottomRight
    case start
    case end
    case vertex(Int)
    case magnifierSource
    case magnifierSourceRadius
    case magnifierLens
    case magnifierLensRadius
}

public enum AnnotationZOrderMove: Equatable, Sendable {
    case backward
    case forward
    case toBack
    case toFront
}

public enum AlignmentGuideAxis: Equatable, Sendable {
    /// Vertical guide line at normalized `x` (`0...1`), aligning `minX`, `midX`, or `maxX`.
    case vertical
    /// Horizontal guide line at normalized `y` (`0...1`), aligning `minY`, `midY`, or `maxY`.
    case horizontal
}

public enum AlignmentGuideAnchorKind: Equatable, Sendable {
    case itemEdge
    case itemCenter
    case canvasCenter
}

public struct MagneticAlignmentGuide: Equatable, Sendable {
    public var axis: AlignmentGuideAxis
    /// Normalized coordinate (`x` for `.vertical`, `y` for `.horizontal`, in `0...1`).
    public var normalizedPosition: Double
    /// Span start along the aligned axis in normalized coordinates (`0...1`).
    public var normalizedSpanStart: Double
    /// Span end along the aligned axis in normalized coordinates (`0...1`).
    public var normalizedSpanEnd: Double
    public var kind: AlignmentGuideAnchorKind

    public init(
        axis: AlignmentGuideAxis,
        normalizedPosition: Double,
        normalizedSpanStart: Double = 0.0,
        normalizedSpanEnd: Double = 1.0,
        kind: AlignmentGuideAnchorKind
    ) {
        self.axis = axis
        self.normalizedPosition = normalizedPosition
        self.normalizedSpanStart = normalizedSpanStart
        self.normalizedSpanEnd = normalizedSpanEnd
        self.kind = kind
    }
}

public struct MagneticSnapResult: Equatable, Sendable {
    public var snappedItem: AnnotationItem
    public var appliedDeltaNormalized: NormalizedPoint
    public var guides: [MagneticAlignmentGuide]

    public init(
        snappedItem: AnnotationItem,
        appliedDeltaNormalized: NormalizedPoint,
        guides: [MagneticAlignmentGuide]
    ) {
        self.snappedItem = snappedItem
        self.appliedDeltaNormalized = appliedDeltaNormalized
        self.guides = guides
    }
}

public enum AnnotationGeometry {
    // MARK: - Text Layout & Pill Geometry

    public static func textAttributes(
        fontSize: CGFloat,
        isBold: Bool,
        color: NSColor
    ) -> [NSAttributedString.Key: Any] {
        let clampedSize = max(6.0, fontSize)
        let weight: NSFont.Weight = isBold ? .bold : .regular
        let font = NSFont.systemFont(ofSize: clampedSize, weight: weight)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byWordWrapping
        paragraph.alignment = .left
        return [
            .font: font,
            .foregroundColor: color,
            .paragraphStyle: paragraph
        ]
    }

    public static func textPillMetrics(
        fontSize: CGFloat,
        hasPillBackground: Bool
    ) -> (padX: CGFloat, padY: CGFloat, cornerRadius: CGFloat) {
        if hasPillBackground {
            let padX = max(7.5, fontSize * 0.46)
            let padY = max(4.2, fontSize * 0.26)
            let corner = max(6.0, min(10.5, fontSize * 0.42))
            return (padX, padY, corner)
        } else {
            return (2.0, 1.0, 5.0)
        }
    }

    /// Computes exact TextKit + CoreText glyph-ink vertical bounds `[inkMinY, inkMaxY]` inside the
    /// layout rect starting at `(0, 0)`, anchored against a canonical cap+CJK reference (`"H中8"`) so
    /// single-line & multi-line CJK/Latin pills stay optically dead-centered vertically with 0.0pt jump
    /// between live `NSTextView` editing and committed CoreGraphics rendering.
    public static func textOpticalPillRect(
        text: String,
        originPt: CGPoint,
        fontSize: CGFloat,
        isBold: Bool,
        hasPillBackground: Bool,
        maxTextWidth: CGFloat,
        minimumTextWidth: CGFloat = 0
    ) -> (pillRect: CGRect, textDrawRect: CGRect) {
        let clampedFont = max(8.0, fontSize)
        let effectiveText = text.isEmpty ? "H中8" : text
        let attrs = textAttributes(fontSize: clampedFont, isBold: isBold, color: .white)
        let metrics = textPillMetrics(fontSize: clampedFont, hasPillBackground: hasPillBackground)

        let storage = NSTextStorage(string: effectiveText, attributes: attrs)
        let container = NSTextContainer(size: CGSize(width: max(32.0, maxTextWidth), height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        let layoutManager = NSLayoutManager()
        layoutManager.usesFontLeading = true
        layoutManager.addTextContainer(container)
        storage.addLayoutManager(layoutManager)
        layoutManager.ensureLayout(for: container)

        let used = layoutManager.usedRect(for: container)
        let numGlyphs = layoutManager.numberOfGlyphs

        // Canonical cap + CJK ideograph reference ink bounds above/below baseline so lowercase-only or live typing stays steady
        let refLine = CTLineCreateWithAttributedString(NSAttributedString(string: "H中8", attributes: attrs))
        let refBounds = CTLineGetBoundsWithOptions(refLine, [.useGlyphPathBounds])

        var inkMinY: CGFloat = 0
        var inkMaxY: CGFloat = max(ceil(used.height), ceil(clampedFont * 1.25))

        if numGlyphs > 0 {
            var firstLineGlyphRange = NSRange(location: 0, length: 0)
            let firstFrag = layoutManager.lineFragmentUsedRect(forGlyphAt: 0, effectiveRange: &firstLineGlyphRange)
            let firstBaselineY = firstFrag.minY + layoutManager.location(forGlyphAt: 0).y
            let firstCharRange = layoutManager.characterRange(forGlyphRange: firstLineGlyphRange, actualGlyphRange: nil)
            let firstSub = (effectiveText as NSString).substring(with: firstCharRange)
            let firstCT = CTLineCreateWithAttributedString(NSAttributedString(string: firstSub.isEmpty ? "H中8" : firstSub, attributes: attrs))
            let firstInk = CTLineGetBoundsWithOptions(firstCT, [.useGlyphPathBounds])
            let ascAboveBaseline = max(refBounds.maxY, firstInk.maxY)
            inkMinY = firstBaselineY - ascAboveBaseline

            let lastGlyphIdx = numGlyphs - 1
            var lastLineGlyphRange = NSRange(location: 0, length: 0)
            let lastFrag = layoutManager.lineFragmentUsedRect(forGlyphAt: lastGlyphIdx, effectiveRange: &lastLineGlyphRange)
            let lastBaselineY = lastFrag.minY + layoutManager.location(forGlyphAt: lastGlyphIdx).y
            let lastCharRange = layoutManager.characterRange(forGlyphRange: lastLineGlyphRange, actualGlyphRange: nil)
            let lastSub = (effectiveText as NSString).substring(with: lastCharRange)
            let lastCT = CTLineCreateWithAttributedString(NSAttributedString(string: lastSub.isEmpty ? "H中8" : lastSub, attributes: attrs))
            let lastInk = CTLineGetBoundsWithOptions(lastCT, [.useGlyphPathBounds])
            let descBelowBaseline = min(refBounds.minY, lastInk.minY)
            inkMaxY = lastBaselineY - descBelowBaseline
        }

        let contentW = max(minimumTextWidth, ceil(used.width))
        let textDrawRect = CGRect(
            x: originPt.x,
            y: originPt.y,
            width: contentW + 4.0,
            height: max(ceil(used.height) + 2.0, inkMaxY + 2.0)
        )
        let pillRect = CGRect(
            x: originPt.x - metrics.padX,
            y: originPt.y + inkMinY - metrics.padY,
            width: contentW + metrics.padX * 2.0,
            height: max(clampedFont * 0.9, inkMaxY - inkMinY) + metrics.padY * 2.0
        )
        return (pillRect, textDrawRect)
    }

    public static func textBoundsPoints(
        text: String,
        origin: NormalizedPoint,
        fontSize: Double,
        isBold: Bool,
        hasPillBackground: Bool,
        imagePointSize: CGSize
    ) -> CGRect {
        let scaledFont = max(8.0, CGFloat(fontSize))
        let originPt = origin.cgPoint(in: imagePointSize)
        let maxTextWidth = max(imagePointSize.width - originPt.x - 4.0, scaledFont * 4.0, 120.0)
        let layout = textOpticalPillRect(
            text: text,
            originPt: originPt,
            fontSize: scaledFont,
            isBold: isBold,
            hasPillBackground: hasPillBackground,
            maxTextWidth: maxTextWidth,
            minimumTextWidth: scaledFont * 0.6
        )
        return layout.pillRect
    }

    // MARK: - Tapered Modern Arrow Geometry

    /// Constructs a CleanShot X / PixPin style tapered polygon arrow with a rounded tail cap,
    /// smoothly widening shaft, and swept-back barbed arrowhead wings.
    public static func taperedArrowPolygon(
        start p0: CGPoint,
        end p1: CGPoint,
        lineWidth: Double,
        unitScale: CGFloat = 1.0
    ) -> CGPath {
        let dx = p1.x - p0.x
        let dy = p1.y - p0.y
        let length = hypot(dx, dy)
        let path = CGMutablePath()
        guard length >= 1.2 else { return path }

        let strokeW = max(1.5 * unitScale, CGFloat(lineWidth) * unitScale)
        let angle = atan2(dy, dx)
        let ux = cos(angle)
        let uy = sin(angle)
        let nx = -uy
        let ny = ux

        let idealHeadLen = max(14.0 * unitScale, strokeW * 4.6)
        let headLength = min(length * 0.62, idealHeadLen)
        let wingHalfWidth = max(strokeW * 1.18, headLength * 0.50)
        let notchBack = headLength * 0.75
        let neckHalfWidth = min(wingHalfWidth * 0.40, max(strokeW * 0.48, headLength * 0.145))
        let tailHalfWidth = min(neckHalfWidth * 0.48, max(0.85 * unitScale, strokeW * 0.18))

        if length <= notchBack + tailHalfWidth * 1.6 {
            let baseCenter = CGPoint(x: p1.x - ux * length, y: p1.y - uy * length)
            let indentCenter = CGPoint(x: p1.x - ux * (length * 0.76), y: p1.y - uy * (length * 0.76))
            let shortHalfW = max(strokeW * 0.9, length * 0.50)
            path.move(to: p1)
            path.addLine(to: CGPoint(x: baseCenter.x + nx * shortHalfW, y: baseCenter.y + ny * shortHalfW))
            path.addLine(to: indentCenter)
            path.addLine(to: CGPoint(x: baseCenter.x - nx * shortHalfW, y: baseCenter.y - ny * shortHalfW))
            path.closeSubpath()
            return path
        }

        let tailCenter = CGPoint(x: p0.x + ux * tailHalfWidth, y: p0.y + uy * tailHalfWidth)
        let neckCenter = CGPoint(x: p1.x - ux * notchBack, y: p1.y - uy * notchBack)
        let wingBaseCenter = CGPoint(x: p1.x - ux * headLength, y: p1.y - uy * headLength)

        path.move(to: CGPoint(x: tailCenter.x - nx * tailHalfWidth, y: tailCenter.y - ny * tailHalfWidth))
        path.addLine(to: CGPoint(x: neckCenter.x - nx * neckHalfWidth, y: neckCenter.y - ny * neckHalfWidth))
        path.addLine(to: CGPoint(x: wingBaseCenter.x - nx * wingHalfWidth, y: wingBaseCenter.y - ny * wingHalfWidth))
        path.addLine(to: p1)
        path.addLine(to: CGPoint(x: wingBaseCenter.x + nx * wingHalfWidth, y: wingBaseCenter.y + ny * wingHalfWidth))
        path.addLine(to: CGPoint(x: neckCenter.x + nx * neckHalfWidth, y: neckCenter.y + ny * neckHalfWidth))
        path.addLine(to: CGPoint(x: tailCenter.x + nx * tailHalfWidth, y: tailCenter.y + ny * tailHalfWidth))
        path.addArc(
            center: tailCenter,
            radius: tailHalfWidth,
            startAngle: angle + .pi * 0.5,
            endAngle: angle + .pi * 1.5,
            clockwise: false
        )
        path.closeSubpath()
        return path
    }

    /// Constructs a swept-back barbed arrowhead polygon for polyline endpoints.
    public static func barbedArrowheadPolygon(
        from pPrev: CGPoint,
        to pTip: CGPoint,
        lineWidth: Double,
        unitScale: CGFloat = 1.0
    ) -> (headPath: CGPath, shaftEnd: CGPoint)? {
        let dx = pTip.x - pPrev.x
        let dy = pTip.y - pPrev.y
        let segLen = hypot(dx, dy)
        guard segLen > 2.0 else { return nil }

        let strokeW = max(1.5 * unitScale, CGFloat(lineWidth) * unitScale)
        let headLen = min(segLen * 0.68, max(12.5 * unitScale, strokeW * 4.2))
        let headHalfW = max(strokeW * 1.12, headLen * 0.50)
        let notchBack = headLen * 0.74

        let ux = dx / segLen
        let uy = dy / segLen
        let nx = -uy
        let ny = ux

        let baseCenter = CGPoint(x: pTip.x - ux * headLen, y: pTip.y - uy * headLen)
        let notchCenter = CGPoint(x: pTip.x - ux * notchBack, y: pTip.y - uy * notchBack)
        let shaftEnd = CGPoint(x: pTip.x - ux * (notchBack * 0.92), y: pTip.y - uy * (notchBack * 0.92))

        let head = CGMutablePath()
        head.move(to: pTip)
        head.addLine(to: CGPoint(x: baseCenter.x + nx * headHalfW, y: baseCenter.y + ny * headHalfW))
        head.addLine(to: notchCenter)
        head.addLine(to: CGPoint(x: baseCenter.x - nx * headHalfW, y: baseCenter.y - ny * headHalfW))
        head.closeSubpath()
        return (head, shaftEnd)
    }

    // MARK: - Shift-Constrain Helpers (Pixel / Point Space)

    /// Constrains a rectangle between `anchor` and `target` into a 1:1 square/circle in `imagePointSize` pixel aspect space,
    /// clamped cleanly inside `[0, 1] × [0, 1]` without squishing aspect ratio near canvas borders.
    public static func constrainedSquareRect(
        from anchor: NormalizedPoint,
        to target: NormalizedPoint,
        imagePointSize: CGSize
    ) -> NormalizedRect {
        let w = max(imagePointSize.width, 1.0)
        let h = max(imagePointSize.height, 1.0)
        let a = anchor.clamped().cgPoint(in: CGSize(width: w, height: h))
        let b = target.cgPoint(in: CGSize(width: w, height: h))

        let dx = b.x - a.x
        let dy = b.y - a.y
        let signX: CGFloat = dx < 0 ? -1.0 : 1.0
        let signY: CGFloat = dy < 0 ? -1.0 : 1.0

        let rawSide = max(abs(dx), abs(dy))
        let maxAvailX = signX > 0 ? (w - a.x) : a.x
        let maxAvailY = signY > 0 ? (h - a.y) : a.y
        let side = max(0.0, min(rawSide, maxAvailX, maxAvailY))

        let endPt = CGPoint(x: a.x + signX * side, y: a.y + signY * side)
        let anchorNorm = NormalizedPoint(cgPoint: a, in: CGSize(width: w, height: h))
        let endNorm = NormalizedPoint(cgPoint: endPt, in: CGSize(width: w, height: h))
        return NormalizedRect(from: anchorNorm, to: endNorm)
    }

    /// Snaps `target` relative to `anchor` onto crisp 45° increments (`0°, 45°, 90°, 135°, 180°, …`)
    /// measured in `imagePointSize` pixel aspect space and clamped along the ray inside `[0, 1] × [0, 1]`.
    public static func snapPointTo45Degrees(
        from anchor: NormalizedPoint,
        to target: NormalizedPoint,
        imagePointSize: CGSize
    ) -> NormalizedPoint {
        let w = max(imagePointSize.width, 1.0)
        let h = max(imagePointSize.height, 1.0)
        let size = CGSize(width: w, height: h)
        let a = anchor.clamped().cgPoint(in: size)
        let b = target.cgPoint(in: size)

        let dx = b.x - a.x
        let dy = b.y - a.y
        let dist = hypot(dx, dy)
        guard dist >= 0.001 else {
            return NormalizedPoint(cgPoint: a, in: size)
        }

        let step = CGFloat.pi / 4.0
        let octant = Int((atan2(dy, dx) / step).rounded())
        let diag = CGFloat(0.5).squareRoot()

        let ux: CGFloat
        let uy: CGFloat
        switch ((octant % 8) + 8) % 8 {
        case 0: ux = 1.0; uy = 0.0
        case 1: ux = diag; uy = diag
        case 2: ux = 0.0; uy = 1.0
        case 3: ux = -diag; uy = diag
        case 4: ux = -1.0; uy = 0.0
        case 5: ux = -diag; uy = -diag
        case 6: ux = 0.0; uy = -1.0
        default: ux = diag; uy = -diag
        }

        let maxDistX: CGFloat
        if ux > 1e-6 {
            maxDistX = (w - a.x) / ux
        } else if ux < -1e-6 {
            maxDistX = -a.x / ux
        } else {
            maxDistX = .greatestFiniteMagnitude
        }

        let maxDistY: CGFloat
        if uy > 1e-6 {
            maxDistY = (h - a.y) / uy
        } else if uy < -1e-6 {
            maxDistY = -a.y / uy
        } else {
            maxDistY = .greatestFiniteMagnitude
        }

        let clampedDist = max(0.0, min(dist, maxDistX, maxDistY))
        let snappedPt = CGPoint(x: a.x + ux * clampedDist, y: a.y + uy * clampedDist)
        return NormalizedPoint(cgPoint: snappedPt, in: size).clamped()
    }

    // MARK: - Bounding Box & Handles

    /// Tight geometric/visual bounding box in `imagePointSize` points used for Keynote / CleanShot X
    /// smart magnetic alignment guides (`minX/midX/maxX` and `minY/midY/maxY`), passing directly
    /// through shape/spotlight/mosaic corner handles, arrow/polyline endpoints, badge circles, and text pills.
    public static func alignmentBoundsPoints(_ item: AnnotationItem, imagePointSize: CGSize) -> CGRect {
        switch item.payload {
        case let .shape(_, rect, _, _, _, _),
             let .spotlight(_, rect, _, _, _),
             let .mosaicRect(rect, _, _, _):
            return rect.cgRect(in: imagePointSize)
        case let .arrow(start, end, _, _, _):
            return NormalizedRect(from: start, to: end).cgRect(in: imagePointSize)
        case let .polyline(points, _, _, _):
            return boundingRect(of: points, imagePointSize: imagePointSize, padding: 0)
        case let .stroke(points, _, _, lineWidth):
            return boundingRect(of: points, imagePointSize: imagePointSize, padding: CGFloat(lineWidth) * 0.5)
        case let .mosaicBrush(points, _, _, brushWidth):
            return boundingRect(of: points, imagePointSize: imagePointSize, padding: CGFloat(brushWidth) * 0.5)
        case .magnifier, .text, .serial:
            return itemBoundsPoints(item, imagePointSize: imagePointSize)
        }
    }

    /// Snaps `originalItem` translated by `proposedDelta` within `thresholdPoints` (default `4pt` in `imagePointSize`)
    /// against `otherItems`' `minX/midX/maxX` & `minY/midY/maxY` and the canvas center `(0.5, 0.5)`.
    public static func magneticSnap(
        moving originalItem: AnnotationItem,
        proposedDelta: NormalizedPoint,
        against otherItems: [AnnotationItem],
        imagePointSize: CGSize,
        thresholdPoints: CGFloat = 4.0,
        includeCanvasCenter: Bool = true,
        snapX: Bool = true,
        snapY: Bool = true
    ) -> MagneticSnapResult {
        let w = max(imagePointSize.width, 1.0)
        let h = max(imagePointSize.height, 1.0)
        let size = CGSize(width: w, height: h)
        let candidateItem = moving(originalItem, by: proposedDelta)
        guard thresholdPoints > 0, (snapX || snapY) else {
            return MagneticSnapResult(snappedItem: candidateItem, appliedDeltaNormalized: proposedDelta, guides: [])
        }

        let candBox = alignmentBoundsPoints(candidateItem, imagePointSize: size)
        guard !candBox.isNull else {
            return MagneticSnapResult(snappedItem: candidateItem, appliedDeltaNormalized: proposedDelta, guides: [])
        }

        struct AxisTarget {
            let pos: CGFloat
            let kind: AlignmentGuideAnchorKind
            let spanMin: CGFloat
            let spanMax: CGFloat
        }

        var xTargets: [AxisTarget] = []
        var yTargets: [AxisTarget] = []

        if includeCanvasCenter {
            xTargets.append(AxisTarget(pos: w * 0.5, kind: .canvasCenter, spanMin: 0, spanMax: h))
            yTargets.append(AxisTarget(pos: h * 0.5, kind: .canvasCenter, spanMin: 0, spanMax: w))
        }

        for other in otherItems where other.id != originalItem.id {
            let ob = alignmentBoundsPoints(other, imagePointSize: size)
            guard !ob.isNull else { continue }
            xTargets.append(AxisTarget(pos: ob.minX, kind: .itemEdge, spanMin: ob.minY, spanMax: ob.maxY))
            xTargets.append(AxisTarget(pos: ob.midX, kind: .itemCenter, spanMin: ob.minY, spanMax: ob.maxY))
            xTargets.append(AxisTarget(pos: ob.maxX, kind: .itemEdge, spanMin: ob.minY, spanMax: ob.maxY))

            yTargets.append(AxisTarget(pos: ob.minY, kind: .itemEdge, spanMin: ob.minX, spanMax: ob.maxX))
            yTargets.append(AxisTarget(pos: ob.midY, kind: .itemCenter, spanMin: ob.minX, spanMax: ob.maxX))
            yTargets.append(AxisTarget(pos: ob.maxY, kind: .itemEdge, spanMin: ob.minX, spanMax: ob.maxX))
        }

        struct BestMatch {
            let adjust: CGFloat
            let absDist: CGFloat
            let target: AxisTarget
            let anchorIndex: Int // 0 = min, 1 = mid, 2 = max
            let priority: Int    // higher wins on exact (< 0.001pt) tie
        }

        func findBestMatch(anchors: [CGFloat], targets: [AxisTarget]) -> BestMatch? {
            var best: BestMatch?
            for (anchorIdx, anchorVal) in anchors.enumerated() {
                let isCenterAnchor = (anchorIdx == 1)
                for target in targets {
                    // Canvas center (0.5, 0.5) aligns item centers cleanly without triple-snapping outer edges across screen middle
                    if target.kind == .canvasCenter && !isCenterAnchor {
                        continue
                    }
                    let adjust = target.pos - anchorVal
                    let dist = abs(adjust)
                    guard dist <= thresholdPoints + 1e-6 else { continue }
                    let prio: Int
                    if isCenterAnchor && target.kind == .canvasCenter {
                        prio = 4
                    } else if isCenterAnchor && target.kind == .itemCenter {
                        prio = 3
                    } else if target.kind == .canvasCenter || target.kind == .itemCenter {
                        prio = 2
                    } else {
                        prio = 1
                    }

                    if let cur = best {
                        if dist < cur.absDist - 0.001 || (abs(dist - cur.absDist) <= 0.001 && prio > cur.priority) {
                            best = BestMatch(adjust: adjust, absDist: dist, target: target, anchorIndex: anchorIdx, priority: prio)
                        }
                    } else {
                        best = BestMatch(adjust: adjust, absDist: dist, target: target, anchorIndex: anchorIdx, priority: prio)
                    }
                }
            }
            return best
        }

        let matchX = snapX ? findBestMatch(anchors: [candBox.minX, candBox.midX, candBox.maxX], targets: xTargets) : nil
        let matchY = snapY ? findBestMatch(anchors: [candBox.minY, candBox.midY, candBox.maxY], targets: yTargets) : nil

        let finalDX = proposedDelta.x + Double((matchX?.adjust ?? 0) / w)
        let finalDY = proposedDelta.y + Double((matchY?.adjust ?? 0) / h)
        let finalDelta = NormalizedPoint(x: finalDX, y: finalDY)
        let snappedItem = moving(originalItem, by: finalDelta)
        let finalBox = alignmentBoundsPoints(snappedItem, imagePointSize: size)

        var guides: [MagneticAlignmentGuide] = []

        if let mx = matchX {
            let finalAnchorsX = [finalBox.minX, finalBox.midX, finalBox.maxX]
            if abs(finalAnchorsX[mx.anchorIndex] - mx.target.pos) <= 0.5 {
                let spanStart = mx.target.kind == .canvasCenter
                    ? 0.0
                    : max(0.0, Double(min(finalBox.minY, mx.target.spanMin) / h))
                let spanEnd = mx.target.kind == .canvasCenter
                    ? 1.0
                    : min(1.0, Double(max(finalBox.maxY, mx.target.spanMax) / h))
                guides.append(MagneticAlignmentGuide(
                    axis: .vertical,
                    normalizedPosition: min(max(Double(mx.target.pos / w), 0.0), 1.0),
                    normalizedSpanStart: spanStart,
                    normalizedSpanEnd: spanEnd,
                    kind: mx.target.kind
                ))
            }
        }

        if let my = matchY {
            let finalAnchorsY = [finalBox.minY, finalBox.midY, finalBox.maxY]
            if abs(finalAnchorsY[my.anchorIndex] - my.target.pos) <= 0.5 {
                let spanStart = my.target.kind == .canvasCenter
                    ? 0.0
                    : max(0.0, Double(min(finalBox.minX, my.target.spanMin) / w))
                let spanEnd = my.target.kind == .canvasCenter
                    ? 1.0
                    : min(1.0, Double(max(finalBox.maxX, my.target.spanMax) / w))
                guides.append(MagneticAlignmentGuide(
                    axis: .horizontal,
                    normalizedPosition: min(max(Double(my.target.pos / h), 0.0), 1.0),
                    normalizedSpanStart: spanStart,
                    normalizedSpanEnd: spanEnd,
                    kind: my.target.kind
                ))
            }
        }

        return MagneticSnapResult(
            snappedItem: snappedItem,
            appliedDeltaNormalized: finalDelta,
            guides: guides
        )
    }

    public static func itemBoundsPoints(_ item: AnnotationItem, imagePointSize: CGSize) -> CGRect {
        let minDim = min(imagePointSize.width, imagePointSize.height)
        switch item.payload {
        case let .shape(_, rect, _, lineWidth, _, _):
            return rect.cgRect(in: imagePointSize).insetBy(dx: -CGFloat(lineWidth) * 0.5, dy: -CGFloat(lineWidth) * 0.5)
        case let .spotlight(_, rect, _, _, _):
            return rect.cgRect(in: imagePointSize)
        case let .arrow(start, end, _, lineWidth, hasHead):
            if hasHead {
                let poly = taperedArrowPolygon(
                    start: start.cgPoint(in: imagePointSize),
                    end: end.cgPoint(in: imagePointSize),
                    lineWidth: lineWidth,
                    unitScale: 1.0
                )
                let box = poly.boundingBoxOfPath
                if !box.isNull && !box.isEmpty {
                    return box.insetBy(dx: -4.0, dy: -4.0)
                }
            }
            let r = NormalizedRect(from: start, to: end).cgRect(in: imagePointSize)
            let pad = max(8.0, CGFloat(lineWidth) * 2.5)
            return r.insetBy(dx: -pad, dy: -pad)
        case let .polyline(points, _, lineWidth, _):
            return boundingRect(of: points, imagePointSize: imagePointSize, padding: max(8.0, CGFloat(lineWidth) * 2.0))
        case let .stroke(points, _, _, lineWidth):
            return boundingRect(of: points, imagePointSize: imagePointSize, padding: max(6.0, CGFloat(lineWidth) * 0.6))
        case let .magnifier(srcCenter, srcRatio, lensCenter, lensRatio, _, _, borderColor: _, borderWidth):
            let sr = CGFloat(srcRatio) * minDim
            let lr = CGFloat(lensRatio) * minDim + CGFloat(borderWidth)
            let sc = srcCenter.cgPoint(in: imagePointSize)
            let lc = lensCenter.cgPoint(in: imagePointSize)
            let sRect = CGRect(x: sc.x - sr, y: sc.y - sr, width: sr * 2, height: sr * 2)
            let lRect = CGRect(x: lc.x - lr, y: lc.y - lr, width: lr * 2, height: lr * 2)
            return sRect.union(lRect)
        case let .text(origin, text, fontSize, isBold, _, hasPill):
            return textBoundsPoints(
                text: text,
                origin: origin,
                fontSize: fontSize,
                isBold: isBold,
                hasPillBackground: hasPill,
                imagePointSize: imagePointSize
            )
        case let .serial(center, _, radiusPoints, _, _):
            let c = center.cgPoint(in: imagePointSize)
            let r = CGFloat(radiusPoints)
            return CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)
        case let .mosaicRect(rect, _, _, _):
            return rect.cgRect(in: imagePointSize)
        case let .mosaicBrush(points, _, _, brushWidth):
            return boundingRect(of: points, imagePointSize: imagePointSize, padding: CGFloat(brushWidth) * 0.5)
        }
    }

    public static func handles(for item: AnnotationItem, imagePointSize: CGSize) -> [(AnnotationHandleKind, CGPoint)] {
        let minDim = min(imagePointSize.width, imagePointSize.height)
        switch item.payload {
        case let .shape(_, rect, _, _, _, _),
             let .spotlight(_, rect, _, _, _),
             let .mosaicRect(rect, _, _, _):
            let r = rect.cgRect(in: imagePointSize)
            return [
                (.topLeft, CGPoint(x: r.minX, y: r.minY)),
                (.topRight, CGPoint(x: r.maxX, y: r.minY)),
                (.bottomLeft, CGPoint(x: r.minX, y: r.maxY)),
                (.bottomRight, CGPoint(x: r.maxX, y: r.maxY))
            ]
        case let .arrow(start, end, _, _, _):
            return [
                (.start, start.cgPoint(in: imagePointSize)),
                (.end, end.cgPoint(in: imagePointSize))
            ]
        case let .polyline(points, _, _, _):
            return points.enumerated().map { (.vertex($0.offset), $0.element.cgPoint(in: imagePointSize)) }
        case let .magnifier(srcCenter, srcRatio, lensCenter, lensRatio, _, _, _, _):
            let sc = srcCenter.cgPoint(in: imagePointSize)
            let sr = CGFloat(srcRatio) * minDim
            let lc = lensCenter.cgPoint(in: imagePointSize)
            let lr = CGFloat(lensRatio) * minDim
            return [
                (.magnifierSource, sc),
                (.magnifierSourceRadius, CGPoint(x: sc.x + sr, y: sc.y)),
                (.magnifierLens, lc),
                (.magnifierLensRadius, CGPoint(x: lc.x + lr, y: lc.y))
            ]
        case .serial:
            let r = itemBoundsPoints(item, imagePointSize: imagePointSize)
            return [(.bottomRight, CGPoint(x: r.maxX, y: r.maxY))]
        case .text, .stroke, .mosaicBrush:
            return []
        }
    }

    public static func hitTestHandle(
        item: AnnotationItem,
        at pointInImagePoints: CGPoint,
        imagePointSize: CGSize,
        tolerance: CGFloat = 9.0
    ) -> AnnotationHandleKind {
        for (kind, pos) in handles(for: item, imagePointSize: imagePointSize) {
            if hypot(pointInImagePoints.x - pos.x, pointInImagePoints.y - pos.y) <= tolerance {
                return kind
            }
        }
        return .none
    }

    // MARK: - Item Hit Testing

    public static func hitTestItemIndex(
        in items: [AnnotationItem],
        at pointInImagePoints: CGPoint,
        imagePointSize: CGSize,
        tolerance: CGFloat = 8.0
    ) -> Int? {
        let minDim = min(imagePointSize.width, imagePointSize.height)
        // Reverse order: top-most drawn item wins.
        for idx in items.indices.reversed() {
            let item = items[idx]
            switch item.payload {
            case let .shape(kind, rect, _, lineWidth, isFilled, _):
                let r = rect.cgRect(in: imagePointSize)
                let tol = max(tolerance, CGFloat(lineWidth) * 0.5 + 3.0)
                if kind == .ellipse {
                    let rx = max(r.width * 0.5, 1.0)
                    let ry = max(r.height * 0.5, 1.0)
                    let cx = r.midX
                    let cy = r.midY
                    let dx = (pointInImagePoints.x - cx) / rx
                    let dy = (pointInImagePoints.y - cy) / ry
                    let normDist = sqrt(dx * dx + dy * dy)
                    if isFilled {
                        if normDist <= 1.0 + Double(tol / max(min(rx, ry), 1.0)) { return idx }
                    } else {
                        let outer = 1.0 + tol / max(min(rx, ry), 1.0)
                        let inner = max(0.0, 1.0 - tol / max(min(rx, ry), 1.0))
                        if normDist >= inner && normDist <= outer { return idx }
                    }
                } else {
                    if isFilled {
                        if r.insetBy(dx: -tol, dy: -tol).contains(pointInImagePoints) { return idx }
                    } else {
                        let outer = r.insetBy(dx: -tol, dy: -tol)
                        let inner = r.insetBy(dx: tol, dy: tol)
                        if outer.contains(pointInImagePoints) && (inner.isEmpty || !inner.contains(pointInImagePoints)) {
                            return idx
                        }
                    }
                }
            case let .spotlight(_, rect, _, _, _):
                if rect.cgRect(in: imagePointSize).insetBy(dx: -4, dy: -4).contains(pointInImagePoints) {
                    return idx
                }
            case let .mosaicRect(rect, _, _, _):
                if rect.cgRect(in: imagePointSize).insetBy(dx: -2, dy: -2).contains(pointInImagePoints) {
                    return idx
                }
            case let .arrow(start, end, _, lineWidth, hasHead):
                let p0 = start.cgPoint(in: imagePointSize)
                let p1 = end.cgPoint(in: imagePointSize)
                if hasHead {
                    let poly = taperedArrowPolygon(start: p0, end: p1, lineWidth: lineWidth, unitScale: 1.0)
                    if poly.contains(pointInImagePoints) {
                        return idx
                    }
                    let halo = poly.copy(
                        strokingWithWidth: max(4.0, tolerance),
                        lineCap: .round,
                        lineJoin: .round,
                        miterLimit: 2.0
                    )
                    if halo.contains(pointInImagePoints) {
                        return idx
                    }
                }
                let dist = distanceFromPoint(pointInImagePoints, toSegmentFrom: p0, to: p1)
                if dist <= max(tolerance, CGFloat(lineWidth) * 1.3 + 4.0) { return idx }
            case let .polyline(points, _, lineWidth, hasHead):
                let tol = max(tolerance, CGFloat(lineWidth) * 0.9 + 4.0)
                if hasHead && points.count >= 2 {
                    let pPrev = points[points.count - 2].cgPoint(in: imagePointSize)
                    let pLast = points[points.count - 1].cgPoint(in: imagePointSize)
                    if let head = barbedArrowheadPolygon(from: pPrev, to: pLast, lineWidth: lineWidth, unitScale: 1.0)?.headPath,
                       head.contains(pointInImagePoints) {
                        return idx
                    }
                }
                if hitsPolyline(points, at: pointInImagePoints, imagePointSize: imagePointSize, tolerance: tol) {
                    return idx
                }
            case let .stroke(points, _, _, lineWidth):
                let tol = max(tolerance, CGFloat(lineWidth) * 0.6 + 3.0)
                if hitsPolyline(points, at: pointInImagePoints, imagePointSize: imagePointSize, tolerance: tol) {
                    return idx
                }
            case let .mosaicBrush(points, _, _, brushWidth):
                let tol = max(tolerance, CGFloat(brushWidth) * 0.55)
                if hitsPolyline(points, at: pointInImagePoints, imagePointSize: imagePointSize, tolerance: tol) {
                    return idx
                }
            case let .magnifier(srcCenter, srcRatio, lensCenter, lensRatio, _, _, _, borderWidth):
                let sc = srcCenter.cgPoint(in: imagePointSize)
                let sr = CGFloat(srcRatio) * minDim
                let lc = lensCenter.cgPoint(in: imagePointSize)
                let lr = CGFloat(lensRatio) * minDim + CGFloat(borderWidth)
                if hypot(pointInImagePoints.x - lc.x, pointInImagePoints.y - lc.y) <= lr + 4.0 ||
                    hypot(pointInImagePoints.x - sc.x, pointInImagePoints.y - sc.y) <= sr + 4.0 {
                    return idx
                }
            case .text:
                if itemBoundsPoints(item, imagePointSize: imagePointSize).insetBy(dx: -4, dy: -4).contains(pointInImagePoints) {
                    return idx
                }
            case let .serial(center, _, radiusPoints, _, _):
                let c = center.cgPoint(in: imagePointSize)
                if hypot(pointInImagePoints.x - c.x, pointInImagePoints.y - c.y) <= CGFloat(radiusPoints) + 5.0 {
                    return idx
                }
            }
        }
        return nil
    }

    // MARK: - Item Mutations

    public static func moving(_ item: AnnotationItem, by deltaNormalized: NormalizedPoint) -> AnnotationItem {
        let dx = deltaNormalized.x
        let dy = deltaNormalized.y
        var copy = item
        switch item.payload {
        case let .shape(kind, rect, color, lineWidth, isFilled, isRounded):
            copy.payload = .shape(kind: kind, rect: rect.offsetBy(dx: dx, dy: dy), color: color, lineWidth: lineWidth, isFilled: isFilled, isRounded: isRounded)
        case let .spotlight(mode, rect, color, opacity, isRounded):
            copy.payload = .spotlight(mode: mode, rect: rect.offsetBy(dx: dx, dy: dy), color: color, opacity: opacity, isRounded: isRounded)
        case let .arrow(start, end, color, lineWidth, hasHead):
            copy.payload = .arrow(start: start.offsetBy(dx: dx, dy: dy), end: end.offsetBy(dx: dx, dy: dy), color: color, lineWidth: lineWidth, hasArrowhead: hasHead)
        case let .polyline(points, color, lineWidth, hasHead):
            copy.payload = .polyline(points: points.map { $0.offsetBy(dx: dx, dy: dy) }, color: color, lineWidth: lineWidth, hasArrowhead: hasHead)
        case let .stroke(points, isMarker, color, lineWidth):
            copy.payload = .stroke(points: points.map { $0.offsetBy(dx: dx, dy: dy) }, isMarker: isMarker, color: color, lineWidth: lineWidth)
        case let .magnifier(src, srcR, lens, lensR, zoom, shape, borderColor, borderWidth):
            copy.payload = .magnifier(
                sourceCenter: src.offsetBy(dx: dx, dy: dy).clamped(),
                sourceRadiusRatio: srcR,
                lensCenter: lens.offsetBy(dx: dx, dy: dy).clamped(),
                lensRadiusRatio: lensR,
                zoom: zoom,
                shape: shape,
                borderColor: borderColor,
                borderWidth: borderWidth
            )
        case let .text(origin, text, fontSize, isBold, color, hasPill):
            copy.payload = .text(origin: origin.offsetBy(dx: dx, dy: dy), text: text, fontSize: fontSize, isBold: isBold, color: color, hasPillBackground: hasPill)
        case let .serial(center, number, radius, color, isFilled):
            copy.payload = .serial(center: center.offsetBy(dx: dx, dy: dy).clamped(), number: number, radiusPoints: radius, color: color, isFilled: isFilled)
        case let .mosaicRect(rect, mode, strength, autoID):
            copy.payload = .mosaicRect(rect: rect.offsetBy(dx: dx, dy: dy), mode: mode, strength: strength, autoRedactionID: autoID)
        case let .mosaicBrush(points, mode, strength, width):
            copy.payload = .mosaicBrush(points: points.map { $0.offsetBy(dx: dx, dy: dy) }, mode: mode, strength: strength, brushWidth: width)
        }
        return copy
    }

    /// Nudges `item` by exact native base-image pixel deltas (`dxPixels`, `dyPixels` in top-left origin space,
    /// converted cleanly via `imagePointSize` & `dpiScale`) and clamps translation inside `[0, 1] × [0, 1]`
    /// without distorting item dimensions or segment angles at canvas borders.
    public static func nudging(
        _ item: AnnotationItem,
        dxPixels: CGFloat,
        dyPixels: CGFloat,
        imagePointSize: CGSize,
        dpiScale: CGFloat
    ) -> AnnotationItem {
        let scale = max(dpiScale, 1.0)
        let pixelWidth = max(Double(imagePointSize.width * scale), 1.0)
        let pixelHeight = max(Double(imagePointSize.height * scale), 1.0)
        let rawDX = Double(dxPixels) / pixelWidth
        let rawDY = Double(dyPixels) / pixelHeight

        let ext = normalizedItemExtents(item, imagePointSize: imagePointSize)
        let clampedDX: Double
        if ext.maxX - ext.minX <= 1.0 {
            clampedDX = min(max(rawDX, -ext.minX), 1.0 - ext.maxX)
        } else {
            clampedDX = rawDX
        }

        let clampedDY: Double
        if ext.maxY - ext.minY <= 1.0 {
            clampedDY = min(max(rawDY, -ext.minY), 1.0 - ext.maxY)
        } else {
            clampedDY = rawDY
        }

        guard abs(clampedDX) > 1e-12 || abs(clampedDY) > 1e-12 else {
            return item
        }
        return moving(item, by: NormalizedPoint(x: clampedDX, y: clampedDY))
    }

    private static func normalizedItemExtents(
        _ item: AnnotationItem,
        imagePointSize: CGSize
    ) -> (minX: Double, maxX: Double, minY: Double, maxY: Double) {
        let w = max(Double(imagePointSize.width), 1.0)
        let h = max(Double(imagePointSize.height), 1.0)
        switch item.payload {
        case let .shape(_, rect, _, _, _, _),
             let .spotlight(_, rect, _, _, _),
             let .mosaicRect(rect, _, _, _):
            let s = rect.standardized
            return (s.minX, s.maxX, s.minY, s.maxY)
        case let .arrow(start, end, _, _, _):
            return (min(start.x, end.x), max(start.x, end.x), min(start.y, end.y), max(start.y, end.y))
        case let .polyline(points, _, _, _),
             let .stroke(points, _, _, _),
             let .mosaicBrush(points, _, _, _):
            guard let first = points.first else { return (0, 0, 0, 0) }
            var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
            for p in points.dropFirst() {
                minX = min(minX, p.x); maxX = max(maxX, p.x)
                minY = min(minY, p.y); maxY = max(maxY, p.y)
            }
            return (minX, maxX, minY, maxY)
        case let .magnifier(src, _, lens, _, _, _, _, _):
            return (min(src.x, lens.x), max(src.x, lens.x), min(src.y, lens.y), max(src.y, lens.y))
        case let .serial(center, _, radiusPoints, _, _):
            let rx = min(radiusPoints / w, 0.49)
            let ry = min(radiusPoints / h, 0.49)
            return (center.x - rx, center.x + rx, center.y - ry, center.y + ry)
        case .text:
            let b = itemBoundsPoints(item, imagePointSize: imagePointSize)
            let minX = Double(b.minX) / w
            let maxX = Double(b.maxX) / w
            let minY = Double(b.minY) / h
            let maxY = Double(b.maxY) / h
            return (minX, maxX, minY, maxY)
        }
    }

    /// Creates a fresh-UUID duplicate of `item` shifted by a clean pixel offset (`offsetPoints`, default `16pt`)
    /// while reversing direction near right/bottom canvas edges so repeated `⌘D` duplicates stay visible in-bounds.
    public static func duplicating(
        _ item: AnnotationItem,
        imagePointSize: CGSize,
        offsetPoints: CGFloat = 16.0
    ) -> AnnotationItem {
        let w = max(imagePointSize.width, 1.0)
        let h = max(imagePointSize.height, 1.0)
        let bounds = itemBoundsPoints(item, imagePointSize: CGSize(width: w, height: h))

        let rawStepX = min(Double(offsetPoints / w), 0.12)
        let rawStepY = min(Double(offsetPoints / h), 0.12)
        let dx = (bounds.maxX + offsetPoints > w - 4.0 && bounds.minX - offsetPoints >= 2.0) ? -rawStepX : rawStepX
        let dy = (bounds.maxY + offsetPoints > h - 4.0 && bounds.minY - offsetPoints >= 2.0) ? -rawStepY : rawStepY

        var duplicated = moving(item, by: NormalizedPoint(x: dx, y: dy))
        duplicated.id = UUID()
        if case let .mosaicRect(rect, mode, strength, _) = duplicated.payload {
            duplicated.payload = .mosaicRect(rect: rect.clampedToUnit(), mode: mode, strength: strength, autoRedactionID: nil)
        }
        return duplicated
    }

    public static func resizing(
        _ item: AnnotationItem,
        handle: AnnotationHandleKind,
        to targetNormalized: NormalizedPoint,
        imagePointSize: CGSize,
        constrainAspect: Bool = false
    ) -> AnnotationItem {
        let clamped = targetNormalized.clamped()
        let effectiveTarget = constrainAspect ? targetNormalized : clamped
        var copy = item
        let minDim = max(min(Double(imagePointSize.width), Double(imagePointSize.height)), 1.0)

        switch item.payload {
        case let .shape(kind, rect, color, lineWidth, isFilled, isRounded):
            let updated = resizedRect(rect, handle: handle, to: effectiveTarget, imagePointSize: imagePointSize, constrainAspect: constrainAspect)
            copy.payload = .shape(kind: kind, rect: updated, color: color, lineWidth: lineWidth, isFilled: isFilled, isRounded: isRounded)
        case let .spotlight(mode, rect, color, opacity, isRounded):
            let updated = resizedRect(rect, handle: handle, to: effectiveTarget, imagePointSize: imagePointSize, constrainAspect: constrainAspect)
            copy.payload = .spotlight(mode: mode, rect: updated, color: color, opacity: opacity, isRounded: isRounded)
        case let .mosaicRect(rect, mode, strength, autoID):
            let updated = resizedRect(rect, handle: handle, to: effectiveTarget, imagePointSize: imagePointSize, constrainAspect: constrainAspect)
            copy.payload = .mosaicRect(rect: updated, mode: mode, strength: strength, autoRedactionID: autoID)
        case let .arrow(start, end, color, lineWidth, hasHead):
            if handle == .start {
                let pt = constrainAspect
                    ? snapPointTo45Degrees(from: end, to: targetNormalized, imagePointSize: imagePointSize)
                    : clamped
                copy.payload = .arrow(start: pt, end: end, color: color, lineWidth: lineWidth, hasArrowhead: hasHead)
            } else if handle == .end {
                let pt = constrainAspect
                    ? snapPointTo45Degrees(from: start, to: targetNormalized, imagePointSize: imagePointSize)
                    : clamped
                copy.payload = .arrow(start: start, end: pt, color: color, lineWidth: lineWidth, hasArrowhead: hasHead)
            }
        case let .polyline(points, color, lineWidth, hasHead):
            if case let .vertex(index) = handle, points.indices.contains(index) {
                var pts = points
                if constrainAspect, points.count >= 2 {
                    let refIndex = index > 0 ? (index - 1) : 1
                    pts[index] = snapPointTo45Degrees(from: points[refIndex], to: targetNormalized, imagePointSize: imagePointSize)
                } else {
                    pts[index] = clamped
                }
                copy.payload = .polyline(points: pts, color: color, lineWidth: lineWidth, hasArrowhead: hasHead)
            }
        case let .magnifier(src, srcR, lens, lensR, zoom, shape, borderColor, borderWidth):
            let tPt = clamped.cgPoint(in: imagePointSize)
            switch handle {
            case .magnifierSource:
                copy.payload = .magnifier(sourceCenter: clamped, sourceRadiusRatio: srcR, lensCenter: lens, lensRadiusRatio: lensR, zoom: zoom, shape: shape, borderColor: borderColor, borderWidth: borderWidth)
            case .magnifierLens:
                copy.payload = .magnifier(sourceCenter: src, sourceRadiusRatio: srcR, lensCenter: clamped, lensRadiusRatio: lensR, zoom: zoom, shape: shape, borderColor: borderColor, borderWidth: borderWidth)
            case .magnifierSourceRadius:
                let sc = src.cgPoint(in: imagePointSize)
                let dist = max(12.0, Double(hypot(tPt.x - sc.x, tPt.y - sc.y)))
                let newSrcR = min(max(dist / minDim, 0.025), 0.35)
                let newLensR = min(max(newSrcR * zoom, 0.05), 0.45)
                copy.payload = .magnifier(sourceCenter: src, sourceRadiusRatio: newSrcR, lensCenter: lens, lensRadiusRatio: newLensR, zoom: zoom, shape: shape, borderColor: borderColor, borderWidth: borderWidth)
            case .magnifierLensRadius:
                let lc = lens.cgPoint(in: imagePointSize)
                let dist = max(24.0, Double(hypot(tPt.x - lc.x, tPt.y - lc.y)))
                let newLensR = min(max(dist / minDim, 0.05), 0.45)
                let newSrcR = min(max(newLensR / max(zoom, 1.1), 0.02), 0.35)
                copy.payload = .magnifier(sourceCenter: src, sourceRadiusRatio: newSrcR, lensCenter: lens, lensRadiusRatio: newLensR, zoom: zoom, shape: shape, borderColor: borderColor, borderWidth: borderWidth)
            default:
                break
            }
        case let .serial(center, number, _, color, isFilled):
            let cPt = center.cgPoint(in: imagePointSize)
            let tPt = clamped.cgPoint(in: imagePointSize)
            let newR = min(max(Double(hypot(tPt.x - cPt.x, tPt.y - cPt.y)) / sqrt(2.0), 8.0), 48.0)
            copy.payload = .serial(center: center, number: number, radiusPoints: newR, color: color, isFilled: isFilled)
        case .text, .stroke, .mosaicBrush:
            break
        }
        return copy
    }

    public static func recolored(_ item: AnnotationItem, color: AnnotationColor) -> AnnotationItem {
        var copy = item
        switch item.payload {
        case let .shape(kind, rect, _, lineWidth, isFilled, isRounded):
            copy.payload = .shape(kind: kind, rect: rect, color: color, lineWidth: lineWidth, isFilled: isFilled, isRounded: isRounded)
        case let .spotlight(mode, rect, _, opacity, isRounded):
            copy.payload = .spotlight(mode: mode, rect: rect, color: color, opacity: opacity, isRounded: isRounded)
        case let .arrow(start, end, _, lineWidth, hasHead):
            copy.payload = .arrow(start: start, end: end, color: color, lineWidth: lineWidth, hasArrowhead: hasHead)
        case let .polyline(points, _, lineWidth, hasHead):
            copy.payload = .polyline(points: points, color: color, lineWidth: lineWidth, hasArrowhead: hasHead)
        case let .stroke(points, isMarker, _, lineWidth):
            copy.payload = .stroke(points: points, isMarker: isMarker, color: color, lineWidth: lineWidth)
        case let .magnifier(src, srcR, lens, lensR, zoom, shape, _, borderWidth):
            copy.payload = .magnifier(sourceCenter: src, sourceRadiusRatio: srcR, lensCenter: lens, lensRadiusRatio: lensR, zoom: zoom, shape: shape, borderColor: color, borderWidth: borderWidth)
        case let .text(origin, text, fontSize, isBold, _, hasPill):
            copy.payload = .text(origin: origin, text: text, fontSize: fontSize, isBold: isBold, color: color, hasPillBackground: hasPill)
        case let .serial(center, number, radius, _, isFilled):
            copy.payload = .serial(center: center, number: number, radiusPoints: radius, color: color, isFilled: isFilled)
        case .mosaicRect, .mosaicBrush:
            break
        }
        return copy
    }

    public static func updatingLineWidth(_ item: AnnotationItem, width: Double) -> AnnotationItem {
        var copy = item
        switch item.payload {
        case let .shape(kind, rect, color, _, isFilled, isRounded):
            copy.payload = .shape(kind: kind, rect: rect, color: color, lineWidth: width, isFilled: isFilled, isRounded: isRounded)
        case let .arrow(start, end, color, _, hasHead):
            copy.payload = .arrow(start: start, end: end, color: color, lineWidth: width, hasArrowhead: hasHead)
        case let .polyline(points, color, _, hasHead):
            copy.payload = .polyline(points: points, color: color, lineWidth: width, hasArrowhead: hasHead)
        case let .stroke(points, isMarker, color, _):
            copy.payload = .stroke(points: points, isMarker: isMarker, color: color, lineWidth: width)
        case let .magnifier(src, srcR, lens, lensR, zoom, shape, borderColor, _):
            copy.payload = .magnifier(sourceCenter: src, sourceRadiusRatio: srcR, lensCenter: lens, lensRadiusRatio: lensR, zoom: zoom, shape: shape, borderColor: borderColor, borderWidth: width)
        case let .mosaicBrush(points, mode, strength, _):
            copy.payload = .mosaicBrush(points: points, mode: mode, strength: strength, brushWidth: width)
        default:
            break
        }
        return copy
    }

    // MARK: - Math Helpers

    /// Computes the exact area fraction (`0.0 ... 1.0`) of `target` covered by the 2D union of `coveringRects`.
    /// Used by idempotent Auto-Mosaic (`>= 0.85` threshold) so manual or existing `.mosaicRect` items
    /// never double-stack blur/pixelation layers on repeated `"全部打码"` clicks.
    public static func rectCoverageRatio(
        of target: NormalizedRect,
        by coveringRects: [NormalizedRect]
    ) -> Double {
        let t = target.standardized
        let targetArea = t.width * t.height
        guard targetArea > 1e-12 else { return 1.0 }

        var clipped: [(x0: Double, x1: Double, y0: Double, y1: Double)] = []
        clipped.reserveCapacity(coveringRects.count)
        for rect in coveringRects {
            let s = rect.standardized
            let x0 = max(t.minX, s.minX)
            let x1 = min(t.maxX, s.maxX)
            let y0 = max(t.minY, s.minY)
            let y1 = min(t.maxY, s.maxY)
            if x1 > x0 + 1e-12 && y1 > y0 + 1e-12 {
                clipped.append((x0, x1, y0, y1))
            }
        }
        guard !clipped.isEmpty else { return 0.0 }
        if clipped.count == 1 {
            let only = clipped[0]
            return min(1.0, max(0.0, ((only.x1 - only.x0) * (only.y1 - only.y0)) / targetArea))
        }

        var xs: [Double] = []
        xs.reserveCapacity(clipped.count * 2)
        for c in clipped {
            xs.append(c.x0)
            xs.append(c.x1)
        }
        xs.sort()

        var unionArea = 0.0
        for i in 0..<(xs.count - 1) {
            let xa = xs[i]
            let xb = xs[i + 1]
            let dx = xb - xa
            guard dx > 1e-12 else { continue }
            let xMid = (xa + xb) * 0.5

            var ySegs: [(Double, Double)] = []
            for c in clipped where c.x0 <= xMid && c.x1 >= xMid {
                ySegs.append((c.y0, c.y1))
            }
            guard !ySegs.isEmpty else { continue }
            ySegs.sort { $0.0 < $1.0 }

            var curStart = ySegs[0].0
            var curEnd = ySegs[0].1
            var yLen = 0.0
            for seg in ySegs.dropFirst() {
                if seg.0 <= curEnd + 1e-12 {
                    curEnd = max(curEnd, seg.1)
                } else {
                    yLen += max(0.0, curEnd - curStart)
                    curStart = seg.0
                    curEnd = seg.1
                }
            }
            yLen += max(0.0, curEnd - curStart)
            unionArea += dx * yLen
        }

        return min(1.0, max(0.0, unionArea / targetArea))
    }

    private static func resizedRect(
        _ rect: NormalizedRect,
        handle: AnnotationHandleKind,
        to target: NormalizedPoint,
        imagePointSize: CGSize,
        constrainAspect: Bool
    ) -> NormalizedRect {
        let s = rect.standardized
        if constrainAspect {
            let anchor: NormalizedPoint?
            switch handle {
            case .topLeft: anchor = NormalizedPoint(x: s.x + s.width, y: s.y + s.height)
            case .topRight: anchor = NormalizedPoint(x: s.x, y: s.y + s.height)
            case .bottomLeft: anchor = NormalizedPoint(x: s.x + s.width, y: s.y)
            case .bottomRight: anchor = NormalizedPoint(x: s.x, y: s.y)
            default: anchor = nil
            }
            if let anchor {
                return constrainedSquareRect(from: anchor, to: target, imagePointSize: imagePointSize)
            }
        }

        var minX = s.x
        var maxX = s.x + s.width
        var minY = s.y
        var maxY = s.y + s.height
        switch handle {
        case .topLeft: minX = target.x; minY = target.y
        case .topRight: maxX = target.x; minY = target.y
        case .bottomLeft: minX = target.x; maxY = target.y
        case .bottomRight: maxX = target.x; maxY = target.y
        default: break
        }
        return NormalizedRect(
            x: min(minX, maxX),
            y: min(minY, maxY),
            width: abs(maxX - minX),
            height: abs(maxY - minY)
        )
    }

    private static func boundingRect(of points: [NormalizedPoint], imagePointSize: CGSize, padding: CGFloat) -> CGRect {
        guard let first = points.first else { return .zero }
        var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
        for p in points.dropFirst() {
            minX = min(minX, p.x)
            maxX = max(maxX, p.x)
            minY = min(minY, p.y)
            maxY = max(maxY, p.y)
        }
        let r = NormalizedRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY).cgRect(in: imagePointSize)
        return r.insetBy(dx: -padding, dy: -padding)
    }

    private static func hitsPolyline(
        _ points: [NormalizedPoint],
        at pt: CGPoint,
        imagePointSize: CGSize,
        tolerance: CGFloat
    ) -> Bool {
        guard !points.isEmpty else { return false }
        if points.count == 1 {
            let p0 = points[0].cgPoint(in: imagePointSize)
            return hypot(pt.x - p0.x, pt.y - p0.y) <= tolerance
        }
        for i in 0..<(points.count - 1) {
            let a = points[i].cgPoint(in: imagePointSize)
            let b = points[i + 1].cgPoint(in: imagePointSize)
            if distanceFromPoint(pt, toSegmentFrom: a, to: b) <= tolerance {
                return true
            }
        }
        return false
    }

    public static func distanceFromPoint(_ p: CGPoint, toSegmentFrom a: CGPoint, to b: CGPoint) -> CGFloat {
        let vx = b.x - a.x
        let vy = b.y - a.y
        let wx = p.x - a.x
        let wy = p.y - a.y
        let c1 = vx * wx + vy * wy
        if c1 <= 0 { return hypot(p.x - a.x, p.y - a.y) }
        let c2 = vx * vx + vy * vy
        if c2 <= c1 { return hypot(p.x - b.x, p.y - b.y) }
        let t = c1 / c2
        let projX = a.x + t * vx
        let projY = a.y + t * vy
        return hypot(p.x - projX, p.y - projY)
    }
}
