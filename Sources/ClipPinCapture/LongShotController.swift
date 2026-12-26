import Accelerate
import AppKit
import CoreGraphics
import Foundation
@preconcurrency import ScreenCaptureKit
import ClipPinCore
import ClipPinAnnotation

/// Pure Swift + Accelerate vertical strip stitcher with sticky header/footer handling.
final class VerticalStripStitcher {
    static let maxHeightPixels = 16000

    private struct GrayFrame {
        let width: Int
        let height: Int
        let downsampleFactor: Int
        let fullWidth: Int
        let fullHeight: Int
        let pixels: [Float] // row-major, 0...255 luminance
        let rowVariance: [Float]
    }

    private struct StripSegment {
        let image: CGImage
        let height: Int
    }

    private var prevFullFrame: CGImage?
    private var prevGray: GrayFrame?
    private var bodySegments: [StripSegment] = []
    private var bodyHeight: Int = 0
    private var activeFooterImage: CGImage?
    private var activeFooterHeight: Int = 0
    private var cachedComposite: CGImage?
    private var lastWidth: Int = 0
    private(set) var reachedHeightCap: Bool = false

    var stitchedPixelSize: CGSize {
        CGSize(width: lastWidth, height: min(Self.maxHeightPixels, bodyHeight + activeFooterHeight))
    }

    func reset() {
        prevFullFrame = nil
        prevGray = nil
        bodySegments.removeAll()
        bodyHeight = 0
        activeFooterImage = nil
        activeFooterHeight = 0
        cachedComposite = nil
        lastWidth = 0
        reachedHeightCap = false
    }

    /// Returns true if new content was appended (height increased).
    func ingest(frame: CGImage) -> Bool {
        guard !reachedHeightCap else { return false }
        let gray = makeGrayFrame(from: frame)

        guard let prevImage = prevFullFrame, let prevG = prevGray,
              frame.width == lastWidth, frame.height == prevImage.height else {
            if prevFullFrame == nil {
                lastWidth = frame.width
                bodySegments = [StripSegment(image: frame, height: frame.height)]
                bodyHeight = frame.height
                activeFooterImage = nil
                activeFooterHeight = 0
                prevFullFrame = frame
                prevGray = gray
                cachedComposite = frame
                return true
            }
            return false
        }

        // Ignore nearly identical frames quickly.
        let overallDiff = meanAbsDiff(prevG.pixels, gray.pixels)
        if overallDiff < 1.1 {
            return false
        }

        // Estimate conservative sticky header and footer heights in downsampled rows.
        let topStatic = detectStaticRowsFromTop(prevG, gray)
        let bottomStatic = detectStaticRowsFromBottom(prevG, gray)

        let ds = gray.downsampleFactor
        let activeTop = min(topStatic, gray.height / 4)
        let activeBottom = max(activeTop + 16, gray.height - min(bottomStatic, gray.height / 5))
        let activeH = activeBottom - activeTop
        guard activeH >= 20 else { return false }

        // Check if active middle actually moved.
        let middleDiff = sliceMAD(prevG, gray, rowStart: activeTop, rowEnd: activeBottom)
        if middleDiff < 1.4 {
            return false
        }

        let minShift = max(3, 6 / ds)
        let maxShift = min(activeH - 12, Int(Double(activeH) * 0.78))
        guard maxShift > minShift else { return false }

        // Coarse search using vDSP across active textured rows.
        var bestDy = -1
        var bestScore = Float.greatestFiniteMagnitude
        var secondBestScore = Float.greatestFiniteMagnitude

        // Choose evenly spaced high-variance sample rows inside the overlapping comparison band to prune fast.
        let stride = max(1, activeH / 36)
        var scratchRowDiff = [Float](repeating: 0, count: gray.width)
        for dy in minShift...maxShift {
            let overlap = activeH - dy
            if overlap < 12 { break }

            var weightedDiff: Float = 0
            var totalWeight: Float = 0
            var r = 0
            while r < overlap {
                let prevRow = activeTop + dy + r
                let currRow = activeTop + r
                let rowDiff = rowMAD(prevG, rowA: prevRow, currG: gray, rowB: currRow, scratch: &scratchRowDiff)
                let varW = min(max(prevG.rowVariance[prevRow], 4.0), 400.0)
                weightedDiff += rowDiff * varW
                totalWeight += varW
                r += stride
            }
            let score = totalWeight > 0 ? weightedDiff / totalWeight : Float.greatestFiniteMagnitude
            if score < bestScore {
                if abs(dy - bestDy) > 3 { secondBestScore = bestScore }
                bestScore = score
                bestDy = dy
            } else if abs(dy - bestDy) > 3 && score < secondBestScore {
                secondBestScore = score
            }
        }

        // Verify top candidate against ALL rows in the overlap band so we don't lock onto repeated text lines.
        guard bestDy >= minShift, bestScore < 18.0 else { return false }

        // Refine shift around bestDy * ds in full-pixel space.
        let fullTop = activeTop * ds
        let fullBottom = min(frame.height, activeBottom * ds)
        let footerPx = max(0, min(frame.height - fullBottom, Int(Double(frame.height) * 0.20)))
        let hasRealStickyFooter = footerPx >= 8 && hasTexture(gray, startRow: activeBottom, endRow: gray.height)

        let coarseFullDy = bestDy * ds
        let searchMin = max(4, coarseFullDy - ds - 2)
        let searchMax = min((fullBottom - fullTop) - 16, coarseFullDy + ds + 2)
        guard searchMax >= searchMin else { return false }

        guard let refined = refineShiftFullRes(
            prev: prevImage,
            curr: frame,
            fullTop: fullTop,
            fullBottom: fullBottom,
            shiftRange: searchMin...searchMax
        ) else {
            return false
        }

        // Reject poor matches (e.g., upward scroll, tab switch, video animation).
        if refined.mad > 15.0 {
            return false
        }
        if secondBestScore < bestScore * 1.12 && bestScore > 6.0 {
            return false
        }

        let dyPx = refined.shift
        guard dyPx >= 4 else { return false }

        // Compute body cut line accounting for optional sticky footer.
        let effectiveFooterPx = hasRealStickyFooter ? footerPx : 0
        let remainingCap = Self.maxHeightPixels - (bodyHeight + effectiveFooterPx)
        guard remainingCap > 0 else {
            reachedHeightCap = true
            return false
        }

        // If the previous frame had a sticky footer committed inside `bodySegments` earlier, keep `bodyHeight`
        // strictly above `activeFooterHeight`, and replace `activeFooterImage` with the fresh footer.
        let bodyEnd = frame.height - effectiveFooterPx
        let stripStart = max(0, bodyEnd - dyPx)
        let rawStripH = bodyEnd - stripStart
        guard rawStripH > 0 else { return false }

        let stripH = min(rawStripH, remainingCap)
        let cropRect = CGRect(x: 0, y: stripStart, width: frame.width, height: stripH)
        guard let newStrip = frame.cropping(to: cropRect) else { return false }

        // If we previously didn't have a footer split off, but now detect a sticky footer, trim it off
        // the bottom of the last segment so content flows smoothly behind the sticky footer.
        if activeFooterHeight == 0 && effectiveFooterPx > 0 && bodyHeight > effectiveFooterPx {
            trimBottomFromBody(pixels: effectiveFooterPx)
        } else if activeFooterHeight > 0 && effectiveFooterPx == 0 {
            // Sticky footer disappeared — commit the last footer before appending new rows.
            if let oldFooter = activeFooterImage {
                bodySegments.append(StripSegment(image: oldFooter, height: activeFooterHeight))
                bodyHeight += activeFooterHeight
            }
            activeFooterImage = nil
            activeFooterHeight = 0
        } else if activeFooterHeight > 0 && effectiveFooterPx > activeFooterHeight {
            let extra = effectiveFooterPx - activeFooterHeight
            if bodyHeight > extra {
                trimBottomFromBody(pixels: extra)
            }
        } else if activeFooterHeight > 0 && effectiveFooterPx < activeFooterHeight {
            let commitH = activeFooterHeight - effectiveFooterPx
            if let oldFooter = activeFooterImage,
               let committed = oldFooter.cropping(to: CGRect(x: 0, y: 0, width: frame.width, height: commitH)) {
                bodySegments.append(StripSegment(image: committed, height: commitH))
                bodyHeight += commitH
            }
        }

        bodySegments.append(StripSegment(image: newStrip, height: stripH))
        bodyHeight += stripH

        if effectiveFooterPx > 0 {
            activeFooterImage = frame.cropping(to: CGRect(x: 0, y: frame.height - effectiveFooterPx, width: frame.width, height: effectiveFooterPx))
            activeFooterHeight = activeFooterImage?.height ?? 0
        } else {
            activeFooterImage = nil
            activeFooterHeight = 0
        }

        if bodyHeight + activeFooterHeight >= Self.maxHeightPixels {
            reachedHeightCap = true
        }

        prevFullFrame = frame
        prevGray = gray
        cachedComposite = nil

        // Consolidate segments periodically so we never hold dozens of small CGImages.
        if bodySegments.count >= 12 {
            consolidateBodySegments()
        }
        return true
    }

    private func makeBitmapContext(width: Int, height: Int, preferredColorSpace: CGColorSpace?) -> CGContext? {
        let info = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        if let cs = preferredColorSpace,
           let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: info) {
            return ctx
        }
        let srgb = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        return CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: srgb, bitmapInfo: info)
    }

    func makeStitchedImage() -> CGImage? {
        if let cached = cachedComposite {
            return cached
        }
        guard lastWidth > 0 else { return nil }
        let totalH = min(Self.maxHeightPixels, bodyHeight + activeFooterHeight)
        guard totalH > 0 else { return nil }

        let result = autoreleasepool { () -> CGImage? in
            guard let ctx = makeBitmapContext(width: lastWidth, height: totalH, preferredColorSpace: prevFullFrame?.colorSpace) else {
                return nil
            }
            ctx.interpolationQuality = .none

            // CGContext origin is bottom-left; draw first segment at top.
            var cursorY = totalH
            for seg in bodySegments {
                let drawH = min(seg.height, cursorY)
                if drawH <= 0 { break }
                cursorY -= drawH
                ctx.draw(seg.image, in: CGRect(x: 0, y: cursorY, width: lastWidth, height: drawH))
            }
            if let footer = activeFooterImage, cursorY > 0 {
                let drawH = min(activeFooterHeight, cursorY)
                cursorY -= drawH
                ctx.draw(footer, in: CGRect(x: 0, y: cursorY, width: lastWidth, height: drawH))
            }
            return ctx.makeImage()
        }
        cachedComposite = result
        return result
    }

    private func trimBottomFromBody(pixels: Int) {
        var remaining = pixels
        while remaining > 0, let last = bodySegments.popLast() {
            if last.height > remaining {
                let keepH = last.height - remaining
                if let trimmed = last.image.cropping(to: CGRect(x: 0, y: 0, width: lastWidth, height: keepH)) {
                    bodySegments.append(StripSegment(image: trimmed, height: keepH))
                    bodyHeight -= remaining
                } else {
                    bodyHeight -= last.height
                }
                remaining = 0
            } else {
                bodyHeight -= last.height
                remaining -= last.height
            }
        }
    }

    private func consolidateBodySegments() {
        guard bodySegments.count > 1, bodyHeight > 0, lastWidth > 0 else { return }
        let merged = autoreleasepool { () -> CGImage? in
            guard let ctx = makeBitmapContext(width: lastWidth, height: bodyHeight, preferredColorSpace: prevFullFrame?.colorSpace) else {
                return nil
            }
            ctx.interpolationQuality = .none
            var cursorY = bodyHeight
            for seg in bodySegments {
                cursorY -= seg.height
                ctx.draw(seg.image, in: CGRect(x: 0, y: cursorY, width: lastWidth, height: seg.height))
            }
            return ctx.makeImage()
        }
        if let merged {
            bodySegments = [StripSegment(image: merged, height: bodyHeight)]
        }
    }

    private func makeGrayFrame(from image: CGImage) -> GrayFrame {
        let ds = max(1, min(4, image.height / 360))
        let outW = max(16, min(160, image.width / max(2, ds * 2)))
        let outH = max(16, image.height / ds)
        var bytes = [UInt8](repeating: 0, count: outW * outH)
        let colorSpace = CGColorSpaceCreateDeviceGray()
        if let ctx = CGContext(
            data: &bytes,
            width: outW,
            height: outH,
            bitsPerComponent: 8,
            bytesPerRow: outW,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) {
            ctx.interpolationQuality = .low
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: outW, height: outH))
        }
        var floats = [Float](repeating: 0, count: outW * outH)
        vDSP_vfltu8(bytes, 1, &floats, 1, vDSP_Length(bytes.count))

        var variances = [Float](repeating: 0, count: outH)
        floats.withUnsafeBufferPointer { buf in
            guard let base = buf.baseAddress else { return }
            for row in 0..<outH {
                let rowPtr = base + row * outW
                var mean: Float = 0
                var meanSq: Float = 0
                vDSP_meanv(rowPtr, 1, &mean, vDSP_Length(outW))
                vDSP_measqv(rowPtr, 1, &meanSq, vDSP_Length(outW))
                variances[row] = max(0, meanSq - mean * mean)
            }
        }
        return GrayFrame(
            width: outW,
            height: outH,
            downsampleFactor: ds,
            fullWidth: image.width,
            fullHeight: image.height,
            pixels: floats,
            rowVariance: variances
        )
    }

    private func meanAbsDiff(_ a: [Float], _ b: [Float]) -> Float {
        guard a.count == b.count, !a.isEmpty else { return 255 }
        var diff = [Float](repeating: 0, count: a.count)
        vDSP_vsub(b, 1, a, 1, &diff, 1, vDSP_Length(a.count))
        vDSP_vabs(diff, 1, &diff, 1, vDSP_Length(diff.count))
        var mean: Float = 0
        vDSP_meanv(diff, 1, &mean, vDSP_Length(diff.count))
        return mean
    }

    private func rowMAD(_ a: GrayFrame, rowA: Int, currG b: GrayFrame, rowB: Int, scratch: inout [Float]) -> Float {
        let w = a.width
        let startA = rowA * w
        let startB = rowB * w
        var sum: Float = 0
        a.pixels.withUnsafeBufferPointer { pa in
            b.pixels.withUnsafeBufferPointer { pb in
                scratch.withUnsafeMutableBufferPointer { ds in
                    guard let ptrA = pa.baseAddress, let ptrB = pb.baseAddress, let ptrD = ds.baseAddress else { return }
                    vDSP_vsub(ptrB + startB, 1, ptrA + startA, 1, ptrD, 1, vDSP_Length(w))
                    vDSP_vabs(ptrD, 1, ptrD, 1, vDSP_Length(w))
                    vDSP_sve(ptrD, 1, &sum, vDSP_Length(w))
                }
            }
        }
        return sum / Float(max(1, w))
    }

    private func rowMAD(_ a: GrayFrame, rowA: Int, currG b: GrayFrame, rowB: Int) -> Float {
        var scratch = [Float](repeating: 0, count: a.width)
        return rowMAD(a, rowA: rowA, currG: b, rowB: rowB, scratch: &scratch)
    }

    private func sliceMAD(_ a: GrayFrame, _ b: GrayFrame, rowStart: Int, rowEnd: Int) -> Float {
        guard rowEnd > rowStart else { return 0 }
        let start = rowStart * a.width
        let count = (rowEnd - rowStart) * a.width
        var sum: Float = 0
        a.pixels.withUnsafeBufferPointer { pa in
            b.pixels.withUnsafeBufferPointer { pb in
                guard let ptrA = pa.baseAddress, let ptrB = pb.baseAddress else { return }
                var diff = [Float](repeating: 0, count: count)
                vDSP_vsub(ptrB + start, 1, ptrA + start, 1, &diff, 1, vDSP_Length(count))
                vDSP_vabs(diff, 1, &diff, 1, vDSP_Length(count))
                vDSP_sve(diff, 1, &sum, vDSP_Length(count))
            }
        }
        return sum / Float(max(1, count))
    }

    private func detectStaticRowsFromTop(_ a: GrayFrame, _ b: GrayFrame) -> Int {
        let limit = a.height / 4
        var count = 0
        for r in 0..<limit {
            if rowMAD(a, rowA: r, currG: b, rowB: r) < 2.2 {
                count += 1
            } else {
                break
            }
        }
        return count
    }

    private func detectStaticRowsFromBottom(_ a: GrayFrame, _ b: GrayFrame) -> Int {
        let limit = a.height / 5
        var count = 0
        for offset in 0..<limit {
            let r = a.height - 1 - offset
            if rowMAD(a, rowA: r, currG: b, rowB: r) < 2.2 {
                count += 1
            } else {
                break
            }
        }
        return count
    }

    private func hasTexture(_ frame: GrayFrame, startRow: Int, endRow: Int) -> Bool {
        let s = max(0, startRow)
        let e = min(frame.height, endRow)
        guard e > s else { return false }
        for r in s..<e where frame.rowVariance[r] > 18.0 {
            return true
        }
        return false
    }

    private func refineShiftFullRes(
        prev: CGImage,
        curr: CGImage,
        fullTop: Int,
        fullBottom: Int,
        shiftRange: ClosedRange<Int>
    ) -> (shift: Int, mad: Float)? {
        let w = prev.width
        let h = prev.height
        let bandTop = max(0, fullTop)
        let bandBottom = min(h, fullBottom)
        let bandH = bandBottom - bandTop
        guard w > 0, bandH > 16 else { return nil }

        // Convert only the active horizontal band into compact grayscale width <= 256 for crisp sub-ds refinement.
        let sampleW = min(256, max(64, w / 4))
        guard let prevBand = extractGrayBand(prev, yStart: bandTop, height: bandH, targetWidth: sampleW),
              let currBand = extractGrayBand(curr, yStart: bandTop, height: bandH, targetWidth: sampleW) else {
            return nil
        }

        var bestShift = shiftRange.lowerBound
        var bestMAD = Float.greatestFiniteMagnitude
        let rowStep = max(1, bandH / 64)

        for dy in shiftRange {
            let overlap = bandH - dy
            if overlap < 12 { continue }
            var totalDiff: Float = 0
            var rowsChecked = 0
            var r = 0
            while r < overlap {
                let pOff = (r + dy) * sampleW
                let cOff = r * sampleW
                var rowDiff: Float = 0
                prevBand.withUnsafeBufferPointer { pb in
                    currBand.withUnsafeBufferPointer { cb in
                        guard let pPtr = pb.baseAddress, let cPtr = cb.baseAddress else { return }
                        var d = [Float](repeating: 0, count: sampleW)
                        vDSP_vsub(cPtr + cOff, 1, pPtr + pOff, 1, &d, 1, vDSP_Length(sampleW))
                        vDSP_vabs(d, 1, &d, 1, vDSP_Length(sampleW))
                        vDSP_sve(d, 1, &rowDiff, vDSP_Length(sampleW))
                    }
                }
                totalDiff += rowDiff / Float(sampleW)
                rowsChecked += 1
                r += rowStep
            }
            let mad = rowsChecked > 0 ? totalDiff / Float(rowsChecked) : Float.greatestFiniteMagnitude
            if mad < bestMAD {
                bestMAD = mad
                bestShift = dy
            }
        }
        return (bestShift, bestMAD)
    }

    private func extractGrayBand(_ image: CGImage, yStart: Int, height: Int, targetWidth: Int) -> [Float]? {
        guard let crop = image.cropping(to: CGRect(x: 0, y: yStart, width: image.width, height: height)) else {
            return nil
        }
        var bytes = [UInt8](repeating: 0, count: targetWidth * height)
        let colorSpace = CGColorSpaceCreateDeviceGray()
        guard let ctx = CGContext(
            data: &bytes,
            width: targetWidth,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: targetWidth,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else {
            return nil
        }
        ctx.interpolationQuality = .low
        ctx.draw(crop, in: CGRect(x: 0, y: 0, width: targetWidth, height: height))
        var floats = [Float](repeating: 0, count: bytes.count)
        vDSP_vfltu8(bytes, 1, &floats, 1, vDSP_Length(bytes.count))
        return floats
    }
}

final class LongShotController: NSObject {
    private var targetRect: CGRect = .zero
    private var targetScreen: NSScreen?
    private var dpiScale: CGFloat = 2.0

    private var borderPanel: NSPanel?
    private var controlPanel: NSPanel?
    private var toggleButton: NSButton?
    private var sizeLabel: NSTextField?
    private var statusLabel: NSTextField?
    private var previewImageView: NSImageView?

    private var captureTimer: Timer?
    private var cachedFilter: SCContentFilter?
    private var isCaptureInFlight = false
    private var isStitching = false
    private let stitcher = VerticalStripStitcher()

    var onRequestCreatePin: ((CapturedPinPayload) -> Void)?
    var onFinished: (() -> Void)?

    var isActive: Bool {
        borderPanel != nil
    }

    func start(screenRect: CGRect, initialImage: CGImage, screen: NSScreen, dpiScale: CGFloat) {
        stopAndCleanup()

        self.targetRect = screenRect.integral
        self.targetScreen = screen
        self.dpiScale = max(1.0, dpiScale)
        self.stitcher.reset()
        _ = self.stitcher.ingest(frame: initialImage)

        buildBorderOverlay(around: self.targetRect)
        buildControlBar(beside: self.targetRect, on: screen, initialPreview: initialImage)

        let excluded = Set([borderPanel?.windowNumber, controlPanel?.windowNumber].compactMap { num -> CGWindowID? in
            guard let n = num, n > 0 else { return nil }
            return CGWindowID(n)
        })

        Task.detached(priority: .userInitiated) { [weak self] in
            let filter = await ScreenSnapshotService.makeDisplayFilter(for: screen, excludingWindowIDs: excluded)
            await MainActor.run { [weak self] in
                guard let self, self.isActive else { return }
                self.cachedFilter = filter
                self.startStitchLoop()
            }
        }
    }

    private func buildBorderOverlay(around rect: CGRect) {
        let pad: CGFloat = 4
        let frame = rect.insetBy(dx: -pad, dy: -pad)
        let panel = NSPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.level = .screenSaver
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]

        let borderView = DashedBorderView(frame: NSRect(origin: .zero, size: frame.size))
        borderView.insetAmount = pad
        panel.contentView = borderView
        panel.orderFrontRegardless()
        borderPanel = panel
    }

    private func buildControlBar(beside rect: CGRect, on screen: NSScreen, initialPreview: CGImage) {
        let width: CGFloat = 176
        let height: CGFloat = 310

        let sFrame = screen.visibleFrame
        var x = rect.maxX + 12
        if x + width > sFrame.maxX - 8 {
            x = rect.minX - width - 12
        }
        if x < sFrame.minX + 8 {
            x = sFrame.maxX - width - 12
        }
        var y = rect.maxY - height
        y = min(max(y, sFrame.minY + 12), sFrame.maxY - height - 12)

        let panel = NSPanel(
            contentRect: NSRect(x: round(x), y: round(y), width: width, height: height),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isMovableByWindowBackground = true
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 4)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]

        let effect = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        effect.material = .hudWindow
        effect.state = .active
        effect.blendingMode = .withinWindow
        effect.appearance = NSAppearance(named: .darkAqua)
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 12
        effect.layer?.masksToBounds = true
        effect.layer?.borderWidth = 0.75
        effect.layer?.borderColor = NSColor(white: 1.0, alpha: 0.18).cgColor
        panel.contentView = effect

        let header = NSTextField(labelWithString: "滚动长截图")
        header.font = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
        header.textColor = .white
        header.alignment = .center
        header.translatesAutoresizingMaskIntoConstraints = false

        let status = NSTextField(labelWithString: "拼接中 · 向下滚动页面")
        status.font = NSFont.systemFont(ofSize: 10.5, weight: .regular)
        status.textColor = NSColor(calibratedRed: 0.42, green: 0.88, blue: 0.60, alpha: 1.0)
        status.alignment = .center
        status.translatesAutoresizingMaskIntoConstraints = false
        statusLabel = status

        let sizeBadge = NSTextField(labelWithString: "\(initialPreview.width) × \(initialPreview.height) px")
        sizeBadge.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
        sizeBadge.textColor = NSColor(white: 0.90, alpha: 1.0)
        sizeBadge.alignment = .center
        sizeBadge.translatesAutoresizingMaskIntoConstraints = false
        sizeLabel = sizeBadge

        let previewContainer = NSView()
        previewContainer.wantsLayer = true
        previewContainer.layer?.backgroundColor = NSColor(white: 0, alpha: 0.35).cgColor
        previewContainer.layer?.cornerRadius = 6
        previewContainer.layer?.borderWidth = 0.5
        previewContainer.layer?.borderColor = NSColor(white: 1, alpha: 0.14).cgColor
        previewContainer.translatesAutoresizingMaskIntoConstraints = false

        let imgView = NSImageView()
        imgView.imageScaling = .scaleProportionallyDown
        imgView.imageAlignment = .alignTop
        imgView.image = NSImage(cgImage: initialPreview, size: NSSize(width: initialPreview.width, height: initialPreview.height))
        imgView.translatesAutoresizingMaskIntoConstraints = false
        previewContainer.addSubview(imgView)
        previewImageView = imgView

        let toggleBtn = NSButton(title: "暂停拼接", target: self, action: #selector(handleToggle))
        toggleBtn.bezelStyle = .rounded
        toggleBtn.controlSize = .regular
        toggleBtn.translatesAutoresizingMaskIntoConstraints = false
        toggleButton = toggleBtn

        let copyBtn = NSButton(title: "复制", target: self, action: #selector(handleCopy))
        copyBtn.bezelStyle = .rounded
        copyBtn.keyEquivalent = "\r"

        let pinBtn = NSButton(title: "贴图", target: self, action: #selector(handlePin))
        pinBtn.bezelStyle = .rounded

        let saveBtn = NSButton(title: "保存", target: self, action: #selector(handleSave))
        saveBtn.bezelStyle = .rounded

        let cancelBtn = NSButton(title: "取消", target: self, action: #selector(handleCancel))
        cancelBtn.bezelStyle = .rounded

        let row1 = NSStackView(views: [copyBtn, pinBtn])
        row1.orientation = .horizontal
        row1.distribution = .fillEqually
        row1.spacing = 6
        row1.translatesAutoresizingMaskIntoConstraints = false

        let row2 = NSStackView(views: [saveBtn, cancelBtn])
        row2.orientation = .horizontal
        row2.distribution = .fillEqually
        row2.spacing = 6
        row2.translatesAutoresizingMaskIntoConstraints = false

        [header, status, sizeBadge, previewContainer, toggleBtn, row1, row2].forEach { effect.addSubview($0) }

        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: effect.topAnchor, constant: 10),
            header.leadingAnchor.constraint(equalTo: effect.leadingAnchor, constant: 10),
            header.trailingAnchor.constraint(equalTo: effect.trailingAnchor, constant: -10),

            status.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 2),
            status.leadingAnchor.constraint(equalTo: effect.leadingAnchor, constant: 8),
            status.trailingAnchor.constraint(equalTo: effect.trailingAnchor, constant: -8),

            sizeBadge.topAnchor.constraint(equalTo: status.bottomAnchor, constant: 4),
            sizeBadge.leadingAnchor.constraint(equalTo: effect.leadingAnchor, constant: 8),
            sizeBadge.trailingAnchor.constraint(equalTo: effect.trailingAnchor, constant: -8),

            previewContainer.topAnchor.constraint(equalTo: sizeBadge.bottomAnchor, constant: 8),
            previewContainer.leadingAnchor.constraint(equalTo: effect.leadingAnchor, constant: 10),
            previewContainer.trailingAnchor.constraint(equalTo: effect.trailingAnchor, constant: -10),
            previewContainer.bottomAnchor.constraint(equalTo: toggleBtn.topAnchor, constant: -10),

            imgView.topAnchor.constraint(equalTo: previewContainer.topAnchor, constant: 4),
            imgView.bottomAnchor.constraint(equalTo: previewContainer.bottomAnchor, constant: -4),
            imgView.leadingAnchor.constraint(equalTo: previewContainer.leadingAnchor, constant: 4),
            imgView.trailingAnchor.constraint(equalTo: previewContainer.trailingAnchor, constant: -4),

            toggleBtn.leadingAnchor.constraint(equalTo: effect.leadingAnchor, constant: 10),
            toggleBtn.trailingAnchor.constraint(equalTo: effect.trailingAnchor, constant: -10),
            toggleBtn.bottomAnchor.constraint(equalTo: row1.topAnchor, constant: -6),

            row1.leadingAnchor.constraint(equalTo: effect.leadingAnchor, constant: 10),
            row1.trailingAnchor.constraint(equalTo: effect.trailingAnchor, constant: -10),
            row1.bottomAnchor.constraint(equalTo: row2.topAnchor, constant: -6),

            row2.leadingAnchor.constraint(equalTo: effect.leadingAnchor, constant: 10),
            row2.trailingAnchor.constraint(equalTo: effect.trailingAnchor, constant: -10),
            row2.bottomAnchor.constraint(equalTo: effect.bottomAnchor, constant: -10)
        ])

        panel.orderFrontRegardless()
        controlPanel = panel
    }

    private func startStitchLoop() {
        isStitching = true
        toggleButton?.title = "暂停拼接"
        statusLabel?.stringValue = "拼接中 · 向下滚动页面"
        statusLabel?.textColor = NSColor(calibratedRed: 0.42, green: 0.88, blue: 0.60, alpha: 1.0)
        (borderPanel?.contentView as? DashedBorderView)?.isActive = true

        captureTimer?.invalidate()
        let timer = Timer(timeInterval: 0.22, repeats: true) { [weak self] _ in
            self?.captureTick()
        }
        timer.tolerance = 0.04
        RunLoop.main.add(timer, forMode: .common)
        captureTimer = timer
    }

    private func pauseStitchLoop(reachedCap: Bool = false) {
        isStitching = false
        captureTimer?.invalidate()
        captureTimer = nil
        toggleButton?.title = reachedCap ? "已达上限" : "开始拼接"
        toggleButton?.isEnabled = !reachedCap
        statusLabel?.stringValue = reachedCap ? "已达最大高度 16000 px" : "已暂停"
        statusLabel?.textColor = reachedCap
            ? NSColor(calibratedRed: 1.0, green: 0.72, blue: 0.30, alpha: 1.0)
            : NSColor(white: 0.70, alpha: 1.0)
        (borderPanel?.contentView as? DashedBorderView)?.isActive = false
    }

    private func captureTick() {
        guard isStitching, !isCaptureInFlight, let screen = targetScreen else { return }
        if stitcher.reachedHeightCap {
            pauseStitchLoop(reachedCap: true)
            return
        }
        isCaptureInFlight = true
        let rect = targetRect
        let scale = dpiScale
        let filter = cachedFilter
        let excluded = Set([borderPanel?.windowNumber, controlPanel?.windowNumber].compactMap { num -> CGWindowID? in
            guard let n = num, n > 0 else { return nil }
            return CGWindowID(n)
        })

        Task.detached(priority: .userInitiated) { [weak self] in
            let frame: CGImage?
            if let filter {
                frame = await ScreenSnapshotService.captureRegion(
                    using: filter,
                    appKitRect: rect,
                    screenFrame: screen.frame,
                    scaleFactor: scale
                )
            } else {
                frame = await ScreenSnapshotService.captureRegion(
                    appKitRect: rect,
                    screen: screen,
                    excludingWindowIDs: excluded
                )
            }
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.isCaptureInFlight = false
                guard self.isActive, let frame else { return }
                autoreleasepool {
                    if self.stitcher.ingest(frame: frame) {
                        self.updatePreviewAndBadge()
                    }
                    if self.stitcher.reachedHeightCap {
                        self.pauseStitchLoop(reachedCap: true)
                    }
                }
            }
        }
    }

    private func updatePreviewAndBadge() {
        let size = stitcher.stitchedPixelSize
        sizeLabel?.stringValue = "\(Int(size.width)) × \(Int(size.height)) px"
        if let stitched = stitcher.makeStitchedImage() {
            previewImageView?.image = makeThumbnail(from: stitched, maxDimension: 320)
        }
    }

    private func makeThumbnail(from image: CGImage, maxDimension: CGFloat) -> NSImage {
        let scale = min(1.0, maxDimension / CGFloat(max(image.width, image.height)))
        let w = max(1, Int(round(CGFloat(image.width) * scale)))
        let h = max(1, Int(round(CGFloat(image.height) * scale)))
        let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        if let ctx = CGContext(
            data: nil,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) {
            ctx.interpolationQuality = .medium
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            if let thumb = ctx.makeImage() {
                return NSImage(cgImage: thumb, size: NSSize(width: w, height: h))
            }
        }
        return NSImage(cgImage: image, size: NSSize(width: w, height: h))
    }

    @objc private func handleToggle() {
        if isStitching {
            pauseStitchLoop()
        } else if !stitcher.reachedHeightCap {
            startStitchLoop()
        }
    }

    @objc private func handleCopy() {
        pauseStitchLoop()
        guard let final = stitcher.makeStitchedImage() else {
            stopAndCleanup()
            return
        }
        let scale = dpiScale
        PasteboardService.shared.copyCGImageToClipboard(final, dpiScale: scale, alsoAutoSaveIfEnabled: true)
        ToastHUD.show(message: "已复制长截图 (\(final.width)×\(final.height))")
        stopAndCleanup()
    }

    @objc private func handlePin() {
        pauseStitchLoop()
        guard let final = stitcher.makeStitchedImage() else {
            stopAndCleanup()
            return
        }
        let logicalHeight = min(CGFloat(final.height) / dpiScale, (targetScreen?.visibleFrame.height ?? 900) * 0.78)
        let pinFrame = CGRect(
            x: targetRect.origin.x,
            y: max((targetScreen?.visibleFrame.minY ?? 0) + 20, targetRect.maxY - logicalHeight),
            width: targetRect.width,
            height: logicalHeight
        )
        let payload = CapturedPinPayload(
            baseImage: final,
            compositeImage: final,
            dpiScale: dpiScale,
            document: AnnotationDocument(),
            screenFrame: pinFrame
        )
        let callback = onRequestCreatePin
        stopAndCleanup()
        callback?(payload)
    }

    @objc private func handleSave() {
        pauseStitchLoop()
        guard let final = stitcher.makeStitchedImage() else { return }
        CaptureSavePanel.saveWithPanel(image: final, dpiScale: dpiScale) { [weak self] saved in
            if saved {
                self?.stopAndCleanup()
            }
        }
    }

    @objc private func handleCancel() {
        stopAndCleanup()
    }

    func stopAndCleanup() {
        captureTimer?.invalidate()
        captureTimer = nil
        isStitching = false
        isCaptureInFlight = false
        cachedFilter = nil

        autoreleasepool {
            previewImageView?.image = nil
            previewImageView = nil
            toggleButton = nil
            sizeLabel = nil
            statusLabel = nil
            borderPanel?.orderOut(nil)
            borderPanel?.contentView = nil
            borderPanel = nil
            controlPanel?.orderOut(nil)
            controlPanel?.contentView = nil
            controlPanel = nil
            targetScreen = nil
            stitcher.reset()
        }
        onFinished?()
    }
}

private final class DashedBorderView: NSView {
    var insetAmount: CGFloat = 4
    var isActive: Bool = true {
        didSet { needsDisplay = true }
    }

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds.insetBy(dx: insetAmount - 1.5, dy: insetAmount - 1.5)
        let path = NSBezierPath(roundedRect: rect, xRadius: 4, yRadius: 4)
        path.lineWidth = 2.5
        path.setLineDash([8, 5], count: 2, phase: 0)
        let color = isActive
            ? NSColor(calibratedRed: 0.20, green: 0.85, blue: 0.48, alpha: 0.95)
            : NSColor(calibratedRed: 0.30, green: 0.62, blue: 1.0, alpha: 0.90)
        color.setStroke()
        path.stroke()
    }
}
