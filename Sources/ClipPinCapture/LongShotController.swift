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

        if refined.mad > 15.0 {
            return false
        }
        if secondBestScore < bestScore * 1.12 && bestScore > 6.0 {
            return false
        }

        let dyPx = refined.shift
        guard dyPx >= 4 else { return false }

        let effectiveFooterPx = hasRealStickyFooter ? footerPx : 0
        let remainingCap = Self.maxHeightPixels - (bodyHeight + effectiveFooterPx)
        guard remainingCap > 0 else {
            reachedHeightCap = true
            return false
        }

        let bodyEnd = frame.height - effectiveFooterPx
        let stripStart = max(0, bodyEnd - dyPx)
        let rawStripH = bodyEnd - stripStart
        guard rawStripH > 0 else { return false }

        let stripH = min(rawStripH, remainingCap)
        let cropRect = CGRect(x: 0, y: stripStart, width: frame.width, height: stripH)
        guard let newStrip = frame.cropping(to: cropRect) else { return false }

        if activeFooterHeight == 0 && effectiveFooterPx > 0 && bodyHeight > effectiveFooterPx {
            trimBottomFromBody(pixels: effectiveFooterPx)
        } else if activeFooterHeight > 0 && effectiveFooterPx == 0 {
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
    private var targetDisplayID: CGDirectDisplayID = 0
    private var targetScreenFrame: CGRect = .zero
    private var dpiScale: CGFloat = 2.0

    private var borderPanel: NSPanel?
    private var controlPanel: NSPanel?
    private var toggleButton: LongShotCapsuleButton?
    private var sizeLabel: NSTextField?
    private var statusLabel: NSTextField?
    private var statusDotView: NSView?
    private var previewImageView: NSImageView?

    private var captureTimer: Timer?
    private var localKeyMonitor: Any?
    private var globalKeyMonitor: Any?
    private var screenParamsObserver: NSObjectProtocol?
    private var cachedFilter: SCContentFilter?
    private var isCaptureInFlight = false
    private var isStitching = false
    private var isSavePanelOpen = false
    private let stitcher = VerticalStripStitcher()

    var onRequestCreatePin: ((CapturedPinPayload) -> Void)?
    var onFinished: (() -> Void)?

    var isActive: Bool {
        borderPanel != nil
    }

    var controlContentViewForShowcase: NSView? {
        controlPanel?.contentView
    }

    func setPausedForShowcase() {
        pauseStitchLoop(reachedCap: false)
    }

    func start(screenRect: CGRect, initialImage: CGImage, screen: NSScreen, dpiScale: CGFloat) {
        stopAndCleanup()

        self.targetRect = screenRect.integral
        self.targetScreen = screen
        self.targetDisplayID = CaptureGeometry.screenDisplayID(for: screen)
        self.targetScreenFrame = screen.frame
        self.dpiScale = max(1.0, dpiScale)
        self.stitcher.reset()
        _ = self.stitcher.ingest(frame: initialImage)

        buildBorderOverlay(around: self.targetRect, on: screen)
        buildControlBar(beside: self.targetRect, on: screen, initialPreview: initialImage)
        installKeyMonitors()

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

    private func installKeyMonitors() {
        removeKeyMonitors()
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.isActive, !self.isSavePanelOpen else { return event }
            if event.keyCode == 53 { // ESC
                self.handleCancel()
                return nil
            }
            if event.keyCode == 36 || event.keyCode == 76 { // Return / Enter
                self.handleCopy()
                return nil
            }
            return event
        }
        globalKeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.isActive, !self.isSavePanelOpen else { return }
            if event.keyCode == 53 { // ESC while scrolling an underlying app
                DispatchQueue.main.async { [weak self] in
                    guard let self, !self.isSavePanelOpen else { return }
                    self.handleCancel()
                }
            }
        }
        screenParamsObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self, self.isActive else { return }
            let stillValid = NSScreen.screens.contains { screen in
                CaptureGeometry.screenDisplayID(for: screen) == self.targetDisplayID &&
                    abs(screen.frame.origin.x - self.targetScreenFrame.origin.x) < 1.0 &&
                    abs(screen.frame.origin.y - self.targetScreenFrame.origin.y) < 1.0 &&
                    abs(screen.frame.width - self.targetScreenFrame.width) < 1.0 &&
                    abs(screen.frame.height - self.targetScreenFrame.height) < 1.0
            }
            if !stillValid {
                self.stopAndCleanup()
                ToastHUD.show(message: "显示器配置已变更，已退出长截图")
            }
        }
    }

    private func removeKeyMonitors() {
        if let local = localKeyMonitor {
            NSEvent.removeMonitor(local)
            localKeyMonitor = nil
        }
        if let global = globalKeyMonitor {
            NSEvent.removeMonitor(global)
            globalKeyMonitor = nil
        }
        if let obs = screenParamsObserver {
            NotificationCenter.default.removeObserver(obs)
            screenParamsObserver = nil
        }
    }

    private func buildBorderOverlay(around rect: CGRect, on screen: NSScreen) {
        let pad: CGFloat = 4
        let rawFrame = rect.insetBy(dx: -pad, dy: -pad)
        let clampedFrame = rawFrame.intersection(screen.frame)
        let frame = clampedFrame.isNull ? rawFrame : clampedFrame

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
        borderView.targetInnerRect = rect.offsetBy(dx: -frame.origin.x, dy: -frame.origin.y)
        panel.contentView = borderView
        panel.orderFrontRegardless()
        borderPanel = panel
    }

    private func buildControlBar(beside rect: CGRect, on screen: NSScreen, initialPreview: CGImage) {
        let width: CGFloat = 196
        let height: CGFloat = 338

        // Strictly clamp control capsule inside Notch/MenuBar/Dock-safe bounds!
        let sFrame = CaptureGeometry.safeScreenFrame(for: screen)
        let edgeMargin: CGFloat = 12
        var x = rect.maxX + 14
        if x + width > sFrame.maxX - edgeMargin {
            x = rect.minX - width - 14
        }
        if x < sFrame.minX + edgeMargin {
            x = max(sFrame.minX + edgeMargin, sFrame.maxX - width - edgeMargin)
        }
        var y = rect.maxY - height
        y = min(max(y, sFrame.minY + edgeMargin), sFrame.maxY - height - edgeMargin)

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

        let effect = ContinuousVisualEffectView(frame: NSRect(x: 0, y: 0, width: width, height: height), cornerRadius: 14)
        effect.material = .hudWindow
        effect.state = .active
        effect.blendingMode = .behindWindow
        effect.appearance = NSAppearance(named: .darkAqua)
        effect.fixedDarkBorderAlpha = 0.20
        panel.contentView = effect

        let veil = NSView()
        veil.wantsLayer = true
        veil.layer?.backgroundColor = NSColor(srgbRed: 0.08, green: 0.09, blue: 0.12, alpha: 0.56).cgColor
        veil.translatesAutoresizingMaskIntoConstraints = false
        effect.addSubview(veil)

        let header = NSTextField(labelWithString: "滚动长截图")
        header.font = NSFont.systemFont(ofSize: 13.0, weight: .semibold)
        header.textColor = .white
        header.alignment = .center
        header.translatesAutoresizingMaskIntoConstraints = false

        let statusRow = NSStackView()
        statusRow.orientation = .horizontal
        statusRow.alignment = .centerY
        statusRow.spacing = 5
        statusRow.translatesAutoresizingMaskIntoConstraints = false

        let dot = NSView()
        dot.wantsLayer = true
        dot.layer?.cornerRadius = 3.5
        dot.layer?.backgroundColor = NSColor(srgbRed: 0.30, green: 0.88, blue: 0.54, alpha: 1.0).cgColor
        dot.translatesAutoresizingMaskIntoConstraints = false
        dot.widthAnchor.constraint(equalToConstant: 7).isActive = true
        dot.heightAnchor.constraint(equalToConstant: 7).isActive = true
        statusDotView = dot

        let status = NSTextField(labelWithString: "正在拼接 · 请向下滚动")
        status.font = NSFont.systemFont(ofSize: 11.0, weight: .medium)
        status.textColor = NSColor(srgbRed: 0.44, green: 0.90, blue: 0.62, alpha: 1.0)
        status.translatesAutoresizingMaskIntoConstraints = false
        statusLabel = status

        statusRow.addArrangedSubview(dot)
        statusRow.addArrangedSubview(status)

        let sizePill = NSView()
        sizePill.wantsLayer = true
        sizePill.layer?.cornerRadius = 6
        sizePill.layer?.cornerCurve = .continuous
        sizePill.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.09).cgColor
        sizePill.translatesAutoresizingMaskIntoConstraints = false

        let sizeBadge = NSTextField(labelWithString: "\(initialPreview.width) × \(initialPreview.height) px")
        sizeBadge.font = NSFont.monospacedDigitSystemFont(ofSize: 11.0, weight: .semibold)
        sizeBadge.textColor = NSColor(white: 0.92, alpha: 1.0)
        sizeBadge.alignment = .center
        sizeBadge.translatesAutoresizingMaskIntoConstraints = false
        sizePill.addSubview(sizeBadge)
        sizeLabel = sizeBadge

        let previewContainer = NSView()
        previewContainer.wantsLayer = true
        previewContainer.layer?.backgroundColor = NSColor(srgbRed: 0.04, green: 0.05, blue: 0.07, alpha: 0.58).cgColor
        previewContainer.layer?.cornerRadius = 8
        previewContainer.layer?.cornerCurve = .continuous
        previewContainer.layer?.borderWidth = 0.75
        previewContainer.layer?.borderColor = NSColor.white.withAlphaComponent(0.14).cgColor
        previewContainer.translatesAutoresizingMaskIntoConstraints = false

        let imgView = NSImageView()
        imgView.imageScaling = .scaleProportionallyUpOrDown
        imgView.imageAlignment = .alignTop
        imgView.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        imgView.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        imgView.setContentHuggingPriority(.defaultLow, for: .horizontal)
        imgView.setContentHuggingPriority(.defaultLow, for: .vertical)
        imgView.image = makeThumbnail(from: initialPreview, maxDimension: 320)
        imgView.translatesAutoresizingMaskIntoConstraints = false
        previewContainer.addSubview(imgView)
        previewImageView = imgView

        let toggleBtn = LongShotCapsuleButton(
            title: "暂停拼接",
            symbolName: "pause.fill",
            style: .secondary,
            target: self,
            action: #selector(handleToggle)
        )
        toggleButton = toggleBtn

        let doneBtn = LongShotCapsuleButton(
            title: "完成",
            symbolName: "checkmark",
            style: .primaryAccent,
            target: self,
            action: #selector(handleCopy)
        )

        let pinBtn = LongShotCapsuleButton(
            title: "贴图",
            symbolName: "pin",
            style: .secondary,
            target: self,
            action: #selector(handlePin)
        )

        let saveBtn = LongShotCapsuleButton(
            title: "保存",
            symbolName: "square.and.arrow.down",
            style: .secondary,
            target: self,
            action: #selector(handleSave)
        )

        let cancelBtn = LongShotCapsuleButton(
            title: "取消",
            symbolName: "xmark",
            style: .destructive,
            target: self,
            action: #selector(handleCancel)
        )

        let row1 = NSStackView(views: [doneBtn, pinBtn])
        row1.orientation = .horizontal
        row1.distribution = .fillEqually
        row1.spacing = 6
        row1.translatesAutoresizingMaskIntoConstraints = false

        let row2 = NSStackView(views: [saveBtn, cancelBtn])
        row2.orientation = .horizontal
        row2.distribution = .fillEqually
        row2.spacing = 6
        row2.translatesAutoresizingMaskIntoConstraints = false

        [header, statusRow, sizePill, previewContainer, toggleBtn, row1, row2].forEach { effect.addSubview($0) }

        NSLayoutConstraint.activate([
            veil.topAnchor.constraint(equalTo: effect.topAnchor),
            veil.bottomAnchor.constraint(equalTo: effect.bottomAnchor),
            veil.leadingAnchor.constraint(equalTo: effect.leadingAnchor),
            veil.trailingAnchor.constraint(equalTo: effect.trailingAnchor),

            header.topAnchor.constraint(equalTo: effect.topAnchor, constant: 12),
            header.leadingAnchor.constraint(equalTo: effect.leadingAnchor, constant: 12),
            header.trailingAnchor.constraint(equalTo: effect.trailingAnchor, constant: -12),

            statusRow.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 4),
            statusRow.centerXAnchor.constraint(equalTo: effect.centerXAnchor),

            sizePill.topAnchor.constraint(equalTo: statusRow.bottomAnchor, constant: 6),
            sizePill.centerXAnchor.constraint(equalTo: effect.centerXAnchor),
            sizePill.heightAnchor.constraint(equalToConstant: 20),

            sizeBadge.leadingAnchor.constraint(equalTo: sizePill.leadingAnchor, constant: 9),
            sizeBadge.trailingAnchor.constraint(equalTo: sizePill.trailingAnchor, constant: -9),
            sizeBadge.centerYAnchor.constraint(equalTo: sizePill.centerYAnchor),

            previewContainer.topAnchor.constraint(equalTo: sizePill.bottomAnchor, constant: 8),
            previewContainer.leadingAnchor.constraint(equalTo: effect.leadingAnchor, constant: 12),
            previewContainer.trailingAnchor.constraint(equalTo: effect.trailingAnchor, constant: -12),
            previewContainer.bottomAnchor.constraint(equalTo: toggleBtn.topAnchor, constant: -10),

            imgView.topAnchor.constraint(equalTo: previewContainer.topAnchor, constant: 5),
            imgView.bottomAnchor.constraint(equalTo: previewContainer.bottomAnchor, constant: -5),
            imgView.leadingAnchor.constraint(equalTo: previewContainer.leadingAnchor, constant: 5),
            imgView.trailingAnchor.constraint(equalTo: previewContainer.trailingAnchor, constant: -5),

            toggleBtn.leadingAnchor.constraint(equalTo: effect.leadingAnchor, constant: 12),
            toggleBtn.trailingAnchor.constraint(equalTo: effect.trailingAnchor, constant: -12),
            toggleBtn.heightAnchor.constraint(equalToConstant: 28),
            toggleBtn.bottomAnchor.constraint(equalTo: row1.topAnchor, constant: -6),

            row1.leadingAnchor.constraint(equalTo: effect.leadingAnchor, constant: 12),
            row1.trailingAnchor.constraint(equalTo: effect.trailingAnchor, constant: -12),
            row1.heightAnchor.constraint(equalToConstant: 28),
            row1.bottomAnchor.constraint(equalTo: row2.topAnchor, constant: -6),

            row2.leadingAnchor.constraint(equalTo: effect.leadingAnchor, constant: 12),
            row2.trailingAnchor.constraint(equalTo: effect.trailingAnchor, constant: -12),
            row2.heightAnchor.constraint(equalToConstant: 28),
            row2.bottomAnchor.constraint(equalTo: effect.bottomAnchor, constant: -12)
        ])

        panel.orderFrontRegardless()
        controlPanel = panel
    }

    private func startStitchLoop() {
        isStitching = true
        toggleButton?.isEmphasizedSecondary = false
        toggleButton?.updateLabel(title: "暂停拼接", symbolName: "pause.fill")
        toggleButton?.isEnabled = true
        statusLabel?.stringValue = "正在拼接 · 请向下滚动"
        let activeGreen = NSColor(srgbRed: 0.44, green: 0.90, blue: 0.62, alpha: 1.0)
        statusLabel?.textColor = activeGreen
        statusDotView?.layer?.backgroundColor = activeGreen.cgColor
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
        toggleButton?.isEmphasizedSecondary = !reachedCap
        toggleButton?.updateLabel(
            title: reachedCap ? "已达高度上限" : "继续拼接",
            symbolName: reachedCap ? "exclamationmark.circle" : "play.fill"
        )
        toggleButton?.isEnabled = !reachedCap
        statusLabel?.stringValue = reachedCap ? "已达上限 16000 px" : "已暂停拼接 · 可继续或完成"
        let stateColor = NSColor(srgbRed: 1.0, green: 0.76, blue: 0.30, alpha: 1.0)
        statusLabel?.textColor = stateColor
        statusDotView?.layer?.backgroundColor = stateColor.cgColor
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
        let safe = targetScreen.map { CaptureGeometry.safeScreenFrame(for: $0) }
            ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let logicalHeight = min(CGFloat(final.height) / dpiScale, safe.height * 0.78)
        let pinFrame = CGRect(
            x: min(max(targetRect.origin.x, safe.minX + 12), max(safe.minX + 12, safe.maxX - targetRect.width - 12)),
            y: max(safe.minY + 16, min(targetRect.maxY - logicalHeight, safe.maxY - logicalHeight - 12)),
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
        let overlays = [borderPanel, controlPanel].compactMap { $0 as NSWindow? }
        isSavePanelOpen = true
        CaptureSavePanel.saveWithPanel(
            image: final,
            dpiScale: dpiScale,
            parentWindow: controlPanel,
            overlayWindows: overlays
        ) { [weak self] saved in
            guard let self else { return }
            self.isSavePanelOpen = false
            if saved {
                self.stopAndCleanup()
            }
        }
    }

    @objc private func handleCancel() {
        stopAndCleanup()
    }

    func stopAndCleanup() {
        removeKeyMonitors()
        captureTimer?.invalidate()
        captureTimer = nil
        isStitching = false
        isCaptureInFlight = false
        isSavePanelOpen = false
        cachedFilter = nil

        autoreleasepool {
            previewImageView?.image = nil
            previewImageView = nil
            toggleButton = nil
            sizeLabel = nil
            statusLabel = nil
            statusDotView = nil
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

private final class LongShotCapsuleButton: NSControl {
    enum ButtonStyle {
        case primaryAccent
        case secondary
        case destructive
    }

    private let style: ButtonStyle
    private let iconView = NSImageView()
    private let titleField = NSTextField(labelWithString: "")
    private var trackingRef: NSTrackingArea?
    private var isHovered = false
    private var isPressed = false

    override var isEnabled: Bool {
        didSet { updateAppearance() }
    }

    var isEmphasizedSecondary: Bool = false {
        didSet {
            guard isEmphasizedSecondary != oldValue else { return }
            updateAppearance()
        }
    }

    init(title: String, symbolName: String, style: ButtonStyle, target: AnyObject?, action: Selector) {
        self.style = style
        super.init(frame: .zero)
        self.target = target
        self.action = action
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = 7
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true

        let row = NSStackView()
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 4
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)

        iconView.translatesAutoresizingMaskIntoConstraints = false
        titleField.font = NSFont.systemFont(ofSize: 12.0, weight: style == .primaryAccent ? .semibold : .medium)
        titleField.translatesAutoresizingMaskIntoConstraints = false

        row.addArrangedSubview(iconView)
        row.addArrangedSubview(titleField)

        NSLayoutConstraint.activate([
            row.centerXAnchor.constraint(equalTo: centerXAnchor),
            row.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(lessThanOrEqualToConstant: 14),
            iconView.heightAnchor.constraint(lessThanOrEqualToConstant: 14)
        ])

        updateLabel(title: title, symbolName: symbolName)
        updateAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func updateLabel(title: String, symbolName: String) {
        titleField.stringValue = title
        let cfg = NSImage.SymbolConfiguration(pointSize: 11.0, weight: .semibold)
        iconView.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: title)?
            .withSymbolConfiguration(cfg)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        updateAppearance()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        isPressed = false
        updateAppearance()
    }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        isPressed = true
        updateAppearance()
    }

    override func mouseUp(with event: NSEvent) {
        guard isEnabled else { return }
        let inside = bounds.contains(convert(event.locationInWindow, from: nil))
        isPressed = false
        updateAppearance()
        if inside, let action = self.action {
            NSApp.sendAction(action, to: self.target, from: self)
        }
    }

    override func isAccessibilityElement() -> Bool {
        true
    }

    override func accessibilityRole() -> NSAccessibility.Role? {
        .button
    }

    override func accessibilityLabel() -> String? {
        titleField.stringValue
    }

    override func accessibilityPerformPress() -> Bool {
        guard isEnabled, let action = self.action else { return false }
        return NSApp.sendAction(action, to: self.target, from: self)
    }

    private func updateAppearance() {
        if !isEnabled {
            layer?.backgroundColor = NSColor.white.withAlphaComponent(0.05).cgColor
            layer?.borderWidth = 0
            titleField.textColor = NSColor(white: 0.48, alpha: 1.0)
            iconView.contentTintColor = NSColor(white: 0.48, alpha: 1.0)
            return
        }

        switch style {
        case .primaryAccent:
            let alpha: CGFloat = isPressed ? 0.78 : (isHovered ? 0.90 : 1.0)
            let accent = NSColor.controlAccentColor.usingColorSpace(.sRGB)
                ?? NSColor(srgbRed: 0.04, green: 0.52, blue: 1.0, alpha: 1.0)
            layer?.backgroundColor = accent.withAlphaComponent(alpha).cgColor
            layer?.borderWidth = 0
            titleField.textColor = .white
            iconView.contentTintColor = .white

        case .secondary:
            if isEmphasizedSecondary {
                let alpha: CGFloat = isPressed ? 0.28 : (isHovered ? 0.22 : 0.16)
                layer?.backgroundColor = NSColor.white.withAlphaComponent(alpha).cgColor
                layer?.borderWidth = 0.75
                layer?.borderColor = NSColor.white.withAlphaComponent(0.28).cgColor
                titleField.textColor = .white
                iconView.contentTintColor = NSColor(srgbRed: 0.44, green: 0.90, blue: 0.62, alpha: 1.0)
            } else {
                let alpha: CGFloat = isPressed ? 0.22 : (isHovered ? 0.16 : 0.10)
                layer?.backgroundColor = NSColor.white.withAlphaComponent(alpha).cgColor
                layer?.borderWidth = 0.5
                layer?.borderColor = NSColor.white.withAlphaComponent(0.14).cgColor
                titleField.textColor = NSColor(white: 0.94, alpha: 1.0)
                iconView.contentTintColor = NSColor(white: 0.90, alpha: 1.0)
            }

        case .destructive:
            let bgAlpha: CGFloat = isPressed ? 0.28 : (isHovered ? 0.20 : 0.10)
            layer?.backgroundColor = (isHovered || isPressed
                ? NSColor.systemRed.withAlphaComponent(bgAlpha)
                : NSColor.white.withAlphaComponent(0.10)).cgColor
            layer?.borderWidth = 0.5
            layer?.borderColor = NSColor.white.withAlphaComponent(0.14).cgColor
            let fg = (isHovered || isPressed)
                ? NSColor(srgbRed: 1.0, green: 0.48, blue: 0.45, alpha: 1.0)
                : NSColor(white: 0.88, alpha: 1.0)
            titleField.textColor = fg
            iconView.contentTintColor = fg
        }
    }
}

private final class DashedBorderView: NSView {
    var targetInnerRect: CGRect?
    var isActive: Bool = true {
        didSet { needsDisplay = true }
    }

    override func draw(_ dirtyRect: NSRect) {
        let baseRect = targetInnerRect ?? bounds.insetBy(dx: 4, dy: 4)
        let strokeRect = baseRect.insetBy(dx: -1.5, dy: -1.5)

        let haloPath = NSBezierPath(roundedRect: strokeRect, xRadius: 5, yRadius: 5)
        haloPath.lineWidth = 3.6
        NSColor.black.withAlphaComponent(0.32).setStroke()
        haloPath.stroke()

        let path = NSBezierPath(roundedRect: strokeRect, xRadius: 5, yRadius: 5)
        path.lineWidth = 2.2
        path.setLineDash([8, 5], count: 2, phase: 0)
        let color = isActive
            ? NSColor(srgbRed: 0.24, green: 0.88, blue: 0.52, alpha: 0.96)
            : NSColor(srgbRed: 0.32, green: 0.65, blue: 1.0, alpha: 0.92)
        color.setStroke()
        path.stroke()
    }
}
