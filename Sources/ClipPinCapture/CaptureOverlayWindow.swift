import AppKit
import CoreGraphics
import ClipPinCore
import ClipPinAnnotation

protocol CaptureOverlayDelegate: AnyObject {
    func overlayDidHoverWindow(_ windowRect: CGRect?, on panel: CaptureOverlayPanel, atLocalPoint point: CGPoint)
    func overlayDidMoveCursor(toLocalPoint point: CGPoint, on panel: CaptureOverlayPanel)
    func overlayDidStartNewSelection(on panel: CaptureOverlayPanel)
    func overlayDidCompleteSelection(_ localRect: CGRect, on panel: CaptureOverlayPanel)
    func overlayDidUpdateSelectionGeometry(_ localRect: CGRect, on panel: CaptureOverlayPanel, finished: Bool)
    func overlayDidRequestDoubleClickCopy(on panel: CaptureOverlayPanel)
}

final class CaptureOverlayPanel: NSPanel {
    let snapshot: DisplayCaptureSnapshot
    let overlayView: CaptureOverlayView

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    init(snapshot: DisplayCaptureSnapshot, mode: CaptureMode, delegate: CaptureOverlayDelegate) {
        self.snapshot = snapshot
        self.overlayView = CaptureOverlayView(
            frame: NSRect(origin: .zero, size: snapshot.frame.size),
            snapshot: snapshot,
            mode: mode
        )
        self.overlayView.delegate = delegate

        super.init(
            contentRect: snapshot.frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        self.overlayView.ownerPanel = self
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .screenSaver
        acceptsMouseMovedEvents = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        contentView = overlayView
        setFrame(snapshot.frame, display: true)
    }

    func teardown() {
        orderOut(nil)
        overlayView.teardown()
        contentView = nil
    }
}

final class CaptureOverlayView: NSView {
    enum Phase {
        case hover
        case draggingNew
        case editing
    }

    private enum DragOperation {
        case none
        case creating(anchor: CGPoint)
        case resizing(handle: ResizeHandle, startRect: CGRect, startPoint: CGPoint)
        case moving(startRect: CGRect, startPoint: CGPoint)
    }

    let snapshot: DisplayCaptureSnapshot
    let mode: CaptureMode
    weak var delegate: CaptureOverlayDelegate?
    weak var ownerPanel: CaptureOverlayPanel?

    private(set) var phase: Phase = .hover
    private(set) var hoverLocalRect: CGRect?
    private(set) var selectionLocalRect: CGRect?
    private var dragOp: DragOperation = .none
    private var lastCursorLocalPoint: CGPoint = .zero
    private var lastSampledColor: SampledColor = SampledColor(r: 0, g: 0, b: 0)
    var isSpaceHeld: Bool = false {
        didSet { updateCursor(at: lastCursorLocalPoint) }
    }

    private let magnifierView = MagnifierHUDView(frame: NSRect(origin: .zero, size: MagnifierHUDView.hudSize))
    private weak var mountedCanvasView: NSView?
    private weak var mountedToolbarView: NSView?
    private var toolbarFrameObserver: NSObjectProtocol?
    private var windowSnapshots: [WindowSnapshot] = []
    private var trackingArea: NSTrackingArea?

    var currentSampledColor: SampledColor { lastSampledColor }
    var currentCursorLocalPoint: CGPoint { lastCursorLocalPoint }

    var activeSelectionAppKitRect: CGRect? {
        guard let local = selectionLocalRect else { return nil }
        return local.offsetBy(dx: snapshot.frame.origin.x, dy: snapshot.frame.origin.y)
    }

    init(frame: NSRect, snapshot: DisplayCaptureSnapshot, mode: CaptureMode) {
        self.snapshot = snapshot
        self.mode = mode
        super.init(frame: frame)
        wantsLayer = true
        magnifierView.isHidden = true
        addSubview(magnifierView)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .activeAlways, .inVisibleRect, .cursorUpdate],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    func setWindowSnapshots(_ windows: [WindowSnapshot]) {
        self.windowSnapshots = windows
    }

    func seedHover(atLocalPoint local: CGPoint) {
        lastCursorLocalPoint = local
        guard phase == .hover else { return }
        hoverLocalRect = detectWindowRect(atLocalPoint: local)
        updateMagnifier(at: local, useRGBFormat: AppSettings.shared.colorFormatIsRGB)
        NSCursor.crosshair.set()
        needsDisplay = true
    }

    func hideMagnifierAndHover() {
        if phase == .hover {
            hoverLocalRect = nil
            magnifierView.isHidden = true
            needsDisplay = true
        }
    }

    func refreshMagnifier(useRGBFormat: Bool) {
        guard !magnifierView.isHidden else { return }
        updateMagnifier(at: lastCursorLocalPoint, useRGBFormat: useRGBFormat)
    }

    func clearSelectionBackToHover() {
        unmountAnnotationViews()
        selectionLocalRect = nil
        dragOp = .none
        phase = .hover
        hoverLocalRect = detectWindowRect(atLocalPoint: lastCursorLocalPoint)
        updateMagnifier(at: lastCursorLocalPoint, useRGBFormat: AppSettings.shared.colorFormatIsRGB)
        needsDisplay = true
    }

    func mountAnnotation(canvasView: NSView, toolbarView: NSView) {
        unmountAnnotationViews()
        guard let sel = selectionLocalRect else { return }

        canvasView.frame = sel
        addSubview(canvasView, positioned: .below, relativeTo: magnifierView)
        mountedCanvasView = canvasView

        toolbarView.postsFrameChangedNotifications = true
        addSubview(toolbarView, positioned: .above, relativeTo: canvasView)
        mountedToolbarView = toolbarView
        positionToolbarSmartly()

        toolbarFrameObserver = NotificationCenter.default.addObserver(
            forName: NSView.frameDidChangeNotification,
            object: toolbarView,
            queue: .main
        ) { [weak self] _ in
            self?.positionToolbarSmartly()
        }

        magnifierView.isHidden = true
        needsDisplay = true
    }

    func unmountAnnotationViews() {
        if let obs = toolbarFrameObserver {
            NotificationCenter.default.removeObserver(obs)
            toolbarFrameObserver = nil
        }
        mountedCanvasView?.removeFromSuperview()
        mountedCanvasView = nil
        mountedToolbarView?.removeFromSuperview()
        mountedToolbarView = nil
    }

    func positionToolbarSmartly() {
        guard let toolbar = mountedToolbarView, let sel = selectionLocalRect else { return }
        toolbar.layoutSubtreeIfNeeded()
        var size = toolbar.fittingSize
        if size.width < 10 || size.height < 10 {
            size = toolbar.bounds.size
        }
        let maxW = max(120, bounds.width - 16)
        size.width = min(size.width, maxW)

        let gap: CGFloat = 8
        let margin: CGFloat = 8

        var x = sel.maxX - size.width
        x = min(max(x, bounds.minX + margin), bounds.maxX - size.width - margin)

        let belowY = sel.minY - gap - size.height
        let aboveY = sel.maxY + gap
        let y: CGFloat
        if belowY >= bounds.minY + margin {
            y = belowY
        } else if aboveY + size.height <= bounds.maxY - margin {
            y = aboveY
        } else {
            // Full-height capture: neatly float inside the bottom edge of selection.
            y = max(bounds.minY + margin, sel.minY + gap)
        }

        let targetFrame = CGRect(x: round(x), y: round(y), width: round(size.width), height: round(size.height))
        if toolbar.frame.integral != targetFrame.integral {
            toolbar.frame = targetFrame
        }
    }

    func applySelectionRect(_ newRect: CGRect, notifyFinished: Bool) {
        let clamped = CaptureGeometry.clampRect(newRect, to: bounds)
        selectionLocalRect = clamped
        mountedCanvasView?.frame = clamped
        positionToolbarSmartly()
        needsDisplay = true
        if let panel = ownerPanel {
            delegate?.overlayDidUpdateSelectionGeometry(clamped, on: panel, finished: notifyFinished)
        }
    }

    func nudgeSelection(dxPixels: CGFloat, dyPixels: CGFloat) {
        guard phase == .editing, let current = selectionLocalRect else { return }
        let scale = max(1.0, snapshot.scaleFactor)
        let moved = current.offsetBy(dx: dxPixels / scale, dy: dyPixels / scale)
        applySelectionRect(moved, notifyFinished: true)
    }

    func teardown() {
        unmountAnnotationViews()
        windowSnapshots.removeAll()
        magnifierView.clearImageBuffer()
        if let existing = trackingArea {
            removeTrackingArea(existing)
            trackingArea = nil
        }
    }

    func isPointInToolbar(_ pointInWindow: CGPoint) -> Bool {
        guard let toolbar = mountedToolbarView, !toolbar.isHidden else { return false }
        let local = convert(pointInWindow, from: nil)
        return toolbar.frame.contains(local)
    }

    func isPointInSelection(_ pointInWindow: CGPoint) -> Bool {
        guard let sel = selectionLocalRect else { return false }
        let local = convert(pointInWindow, from: nil)
        return sel.contains(local)
    }

    // Intercept clicks on toolbar, resize handles, Space-panning, and border band before annotation canvas sees them.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard bounds.contains(point) else { return nil }
        let local = convert(point, from: superview)

        if let toolbar = mountedToolbarView, !toolbar.isHidden, toolbar.frame.contains(local) {
            return toolbar.hitTest(toolbar.convert(local, from: self)) ?? toolbar
        }

        if phase == .editing, let sel = selectionLocalRect {
            if isSpaceHeld && sel.contains(local) {
                return self
            }
            if hitTestHandle(at: local, for: sel) != nil {
                return self
            }
            if isOnMoveBorderBand(point: local, rect: sel) {
                return self
            }
            if let canvas = mountedCanvasView, canvas.frame.contains(local) {
                return canvas.hitTest(canvas.convert(local, from: self)) ?? canvas
            }
        }
        return self
    }

    override func mouseMoved(with event: NSEvent) {
        let local = convert(event.locationInWindow, from: nil)
        lastCursorLocalPoint = local
        if let panel = ownerPanel {
            delegate?.overlayDidMoveCursor(toLocalPoint: local, on: panel)
        }

        if phase == .hover {
            let detected = detectWindowRect(atLocalPoint: local)
            hoverLocalRect = detected
            updateMagnifier(at: local, useRGBFormat: AppSettings.shared.colorFormatIsRGB)
            NSCursor.crosshair.set()
            needsDisplay = true
        } else {
            updateCursor(at: local)
        }
    }

    override func mouseDown(with event: NSEvent) {
        let local = convert(event.locationInWindow, from: nil)
        lastCursorLocalPoint = local

        if phase == .hover {
            if let panel = ownerPanel {
                delegate?.overlayDidStartNewSelection(on: panel)
            }
            dragOp = .creating(anchor: local)
            selectionLocalRect = CGRect(origin: local, size: .zero)
            return
        }

        if phase == .editing, let sel = selectionLocalRect {
            if event.clickCount == 2 && sel.contains(local) && !isSpaceHeld {
                if let panel = ownerPanel {
                    delegate?.overlayDidRequestDoubleClickCopy(on: panel)
                }
                return
            }
            if isSpaceHeld && sel.contains(local) {
                dragOp = .moving(startRect: sel, startPoint: local)
                NSCursor.closedHand.set()
                return
            }
            if let handle = hitTestHandle(at: local, for: sel) {
                dragOp = .resizing(handle: handle, startRect: sel, startPoint: local)
                handle.cursor.set()
                return
            }
            if isOnMoveBorderBand(point: local, rect: sel) {
                dragOp = .moving(startRect: sel, startPoint: local)
                NSCursor.closedHand.set()
                return
            }
        }
    }

    override func mouseDragged(with event: NSEvent) {
        let local = convert(event.locationInWindow, from: nil)
        lastCursorLocalPoint = local

        switch dragOp {
        case .creating(let anchor):
            let rect = CaptureGeometry.normalizedRect(from: anchor, to: local, within: bounds)
            if rect.width >= 3 || rect.height >= 3 {
                phase = .draggingNew
            }
            selectionLocalRect = rect
            updateMagnifier(at: local, useRGBFormat: AppSettings.shared.colorFormatIsRGB)
            needsDisplay = true

        case .resizing(let handle, let startRect, let startPoint):
            let delta = CGPoint(x: local.x - startPoint.x, y: local.y - startPoint.y)
            let updated = handle.resizedRect(from: startRect, delta: delta, bounds: bounds)
            applySelectionRect(updated, notifyFinished: false)
            handle.cursor.set()

        case .moving(let startRect, let startPoint):
            let dx = local.x - startPoint.x
            let dy = local.y - startPoint.y
            let moved = startRect.offsetBy(dx: dx, dy: dy)
            applySelectionRect(moved, notifyFinished: false)
            NSCursor.closedHand.set()

        case .none:
            break
        }
    }

    override func mouseUp(with event: NSEvent) {
        let local = convert(event.locationInWindow, from: nil)
        lastCursorLocalPoint = local

        switch dragOp {
        case .creating(let anchor):
            let dragged = CaptureGeometry.normalizedRect(from: anchor, to: local, within: bounds)
            dragOp = .none
            let chosen: CGRect
            if dragged.width >= 4 && dragged.height >= 4 {
                chosen = dragged.integral
            } else if let hovered = hoverLocalRect, hovered.width >= 4 && hovered.height >= 4 {
                chosen = hovered.integral
            } else {
                chosen = bounds
            }
            selectionLocalRect = chosen.intersection(bounds)
            phase = .editing
            hoverLocalRect = nil
            magnifierView.isHidden = true
            needsDisplay = true
            if let sel = selectionLocalRect, let panel = ownerPanel {
                delegate?.overlayDidCompleteSelection(sel, on: panel)
            }

        case .resizing:
            dragOp = .none
            if let sel = selectionLocalRect {
                applySelectionRect(sel, notifyFinished: true)
            }
            updateCursor(at: local)

        case .moving:
            dragOp = .none
            if let sel = selectionLocalRect {
                applySelectionRect(sel, notifyFinished: true)
            }
            updateCursor(at: local)

        case .none:
            break
        }
    }

    private func updateCursor(at local: CGPoint) {
        guard phase == .editing, let sel = selectionLocalRect else {
            NSCursor.crosshair.set()
            return
        }
        if isSpaceHeld && sel.contains(local) {
            NSCursor.openHand.set()
        } else if let handle = hitTestHandle(at: local, for: sel) {
            handle.cursor.set()
        } else if isOnMoveBorderBand(point: local, rect: sel) {
            NSCursor.openHand.set()
        } else {
            NSCursor.arrow.set()
        }
    }

    private func hitTestHandle(at point: CGPoint, for rect: CGRect) -> ResizeHandle? {
        let hitRadius: CGFloat = 10
        for handle in ResizeHandle.allCases {
            let anchor = handle.anchorPoint(in: rect)
            if hypot(point.x - anchor.x, point.y - anchor.y) <= hitRadius {
                return handle
            }
        }
        return nil
    }

    private func isOnMoveBorderBand(point: CGPoint, rect: CGRect) -> Bool {
        let outer = rect.insetBy(dx: -6, dy: -6)
        let inner = rect.insetBy(dx: 6, dy: 6)
        return outer.contains(point) && !inner.contains(point)
    }

    private func detectWindowRect(atLocalPoint local: CGPoint) -> CGRect? {
        let globalPoint = CGPoint(x: local.x + snapshot.frame.origin.x, y: local.y + snapshot.frame.origin.y)
        for win in windowSnapshots {
            if win.appKitFrame.contains(globalPoint) {
                let intersected = win.appKitFrame.intersection(snapshot.frame)
                if intersected.width >= 10 && intersected.height >= 10 {
                    return intersected.offsetBy(dx: -snapshot.frame.origin.x, dy: -snapshot.frame.origin.y)
                }
            }
        }
        return bounds
    }

    private func updateMagnifier(at local: CGPoint, useRGBFormat: Bool) {
        let scale = max(1.0, snapshot.scaleFactor)
        let pixelPos = CGPoint(
            x: min(max(floor(local.x * scale), 0), CGFloat(max(0, snapshot.image.width - 1))),
            y: min(max(floor((bounds.height - local.y) * scale), 0), CGFloat(max(0, snapshot.image.height - 1)))
        )

        let selPixelSize: CGSize?
        if phase == .draggingNew, let sel = selectionLocalRect {
            selPixelSize = CGSize(width: sel.width * scale, height: sel.height * scale)
        } else if let hovered = hoverLocalRect {
            selPixelSize = CGSize(width: hovered.width * scale, height: hovered.height * scale)
        } else {
            selPixelSize = nil
        }

        if let sampled = CaptureImageHelper.samplePatch(
            from: snapshot.image,
            atLocalPoint: local,
            screenFrame: snapshot.frame,
            gridSize: MagnifierHUDView.gridSize
        ) {
            lastSampledColor = sampled.centerColor
            magnifierView.update(
                patchImage: sampled.patchImage,
                cursorPixelPos: pixelPos,
                selectionPixelSize: selPixelSize,
                sampledColor: sampled.centerColor,
                useRGBFormat: useRGBFormat
            )
        }

        magnifierView.frame = MagnifierHUDView.suggestedFrame(aroundLocalPoint: local, in: bounds)
        magnifierView.isHidden = false
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        // 1. Frozen full-screen Retina image
        ctx.interpolationQuality = .none
        ctx.draw(snapshot.image, in: bounds)

        // 2. Dim outside active cutout using even-odd path
        let activeCutout = selectionLocalRect ?? hoverLocalRect
        ctx.saveGState()
        let dimPath = CGMutablePath()
        dimPath.addRect(bounds)
        if let cutout = activeCutout, cutout.width >= 2, cutout.height >= 2 {
            dimPath.addRect(cutout)
        }
        ctx.addPath(dimPath)
        ctx.setFillColor(red: 0.0, green: 0.0, blue: 0.0, alpha: 0.44)
        ctx.fillPath(using: .evenOdd)
        ctx.restoreGState()

        // 3. Selection / hover border, size pill, and 8 resize handles
        guard let cutout = activeCutout, cutout.width >= 2, cutout.height >= 2 else { return }
        let accent = NSColor.controlAccentColor.usingColorSpace(.sRGB) ?? NSColor(calibratedRed: 0.16, green: 0.56, blue: 1.0, alpha: 1.0)

        ctx.saveGState()
        if phase == .hover {
            ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.35).cgColor)
            ctx.setLineWidth(3.6)
            ctx.stroke(cutout.insetBy(dx: 0.8, dy: 0.8))
            ctx.setStrokeColor(accent.cgColor)
            ctx.setLineWidth(2.2)
            ctx.stroke(cutout.insetBy(dx: 0.8, dy: 0.8))
        } else {
            ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.38).cgColor)
            ctx.setLineWidth(2.8)
            ctx.stroke(cutout)
            ctx.setStrokeColor(accent.cgColor)
            ctx.setLineWidth(1.6)
            ctx.stroke(cutout)
        }
        ctx.restoreGState()

        // Size badge (in native pixels) above selection (or inside top-left if near screen top)
        let scale = max(1.0, snapshot.scaleFactor)
        let pxW = Int(round(cutout.width * scale))
        let pxH = Int(round(cutout.height * scale))
        drawSizeBadge(text: "\(pxW) × \(pxH)", for: cutout, in: ctx)

        // 8 resize handles when in editing mode
        if phase == .editing {
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: -1), blur: 3, color: NSColor.black.withAlphaComponent(0.35).cgColor)
            for handle in ResizeHandle.allCases {
                let p = handle.anchorPoint(in: cutout)
                let handleRect = CGRect(x: p.x - 4.5, y: p.y - 4.5, width: 9, height: 9)
                ctx.setFillColor(NSColor.white.cgColor)
                ctx.fillEllipse(in: handleRect)
                ctx.setStrokeColor(accent.cgColor)
                ctx.setLineWidth(1.6)
                ctx.strokeEllipse(in: handleRect)
            }
            ctx.restoreGState()
        }
    }

    private func drawSizeBadge(text: String, for rect: CGRect, in ctx: CGContext) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold),
            .foregroundColor: NSColor.white
        ]
        let textSize = (text as NSString).size(withAttributes: attrs)
        let pillW = ceil(textSize.width) + 14
        let pillH: CGFloat = 22

        let x = min(max(rect.minX, bounds.minX + 6), bounds.maxX - pillW - 6)
        let y: CGFloat
        if rect.maxY + 6 + pillH <= bounds.maxY - 4 {
            y = rect.maxY + 6
        } else {
            y = max(bounds.minY + 6, rect.maxY - 6 - pillH)
        }
        let pillRect = CGRect(x: round(x), y: round(y), width: pillW, height: pillH)

        let path = NSBezierPath(roundedRect: pillRect, xRadius: 5, yRadius: 5)
        NSColor(calibratedRed: 0.08, green: 0.09, blue: 0.12, alpha: 0.85).setFill()
        path.fill()
        NSColor(white: 1.0, alpha: 0.18).setStroke()
        path.lineWidth = 0.75
        path.stroke()

        (text as NSString).draw(
            at: NSPoint(x: pillRect.minX + 7, y: pillRect.minY + (pillH - textSize.height) / 2),
            withAttributes: attrs
        )
    }
}
