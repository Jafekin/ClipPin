import AppKit
import CoreGraphics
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

public enum AnnotationGeometry {
    // MARK: - Text Layout Measurement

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

    public static func textBoundsPoints(
        text: String,
        origin: NormalizedPoint,
        fontSize: Double,
        isBold: Bool,
        hasPillBackground: Bool,
        imagePointSize: CGSize
    ) -> CGRect {
        let displayText = text.isEmpty ? " " : text
        let attrs = textAttributes(fontSize: CGFloat(fontSize), isBold: isBold, color: .white)
        let measured = (displayText as NSString).boundingRect(
            with: CGSize(width: max(imagePointSize.width * 0.92, 120), height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: attrs
        )
        let padX: CGFloat = hasPillBackground ? max(6.0, CGFloat(fontSize) * 0.4) : 2.0
        let padY: CGFloat = hasPillBackground ? max(3.0, CGFloat(fontSize) * 0.22) : 1.0
        let originPt = origin.cgPoint(in: imagePointSize)
        return CGRect(
            x: originPt.x - padX,
            y: originPt.y - padY,
            width: max(measured.width, CGFloat(fontSize) * 0.6) + padX * 2.0,
            height: max(measured.height, CGFloat(fontSize) * 1.2) + padY * 2.0
        )
    }

    // MARK: - Bounding Box & Handles

    public static func itemBoundsPoints(_ item: AnnotationItem, imagePointSize: CGSize) -> CGRect {
        let minDim = min(imagePointSize.width, imagePointSize.height)
        switch item.payload {
        case let .shape(_, rect, _, lineWidth, _, _):
            return rect.cgRect(in: imagePointSize).insetBy(dx: -CGFloat(lineWidth) * 0.5, dy: -CGFloat(lineWidth) * 0.5)
        case let .spotlight(_, rect, _, _, _):
            return rect.cgRect(in: imagePointSize)
        case let .arrow(start, end, _, lineWidth, _):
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
            case let .arrow(start, end, _, lineWidth, _):
                let dist = distanceFromPoint(
                    pointInImagePoints,
                    toSegmentFrom: start.cgPoint(in: imagePointSize),
                    to: end.cgPoint(in: imagePointSize)
                )
                if dist <= max(tolerance, CGFloat(lineWidth) * 1.4 + 4.0) { return idx }
            case let .polyline(points, _, lineWidth, _):
                let tol = max(tolerance, CGFloat(lineWidth) * 0.9 + 4.0)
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

    public static func resizing(
        _ item: AnnotationItem,
        handle: AnnotationHandleKind,
        to targetNormalized: NormalizedPoint,
        imagePointSize: CGSize
    ) -> AnnotationItem {
        let clamped = targetNormalized.clamped()
        var copy = item
        let minDim = max(min(Double(imagePointSize.width), Double(imagePointSize.height)), 1.0)

        switch item.payload {
        case let .shape(kind, rect, color, lineWidth, isFilled, isRounded):
            let updated = resizedRect(rect, handle: handle, to: clamped)
            copy.payload = .shape(kind: kind, rect: updated, color: color, lineWidth: lineWidth, isFilled: isFilled, isRounded: isRounded)
        case let .spotlight(mode, rect, color, opacity, isRounded):
            let updated = resizedRect(rect, handle: handle, to: clamped)
            copy.payload = .spotlight(mode: mode, rect: updated, color: color, opacity: opacity, isRounded: isRounded)
        case let .mosaicRect(rect, mode, strength, autoID):
            let updated = resizedRect(rect, handle: handle, to: clamped)
            copy.payload = .mosaicRect(rect: updated, mode: mode, strength: strength, autoRedactionID: autoID)
        case let .arrow(start, end, color, lineWidth, hasHead):
            if handle == .start {
                copy.payload = .arrow(start: clamped, end: end, color: color, lineWidth: lineWidth, hasArrowhead: hasHead)
            } else if handle == .end {
                copy.payload = .arrow(start: start, end: clamped, color: color, lineWidth: lineWidth, hasArrowhead: hasHead)
            }
        case let .polyline(points, color, lineWidth, hasHead):
            if case let .vertex(index) = handle, points.indices.contains(index) {
                var pts = points
                pts[index] = clamped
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

    private static func resizedRect(
        _ rect: NormalizedRect,
        handle: AnnotationHandleKind,
        to target: NormalizedPoint
    ) -> NormalizedRect {
        let s = rect.standardized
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
