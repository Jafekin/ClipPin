import Accelerate
import AppKit
import CoreGraphics
import Foundation
@preconcurrency import ScreenCaptureKit
import ClipPinCore
import ClipPinAnnotation

/// Matches scrolling content at native vertical resolution, then cuts inside the overlap.
final class VerticalStripStitcher {
    static let maxHeightPixels = 16000

    private var previous: GrayFrame?
    private var composite: CGImage?
    var renderFirstFrame: ((CGImage) -> CGImage)?

    var reachedHeightCap: Bool { composite?.height == Self.maxHeightPixels }

    var stitchedPixelSize: CGSize {
        guard let composite else { return .zero }
        return CGSize(width: composite.width, height: composite.height)
    }

    func reset() {
        previous = nil
        composite = nil
        renderFirstFrame = nil
    }

    func makeStitchedImage() -> CGImage? {
        guard let composite, let previous, let renderFirstFrame else { return composite }
        // Replacing the overlap can erase annotations (including redactions). Apply
        // them to the original viewport in the output only, never to the match data.
        let width = composite.width
        let height = composite.height
        if height == previous.height { return renderFirstFrame(composite) }
        let viewport = CGRect(x: 0, y: 0, width: width, height: previous.height)
        guard let first = composite.cropping(to: viewport),
              let ctx = makeBitmapContext(width: width, height: height, preferredColorSpace: composite.colorSpace) else {
            return nil
        }
        ctx.setBlendMode(.copy)
        ctx.draw(composite, in: CGRect(x: 0, y: 0, width: width, height: height))
        ctx.draw(renderFirstFrame(first), in: viewport.offsetBy(dx: 0, dy: CGFloat(height - previous.height)))
        return ctx.makeImage()
    }

    /// Returns true only when the composite grows. A rejected frame never becomes the reference.
    func ingest(frame: CGImage) -> Bool {
        guard !reachedHeightCap else { return false }
        guard let previous, let composite else {
            let height = min(Self.maxHeightPixels, frame.height)
            guard let first = frame.cropping(to: CGRect(x: 0, y: 0, width: frame.width, height: height)),
                  let gray = GrayFrame(first) else { return false }
            self.composite = first
            self.previous = gray
            return true
        }
        guard frame.width == composite.width, frame.height == previous.height,
              let current = GrayFrame(frame),
              let match = current.match(previous: previous) else { return false }

        // The same row occurs at seam + shift in the previous frame. Replace everything
        // below it, including thin borders, rounded corners and fixed or changing footers.
        let keep = composite.height - frame.height + match.shift + match.seam
        let height = min(Self.maxHeightPixels, composite.height + match.shift)
        let tailHeight = height - keep
        guard let tail = frame.cropping(to: CGRect(x: 0, y: match.seam, width: frame.width, height: tailHeight)),
              let ctx = makeBitmapContext(width: frame.width, height: height, preferredColorSpace: composite.colorSpace) else {
            return false
        }
        ctx.interpolationQuality = .none
        ctx.setBlendMode(.copy)
        ctx.draw(composite, in: CGRect(x: 0, y: height - composite.height, width: frame.width, height: composite.height))
        ctx.draw(tail, in: CGRect(x: 0, y: 0, width: frame.width, height: tailHeight))
        guard let result = ctx.makeImage() else { return false }
        self.previous = current
        self.composite = result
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

    private struct GrayFrame {
        let width: Int
        let height: Int
        let pixels: [Float]

        init?(_ image: CGImage) {
            width = min(160, image.width)
            height = image.height
            guard let ctx = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
            ), let data = ctx.data else { return nil }
            ctx.interpolationQuality = .low
            // Keep the full vertical resolution but leave a narrow right-hand scrollbar
            // out of the matching data. The original full-width images are composited.
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: width + width / 40, height: height))
            var values = [Float](repeating: 0, count: width * height)
            vDSP_vfltu8(data.assumingMemoryBound(to: UInt8.self), 1, &values, 1, vDSP_Length(values.count))
            pixels = values
        }

        // Mean squared difference for a horizontal patch centered on the given row.
        private func difference(at row: Int, from other: GrayFrame, at otherRow: Int, radius: Int) -> Float {
            let count = width * (2 * radius + 1)
            var sum: Float = 0
            pixels.withUnsafeBufferPointer { a in
                other.pixels.withUnsafeBufferPointer { b in
                    vDSP_distancesq(
                        a.baseAddress! + (row - radius) * width, 1,
                        b.baseAddress! + (otherRow - radius) * width, 1,
                        &sum, vDSP_Length(count)
                    )
                }
            }
            return sum / Float(count)
        }

        private struct Anchor {
            let row: Int
            let strength: Float
        }

        // One moving edge per band. Blank space, static controls and unchanged text
        // must not vote for a scroll, even when most of the frame is white.
        private func anchors(comparedTo previous: GrayFrame, margin: Int) -> [Anchor] {
            let band = max(3, height / 64)
            var anchors: [Anchor] = []
            for start in stride(from: margin, to: height - margin, by: band) {
                var best = Anchor(row: start, strength: 4)
                for row in start..<min(start + band, height - margin) {
                    let contrast = difference(at: row - 1, from: self, at: row + 1, radius: 0)
                    guard contrast > best.strength else { continue }
                    let change = difference(at: row, from: previous, at: row, radius: 1)
                    let strength = min(contrast, change)
                    if strength > best.strength { best = Anchor(row: row, strength: strength) }
                }
                if best.strength > 4 { anchors.append(best) }
            }
            return anchors
        }

        func match(previous: GrayFrame) -> (shift: Int, seam: Int)? {
            guard height >= 20 else { return nil }
            let radius = min(7, max(1, height / 32))
            let anchors = anchors(comparedTo: previous, margin: radius)
            guard anchors.count >= 3, let first = anchors.first, let last = anchors.last else { return nil }
            // Limit both sides of the comparison to the moving portion of the frame.
            let start = max(radius, first.row - radius)
            let end = min(height - radius, last.row + radius + 1)

            // Include reverse motion in the search so it cannot masquerade as a
            // shorter forward scroll on a list with regularly spaced rows.
            let limit = min(height * 3 / 4, end - start - 1)
            var best: (shift: Int, seam: Int, score: Float) = (0, 0, 0)
            var runnerUp: Float = 0
            for shift in -limit...limit where shift != 0 {
                let overlap = max(start, start - shift)..<min(end, end - shift)
                var count = 0
                var support: Float = 0
                for anchor in anchors where overlap.contains(anchor.row) {
                    count += 1
                    let error = difference(at: anchor.row, from: previous, at: anchor.row + shift, radius: 1)
                    support += max(0, 1 - error / anchor.strength)
                }
                guard count >= 3, support > 0.3 * Float(count) else { continue }

                // Identical baselines and separators often match several shifts. Check
                // a taller neighborhood for the actual glyphs and cut at a verified
                // match near the middle, well away from sticky headers and footers.
                let middle = overlap.lowerBound + overlap.count / 2
                var seam = 0
                var evidence: Float = 0
                for anchor in anchors where overlap.contains(anchor.row) {
                    let error = difference(at: anchor.row, from: previous, at: anchor.row + shift, radius: radius)
                    let agreement = 1 / (1 + error / 4)
                    evidence += agreement
                    if agreement > 0.5 && abs(anchor.row - middle) < abs(seam - middle) {
                        seam = anchor.row
                    }
                }
                let score = evidence / Float(count)
                if score > best.score {
                    runnerUp = best.score
                    best = (shift, seam, score)
                } else {
                    runnerUp = max(runnerUp, score)
                }
            }
            // Wait for another frame when the displacement is ambiguous.
            guard best.shift > 0, best.seam > 0, best.score > 0.5, runnerUp < best.score * 0.8 else { return nil }
            return (best.shift, best.seam)
        }
    }
}

final class LongShotController: NSObject {
    private var targetRect: CGRect = .zero
    private var targetScreen: NSScreen?
    private var targetDisplayID: CGDirectDisplayID = 0
    private var targetScreenFrame: CGRect = .zero
    private var dpiScale: CGFloat = 2.0
    private var sourceApp: SourceAppInfo?

    lazy var pasteboardService: PasteboardService = .shared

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

    func start(
        screenRect: CGRect, initialImage: CGImage, screen: NSScreen, dpiScale: CGFloat,
        document: AnnotationDocument = AnnotationDocument(),
        sourceApp: SourceAppInfo? = nil
    ) {
        stopAndCleanup()

        self.targetRect = screenRect.integral
        self.targetScreen = screen
        self.targetDisplayID = CaptureGeometry.screenDisplayID(for: screen)
        self.targetScreenFrame = screen.frame
        self.dpiScale = max(1.0, dpiScale)
        self.sourceApp = sourceApp
        if !document.isEmpty {
            stitcher.renderFirstFrame = { image in
                AnnotationRenderer().renderCompositeCGImage(baseImage: image, dpiScale: dpiScale, document: document)
            }
        }
        guard stitcher.ingest(frame: initialImage), let preview = stitcher.makeStitchedImage() else {
            stopAndCleanup()
            return
        }

        buildBorderOverlay(around: self.targetRect, on: screen)
        buildControlBar(beside: self.targetRect, on: screen, initialPreview: preview)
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
        let resolvedSourceApp = sourceApp ?? FrontmostAppTracker.shared.snapshotCurrentExternalApp()
        pasteboardService.copyCGImageToClipboard(
            final,
            dpiScale: scale,
            alsoAutoSaveIfEnabled: true,
            sourceApp: resolvedSourceApp
        )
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
        let resolvedSourceApp = sourceApp ?? FrontmostAppTracker.shared.snapshotCurrentExternalApp()
        let payload = CapturedPinPayload(
            baseImage: final,
            compositeImage: final,
            dpiScale: dpiScale,
            document: AnnotationDocument(),
            screenFrame: pinFrame,
            sourceApp: resolvedSourceApp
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
        sourceApp = nil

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
