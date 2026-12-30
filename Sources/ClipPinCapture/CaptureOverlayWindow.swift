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
    func overlayDidRightClick(atLocalPoint point: CGPoint, on panel: CaptureOverlayPanel)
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

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .rightMouseDown:
            overlayView.rightMouseDown(with: event)
            return
        case .rightMouseDragged, .rightMouseUp:
            return
        default:
            super.sendEvent(event)
        }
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
        case creating(anchor: CGPoint, lastPoint: CGPoint)
        case resizing(handle: ResizeHandle, startRect: CGRect, startPoint: CGPoint)
        case moving(startRect: CGRect, startPoint: CGPoint)
    }

    let snapshot: DisplayCaptureSnapshot
    let mode: CaptureMode
    weak var delegate: CaptureOverlayDelegate?
    weak var ownerPanel: CaptureOverlayPanel?

    private(set) var phase: Phase = .hover
    private(set) var hoveredWindow: WindowSnapshot?
    private(set) var hoverLocalRect: CGRect?
    private(set) var selectionLocalRect: CGRect?
    private(set) var selectionOrigin: CaptureSelectionOrigin?
    private var dragOp: DragOperation = .none
    private var activeModifiers: NSEvent.ModifierFlags = []
    private var lastCursorLocalPoint: CGPoint = .zero
    private var lastSampledColor: SampledColor = SampledColor(r: 0, g: 0, b: 0)
    private var heldMoveKeyCode: UInt16? {
        didSet {
            if heldMoveKeyCode != oldValue { updateCursor(at: lastCursorLocalPoint) }
        }
    }
    var isMoveKeyHeld: Bool { heldMoveKeyCode != nil }

    private let chromeView = SelectionChromeOverlayView(frame: .zero)
    private let magnifierView = MagnifierHUDView(frame: NSRect(origin: .zero, size: MagnifierHUDView.hudSize))
    private weak var mountedCanvasView: NSView?
    private weak var mountedToolbarView: NSView?
    private var toolbarFrameObserver: NSObjectProtocol?
    private var isPositioningToolbar = false
    private var windowSnapshots: [WindowSnapshot] = []
    private var trackingArea: NSTrackingArea?

    override var needsDisplay: Bool {
        get { super.needsDisplay }
        set {
            super.needsDisplay = newValue
            // In a live panel AppKit can mark the layer dirty while the view's
            // getter still returns false. Forward the request, not the getter.
            if newValue {
                chromeView.needsDisplay = true
            }
        }
    }

    var currentSampledColor: SampledColor { lastSampledColor }
    var currentCursorLocalPoint: CGPoint { lastCursorLocalPoint }

    var isActivelyDraggingSelection: Bool {
        if case .none = dragOp { return false }
        return true
    }

    var safeVisibleBoundsOverride: CGRect?

    /// Safe display region in overlay-local coordinates (strictly clearing Menu Bar, MacBook Notch, and Dock).
    var safeVisibleBounds: CGRect {
        if let overrideRect = safeVisibleBoundsOverride {
            let clamped = overrideRect.intersection(bounds)
            if !clamped.isNull && clamped.width >= 80 && clamped.height >= 80 {
                return clamped
            }
        }
        return CaptureGeometry.safeLocalBounds(
            for: snapshot.screen,
            screenFrame: snapshot.frame,
            overlayBounds: bounds
        )
    }

    var activeSelectionAppKitRect: CGRect? {
        guard let local = selectionLocalRect else { return nil }
        return local.offsetBy(dx: snapshot.frame.origin.x, dy: snapshot.frame.origin.y)
    }

    init(frame: NSRect, snapshot: DisplayCaptureSnapshot, mode: CaptureMode) {
        self.snapshot = snapshot
        self.mode = mode
        super.init(frame: frame)
        wantsLayer = true
        chromeView.frame = bounds
        chromeView.autoresizingMask = [.width, .height]
        chromeView.ownerOverlay = self
        addSubview(chromeView)
        magnifierView.isHidden = true
        addSubview(magnifierView, positioned: .above, relativeTo: chromeView)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var acceptsFirstResponder: Bool { true }

    // A modifier can be released before the main key. AppKit can also omit the
    // key-up for Command combinations, so either release ends the gesture.
    func handleSelectionMoveKey(_ event: NSEvent, combo: KeyCombo) -> Bool {
        switch event.type {
        case .keyUp:
            guard heldMoveKeyCode == event.keyCode else { return false }
            heldMoveKeyCode = nil
            return true
        case .flagsChanged:
            if !event.modifierFlags.isSuperset(of: combo.nsEventModifierFlags) {
                heldMoveKeyCode = nil
            }
            return false
        case .keyDown:
            guard isActivelyDraggingSelection || phase == .editing else { return false }
            // Keep Shift/Option constraints usable while panning a new selection with Space.
            let constrainedSpace = isActivelyDraggingSelection && combo == LocalShortcutAction.captureMoveSelection.defaultCombo
                && event.keyCode == combo.keyCode && event.modifierFlags.intersection([.command, .control]).isEmpty
            guard combo.matches(event) || constrainedSpace else { return false }
            if !event.isARepeat { heldMoveKeyCode = event.keyCode }
            return true
        default:
            return false
        }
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

    override func cursorUpdate(with event: NSEvent) {
        let local = convert(event.locationInWindow, from: nil)
        updateCursor(at: local, allowCanvasPassThrough: true)
    }

    func setWindowSnapshots(_ windows: [WindowSnapshot]) {
        self.windowSnapshots = windows
    }

    func seedHover(atLocalPoint local: CGPoint) {
        lastCursorLocalPoint = local
        guard phase == .hover else { return }
        let detected = detectWindow(atLocalPoint: local)
        hoveredWindow = detected.window
        hoverLocalRect = detected.localRect
        updateMagnifier(at: local, useRGBFormat: AppSettings.shared.colorFormatIsRGB)
        NSCursor.crosshair.set()
        needsDisplay = true
    }

    func hideMagnifierAndHover() {
        if phase == .hover {
            hoveredWindow = nil
            hoverLocalRect = nil
            magnifierView.isHidden = true
            needsDisplay = true
        }
    }

    func refreshMagnifier(useRGBFormat: Bool) {
        guard !magnifierView.isHidden else { return }
        updateMagnifier(at: lastCursorLocalPoint, useRGBFormat: useRGBFormat)
    }

    func handleModifierFlagsChanged(_ flags: NSEvent.ModifierFlags) {
        activeModifiers = flags.intersection(.deviceIndependentFlagsMask)

        switch dragOp {
        case .creating(let anchor, _):
            guard !isMoveKeyHeld else { break }
            let rect = CaptureGeometry.selectionRect(
                from: anchor,
                to: lastCursorLocalPoint,
                within: bounds,
                constrainSquare: activeModifiers.contains(.shift),
                expandFromCenter: activeModifiers.contains(.option)
            )
            selectionLocalRect = rect
            updateMagnifier(at: lastCursorLocalPoint, useRGBFormat: AppSettings.shared.colorFormatIsRGB)
            needsDisplay = true

        case .resizing(let handle, let startRect, let startPoint):
            let delta = CGPoint(x: lastCursorLocalPoint.x - startPoint.x, y: lastCursorLocalPoint.y - startPoint.y)
            let updated = handle.resizedRect(
                from: startRect,
                delta: delta,
                bounds: bounds,
                preserveAspect: activeModifiers.contains(.shift)
            )
            applySelectionRect(updated, notifyFinished: false)

        case .moving, .none:
            break
        }
    }

    func clearSelectionBackToHover() {
        heldMoveKeyCode = nil
        unmountAnnotationViews()
        selectionLocalRect = nil
        selectionOrigin = nil
        dragOp = .none
        phase = .hover
        let detected = detectWindow(atLocalPoint: lastCursorLocalPoint)
        hoveredWindow = detected.window
        hoverLocalRect = detected.localRect
        updateMagnifier(at: lastCursorLocalPoint, useRGBFormat: AppSettings.shared.colorFormatIsRGB)
        NSCursor.crosshair.set()
        needsDisplay = true
    }

    func mountAnnotation(canvasView: NSView, toolbarView: NSView) {
        unmountAnnotationViews()
        guard let sel = selectionLocalRect else { return }

        canvasView.frame = sel
        // Place canvas BELOW chromeView so 8×8 circular handles, selection frame, and
        // Notch-safe flipped dimensions pill always render crisply over canvas edges!
        addSubview(canvasView, positioned: .below, relativeTo: chromeView)
        mountedCanvasView = canvasView

        toolbarView.postsFrameChangedNotifications = true
        addSubview(toolbarView, positioned: .above, relativeTo: chromeView)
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
        restoreCanvasFirstResponderIfAppropriate()
    }

    private func restoreCanvasFirstResponderIfAppropriate() {
        guard phase == .editing, let panel = ownerPanel, let canvas = mountedCanvasView else { return }
        if let responder = panel.firstResponder as? NSTextView, responder.isEditable {
            return
        }
        panel.makeFirstResponder(canvas)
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
        guard !isPositioningToolbar, let toolbar = mountedToolbarView, let sel = selectionLocalRect else { return }
        // Setting the frame below posts a synchronous frame-change notification.
        isPositioningToolbar = true
        defer { isPositioningToolbar = false }
        toolbar.layoutSubtreeIfNeeded()

        let intrinsic = toolbar.intrinsicContentSize
        var size: NSSize
        if intrinsic.width != NSView.noIntrinsicMetric && intrinsic.height != NSView.noIntrinsicMetric &&
            intrinsic.width >= 40 && intrinsic.height >= 24 {
            size = intrinsic
        } else {
            size = toolbar.fittingSize
            if size.width < 40 || size.height < 24 {
                size = toolbar.bounds.size
            }
        }

        let safe = safeVisibleBounds
        let margin: CGFloat = 12
        let gap: CGFloat = 13
        let fullInset: CGFloat = 16

        // Scale the whole toolbar on narrow displays so its trailing buttons
        // remain visible and AppKit converts clicks into the same logical bounds.
        let contentSize = size
        let maxW = max(1, safe.width - margin * 2)
        if size.width > maxW {
            size.height *= maxW / size.width
            size.width = maxW
        }

        // Center horizontally on selection midpoint (clamped within safeVisibleBounds),
        // falling back to clean bottom-right safe inset on full-screen / tall selections.
        var x = sel.midX - size.width * 0.5
        x = min(max(x, safe.minX + margin), safe.maxX - size.width - margin)

        let belowY = sel.minY - gap - size.height
        let aboveY = sel.maxY + gap
        let badgeFrame = computedDimensionsPillFrame(for: sel, in: safe)

        let y: CGFloat
        if belowY >= safe.minY + margin {
            y = min(belowY, safe.maxY - size.height - margin)
        } else if aboveY + size.height <= safe.maxY - margin {
            let candidateAbove = CGRect(x: x, y: aboveY, width: size.width, height: size.height)
            if candidateAbove.intersects(badgeFrame.insetBy(dx: -6, dy: -4)) {
                let aboveBadgeY = badgeFrame.maxY + 8
                if aboveBadgeY + size.height <= safe.maxY - margin {
                    y = aboveBadgeY
                } else {
                    x = min(sel.maxX - size.width - fullInset, safe.maxX - size.width - fullInset)
                    x = max(x, safe.minX + margin)
                    y = min(max(sel.minY + fullInset, safe.minY + fullInset), safe.maxY - size.height - margin)
                }
            } else {
                y = aboveY
            }
        } else {
            // Full-screen or tall selection: neatly inset inside bottom-right of safeVisibleBounds.
            x = min(sel.maxX - size.width - fullInset, safe.maxX - size.width - fullInset)
            x = max(x, safe.minX + margin)
            y = min(max(sel.minY + fullInset, safe.minY + fullInset), safe.maxY - size.height - margin)
        }

        let targetFrame = CGRect(x: round(x), y: round(y), width: round(size.width), height: round(size.height))
        if toolbar.frame.integral != targetFrame.integral {
            toolbar.frame = targetFrame
        }
        if toolbar.bounds.size != contentSize {
            toolbar.bounds.size = contentSize
            toolbar.needsLayout = true
            toolbar.layoutSubtreeIfNeeded()
        }
    }

    func applySelectionRect(_ newRect: CGRect, notifyFinished: Bool) {
        let clamped = CaptureGeometry.clampRect(newRect, to: bounds)
        selectionLocalRect = clamped
        selectionOrigin = .region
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

    @discardableResult
    func selectFullScreen() -> CGRect {
        dragOp = .none
        hoveredWindow = nil
        hoverLocalRect = nil
        magnifierView.isHidden = true
        let fullRect = bounds
        selectionLocalRect = fullRect
        selectionOrigin = .fullScreen
        phase = .editing
        if let canvas = mountedCanvasView {
            canvas.frame = fullRect
            positionToolbarSmartly()
        }
        updateCursor(at: lastCursorLocalPoint, allowCanvasPassThrough: mountedCanvasView != nil)
        needsDisplay = true
        restoreCanvasFirstResponderIfAppropriate()
        return fullRect
    }

    func refreshCursorAtLastPoint() {
        updateCursor(at: lastCursorLocalPoint, allowCanvasPassThrough: true)
    }

    @discardableResult
    func confirmCurrentHoverSelection() -> CGRect {
        dragOp = .none
        let candidate: CGRect
        let resolvedOrigin: CaptureSelectionOrigin
        if let hovered = hoverLocalRect, hovered.width >= 4, hovered.height >= 4 {
            candidate = hovered.integral
            if let win = hoveredWindow {
                resolvedOrigin = .window(windowID: win.windowID, ownerPID: win.ownerPID, sourceApp: win.sourceApp)
            } else {
                resolvedOrigin = .fullScreen
            }
        } else {
            let detected = detectWindow(atLocalPoint: lastCursorLocalPoint)
            if detected.localRect.width >= 4, detected.localRect.height >= 4 {
                candidate = detected.localRect.integral
                if let win = detected.window {
                    resolvedOrigin = .window(windowID: win.windowID, ownerPID: win.ownerPID, sourceApp: win.sourceApp)
                } else {
                    resolvedOrigin = .fullScreen
                }
            } else {
                candidate = bounds
                resolvedOrigin = .fullScreen
            }
        }
        let chosen = CaptureGeometry.clampRect(candidate.intersection(bounds), to: bounds)
        selectionLocalRect = chosen
        selectionOrigin = resolvedOrigin
        phase = .editing
        hoveredWindow = nil
        hoverLocalRect = nil
        magnifierView.isHidden = true
        updateCursor(at: lastCursorLocalPoint, allowCanvasPassThrough: false)
        needsDisplay = true
        return chosen
    }

    func applySelectionForShowcase(_ rect: CGRect, asActiveDrag: Bool = false) {
        let clamped = CaptureGeometry.clampRect(rect, to: bounds)
        hoveredWindow = nil
        hoverLocalRect = nil
        selectionLocalRect = clamped
        if asActiveDrag {
            phase = .draggingNew
            dragOp = .creating(
                anchor: CGPoint(x: clamped.minX, y: clamped.maxY),
                lastPoint: CGPoint(x: clamped.maxX, y: clamped.minY)
            )
            updateMagnifier(at: CGPoint(x: clamped.maxX, y: clamped.minY), useRGBFormat: false)
        } else {
            phase = .editing
            dragOp = .none
            magnifierView.isHidden = true
        }
        needsDisplay = true
    }

    func teardown() {
        unmountAnnotationViews()
        windowSnapshots.removeAll()
        hoveredWindow = nil
        selectionOrigin = nil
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

    // Intercept clicks on toolbar, resize handles, selection panning, and border band before annotation canvas sees them.
    override func hitTest(_ point: NSPoint) -> NSView? {
        // NSView.hitTest expects its superview's coordinates. Both children share this overlay as their superview.
        let local = convert(point, from: superview)
        guard bounds.contains(local) else { return nil }

        if let toolbar = mountedToolbarView, !toolbar.isHidden, toolbar.frame.contains(local) {
            return toolbar.hitTest(local) ?? toolbar
        }

        if phase == .editing, let sel = selectionLocalRect {
            if isMoveKeyHeld && sel.contains(local) {
                return self
            }
            if hitTestHandle(at: local, for: sel) != nil {
                return self
            }
            if isOnMoveBorderBand(point: local, rect: sel) {
                return self
            }
            if let canvas = mountedCanvasView, canvas.frame.contains(local) {
                return canvas.hitTest(local) ?? canvas
            }
        }
        return self
    }

    override func mouseMoved(with event: NSEvent) {
        let local = convert(event.locationInWindow, from: nil)
        lastCursorLocalPoint = local
        activeModifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

        if let panel = ownerPanel {
            delegate?.overlayDidMoveCursor(toLocalPoint: local, on: panel)
        }

        if phase == .hover {
            let detected = detectWindow(atLocalPoint: local)
            hoveredWindow = detected.window
            hoverLocalRect = detected.localRect
            if let panel = ownerPanel {
                delegate?.overlayDidHoverWindow(detected.localRect, on: panel, atLocalPoint: local)
            }
            updateMagnifier(at: local, useRGBFormat: AppSettings.shared.colorFormatIsRGB)
            NSCursor.crosshair.set()
            needsDisplay = true
        } else {
            updateCursor(at: local, allowCanvasPassThrough: true)
        }
    }

    override func mouseDown(with event: NSEvent) {
        let local = convert(event.locationInWindow, from: nil)
        lastCursorLocalPoint = local
        activeModifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

        if phase == .hover {
            if let panel = ownerPanel {
                delegate?.overlayDidStartNewSelection(on: panel)
            }
            dragOp = .creating(anchor: local, lastPoint: local)
            selectionLocalRect = CGRect(origin: local, size: .zero)
            NSCursor.crosshair.set()
            return
        }

        if phase == .editing, let sel = selectionLocalRect {
            if event.clickCount == 2 && sel.contains(local) && !isMoveKeyHeld {
                if let panel = ownerPanel {
                    delegate?.overlayDidRequestDoubleClickCopy(on: panel)
                }
                return
            }
            if isMoveKeyHeld && sel.contains(local) {
                dragOp = .moving(startRect: sel, startPoint: local)
                NSCursor.closedHand.set()
                needsDisplay = true
                return
            }
            if let handle = hitTestHandle(at: local, for: sel) {
                dragOp = .resizing(handle: handle, startRect: sel, startPoint: local)
                handle.cursor.set()
                needsDisplay = true
                return
            }
            if isOnMoveBorderBand(point: local, rect: sel) {
                dragOp = .moving(startRect: sel, startPoint: local)
                NSCursor.closedHand.set()
                needsDisplay = true
                return
            }
        }
    }

    override func mouseDragged(with event: NSEvent) {
        let local = convert(event.locationInWindow, from: nil)
        lastCursorLocalPoint = local
        activeModifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

        switch dragOp {
        case .creating(var anchor, let lastPoint):
            let rect: CGRect
            if isMoveKeyHeld {
                let dx = local.x - lastPoint.x
                let dy = local.y - lastPoint.y
                let baseRect = selectionLocalRect ?? CGRect(origin: anchor, size: .zero)
                let panned = CaptureGeometry.clampRect(baseRect.offsetBy(dx: dx, dy: dy), to: bounds)
                let actualDX = panned.origin.x - baseRect.origin.x
                let actualDY = panned.origin.y - baseRect.origin.y
                anchor = CGPoint(x: anchor.x + actualDX, y: anchor.y + actualDY)
                rect = panned
                NSCursor.closedHand.set()
            } else {
                rect = CaptureGeometry.selectionRect(
                    from: anchor,
                    to: local,
                    within: bounds,
                    constrainSquare: activeModifiers.contains(.shift),
                    expandFromCenter: activeModifiers.contains(.option)
                )
                NSCursor.crosshair.set()
            }
            dragOp = .creating(anchor: anchor, lastPoint: local)

            if rect.width >= 3 || rect.height >= 3 {
                phase = .draggingNew
            }
            selectionLocalRect = rect
            updateMagnifier(at: local, useRGBFormat: AppSettings.shared.colorFormatIsRGB)
            needsDisplay = true

        case .resizing(let handle, let startRect, let startPoint):
            let delta = CGPoint(x: local.x - startPoint.x, y: local.y - startPoint.y)
            let updated = handle.resizedRect(
                from: startRect,
                delta: delta,
                bounds: bounds,
                preserveAspect: activeModifiers.contains(.shift)
            )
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
        activeModifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

        switch dragOp {
        case .creating(let anchor, let lastPoint):
            let dragged: CGRect
            if isMoveKeyHeld, let current = selectionLocalRect {
                let dx = local.x - lastPoint.x
                let dy = local.y - lastPoint.y
                dragged = CaptureGeometry.clampRect(current.offsetBy(dx: dx, dy: dy), to: bounds)
            } else if local == lastPoint, let current = selectionLocalRect, phase == .draggingNew {
                dragged = current
            } else {
                dragged = CaptureGeometry.selectionRect(
                    from: anchor,
                    to: local,
                    within: bounds,
                    constrainSquare: activeModifiers.contains(.shift),
                    expandFromCenter: activeModifiers.contains(.option)
                )
            }
            dragOp = .none
            let chosen: CGRect
            let origin: CaptureSelectionOrigin
            if dragged.width >= 4 && dragged.height >= 4 {
                chosen = dragged.integral
                origin = .region
            } else if let hovered = hoverLocalRect, hovered.width >= 4 && hovered.height >= 4 {
                chosen = hovered.integral
                if let win = hoveredWindow {
                    origin = .window(windowID: win.windowID, ownerPID: win.ownerPID, sourceApp: win.sourceApp)
                } else {
                    origin = .fullScreen
                }
            } else {
                chosen = bounds
                origin = .fullScreen
            }
            selectionLocalRect = chosen.intersection(bounds)
            selectionOrigin = origin
            phase = .editing
            hoveredWindow = nil
            hoverLocalRect = nil
            magnifierView.isHidden = true
            needsDisplay = true
            updateCursor(at: local, allowCanvasPassThrough: false)
            if let sel = selectionLocalRect, let panel = ownerPanel {
                delegate?.overlayDidCompleteSelection(sel, on: panel)
            }
            restoreCanvasFirstResponderIfAppropriate()

        case .resizing:
            dragOp = .none
            if let sel = selectionLocalRect {
                applySelectionRect(sel, notifyFinished: true)
            }
            updateCursor(at: local, allowCanvasPassThrough: true)
            restoreCanvasFirstResponderIfAppropriate()

        case .moving:
            dragOp = .none
            if let sel = selectionLocalRect {
                applySelectionRect(sel, notifyFinished: true)
            }
            updateCursor(at: local, allowCanvasPassThrough: true)
            restoreCanvasFirstResponderIfAppropriate()

        case .none:
            break
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        let local = convert(event.locationInWindow, from: nil)
        lastCursorLocalPoint = local
        activeModifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

        // Mid-drag right-click cancels the in-progress drag operation cleanly.
        switch dragOp {
        case .creating:
            clearSelectionBackToHover()
            return
        case .resizing(_, let startRect, _), .moving(let startRect, _):
            dragOp = .none
            applySelectionRect(startRect, notifyFinished: true)
            updateCursor(at: local, allowCanvasPassThrough: true)
            restoreCanvasFirstResponderIfAppropriate()
            return
        case .none:
            break
        }

        if let panel = ownerPanel {
            delegate?.overlayDidRightClick(atLocalPoint: local, on: panel)
        }
    }

    private func updateCursor(at local: CGPoint, allowCanvasPassThrough: Bool = true) {
        if case .moving = dragOp {
            NSCursor.closedHand.set()
            return
        }
        if case .resizing(let handle, _, _) = dragOp {
            handle.cursor.set()
            return
        }
        if case .creating = dragOp {
            (isMoveKeyHeld ? NSCursor.closedHand : NSCursor.crosshair).set()
            return
        }

        guard phase == .editing, let sel = selectionLocalRect else {
            NSCursor.crosshair.set()
            return
        }

        if let toolbar = mountedToolbarView, !toolbar.isHidden, toolbar.frame.contains(local) {
            NSCursor.arrow.set()
            return
        }
        if isMoveKeyHeld && sel.contains(local) {
            NSCursor.openHand.set()
        } else if let handle = hitTestHandle(at: local, for: sel) {
            handle.cursor.set()
        } else if isOnMoveBorderBand(point: local, rect: sel) {
            NSCursor.openHand.set()
        } else if allowCanvasPassThrough, let canvas = mountedCanvasView, canvas.frame.contains(local) {
            // Let AnnotationCanvasView keep its active tool cursor (.iBeam, .crosshair, .pointingHand, etc.).
            return
        } else {
            NSCursor.arrow.set()
        }
    }

    private func hitTestHandle(at point: CGPoint, for rect: CGRect) -> ResizeHandle? {
        let hitRadius: CGFloat = 10
        // Test corner handles first so corners take precedence on compact selections.
        let orderedHandles = ResizeHandle.allCases.sorted { a, b in
            (a.isCorner ? 0 : 1) < (b.isCorner ? 0 : 1)
        }
        for handle in orderedHandles where handle.isVisible(for: rect) {
            let anchor = handle.displayPoint(in: rect, clampedWithin: bounds, inset: 5.5)
            if hypot(point.x - anchor.x, point.y - anchor.y) <= hitRadius {
                return handle
            }
        }
        return nil
    }

    private func isOnMoveBorderBand(point: CGPoint, rect: CGRect) -> Bool {
        let outer = rect.insetBy(dx: -6, dy: -6)
        guard outer.contains(point) else { return false }
        if rect.width > 14 && rect.height > 14 {
            return !rect.insetBy(dx: 5, dy: 5).contains(point)
        }
        return !rect.insetBy(dx: 2, dy: 2).contains(point)
    }

    private func detectWindow(atLocalPoint local: CGPoint) -> (window: WindowSnapshot?, localRect: CGRect) {
        let globalPoint = CGPoint(x: local.x + snapshot.frame.origin.x, y: local.y + snapshot.frame.origin.y)
        for win in windowSnapshots {
            if win.appKitFrame.contains(globalPoint) {
                let intersected = win.appKitFrame.intersection(snapshot.frame)
                if intersected.width >= 36 && intersected.height >= 36 {
                    let localRect = intersected.offsetBy(dx: -snapshot.frame.origin.x, dy: -snapshot.frame.origin.y)
                    return (win, localRect)
                }
            }
        }
        return (nil, bounds)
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

        let safe = safeVisibleBounds
        let avoidPill: CGRect?
        if phase == .hover, let win = hoveredWindow, let hovered = hoverLocalRect {
            let pxW = Int(round(hovered.width * scale))
            let pxH = Int(round(hovered.height * scale))
            avoidPill = computedWindowHeaderPillFrame(window: win, dimensionsText: "\(pxW) × \(pxH)", for: hovered, safeBounds: safe)
        } else if let activeRect = selectionLocalRect ?? hoverLocalRect, activeRect.width >= 4, activeRect.height >= 4 {
            avoidPill = computedDimensionsPillFrame(for: activeRect, in: safe)
        } else {
            avoidPill = nil
        }

        magnifierView.frame = MagnifierHUDView.suggestedFrame(
            aroundLocalPoint: local,
            in: safe,
            avoiding: avoidPill
        )
        magnifierView.isHidden = false
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        // 1. Frozen full-screen Retina image
        ctx.interpolationQuality = .none
        ctx.draw(snapshot.image, in: bounds)

        let activeCutout = selectionLocalRect ?? hoverLocalRect
        let isWindowHover = (phase == .hover && hoveredWindow != nil)
        let cutoutCornerRadius: CGFloat = isWindowHover ? 11.0 : 0.0

        // 2. Dim outside active cutout using even-odd path (with 11pt continuous corner radius for window snapping!)
        ctx.saveGState()
        let dimPath = CGMutablePath()
        dimPath.addRect(bounds)
        if let cutout = activeCutout, cutout.width >= 2, cutout.height >= 2 {
            if cutoutCornerRadius > 0 {
                dimPath.addPath(CaptureGeometry.continuousRoundedPath(in: cutout, radius: cutoutCornerRadius))
            } else {
                dimPath.addRect(cutout)
            }
        }
        ctx.addPath(dimPath)
        ctx.setFillColor(red: 0.0, green: 0.0, blue: 0.0, alpha: phase == .hover ? 0.42 : 0.46)
        ctx.fillPath(using: .evenOdd)
        ctx.restoreGState()
    }

    /// Drawn by `SelectionChromeOverlayView` above `mountedCanvasView` and below `mountedToolbarView` / `magnifierView`.
    fileprivate func drawSelectionChrome(in ctx: CGContext) {
        let activeCutout = selectionLocalRect ?? hoverLocalRect
        guard let cutout = activeCutout, cutout.width >= 2, cutout.height >= 2 else { return }
        // Keep the outline bright even with the system's graphite accent.
        let accent = NSColor(srgbRed: 0.0, green: 0.74, blue: 1.0, alpha: 1.0)
        let scale = max(1.0, snapshot.scaleFactor)
        let pxW = Int(round(cutout.width * scale))
        let pxH = Int(round(cutout.height * scale))
        let safe = safeVisibleBounds

        if phase != .hover && isActivelyDraggingSelection && cutout.width >= 36 && cutout.height >= 36 {
            drawRuleOfThirds(in: cutout, ctx: ctx)
        }

        // Use the same outline on hover, drag and edit. Keep both points of color
        // on screen, with a dark rim for bright or similarly colored backgrounds.
        let frameRect = cutout.intersection(bounds.insetBy(dx: 1, dy: 1))
        if !frameRect.isEmpty {
            let windowHover = phase == .hover && hoveredWindow != nil
            let path = CaptureGeometry.continuousRoundedPath(in: frameRect, radius: windowHover ? 11 : 0)
            ctx.saveGState()
            if windowHover {
                ctx.addPath(path)
                ctx.setFillColor(accent.withAlphaComponent(0.065).cgColor)
                ctx.fillPath()
            }
            ctx.addPath(path)
            ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.62).cgColor)
            ctx.setLineWidth(4)
            ctx.strokePath()
            ctx.addPath(path)
            ctx.setStrokeColor(accent.cgColor)
            ctx.setLineWidth(2)
            ctx.strokePath()
            ctx.restoreGState()
        }

        if phase == .hover {
            if let win = hoveredWindow {
                drawWindowHeaderPill(
                    window: win,
                    dimensionsText: "\(pxW) × \(pxH)",
                    for: cutout,
                    safeBounds: safe,
                    in: ctx
                )
            } else {
                drawDimensionsPill(
                    prefix: "全屏",
                    dimensionsText: "\(pxW) × \(pxH)",
                    for: cutout,
                    safeBounds: safe,
                    in: ctx
                )
            }
        } else {
            // Live Selection Dimensions Pill (W × H)
            drawDimensionsPill(
                prefix: nil,
                dimensionsText: "\(pxW) × \(pxH)",
                for: cutout,
                safeBounds: safe,
                in: ctx
            )

            // Keep the resize handles in the same color as the frame.
            if phase == .editing {
                ctx.saveGState()
                ctx.setShadow(
                    offset: CGSize(width: 0, height: -1),
                    blur: 3.0,
                    color: NSColor.black.withAlphaComponent(0.36).cgColor
                )
                for handle in ResizeHandle.allCases where handle.isVisible(for: cutout) {
                    let p = handle.displayPoint(in: cutout, clampedWithin: bounds, inset: 5.5)
                    let handleRect = CGRect(x: p.x - 4.0, y: p.y - 4.0, width: 8.0, height: 8.0)
                    ctx.setFillColor(NSColor.white.cgColor)
                    ctx.fillEllipse(in: handleRect)
                    ctx.setStrokeColor(accent.cgColor)
                    ctx.setLineWidth(1.5)
                    ctx.strokeEllipse(in: handleRect)
                }
                ctx.restoreGState()
            }
        }
    }

    private func drawRuleOfThirds(in rect: CGRect, ctx: CGContext) {
        ctx.saveGState()
        let x1 = round(rect.minX + rect.width / 3.0) + 0.5
        let x2 = round(rect.minX + (rect.width * 2.0) / 3.0) + 0.5
        let y1 = round(rect.minY + rect.height / 3.0) + 0.5
        let y2 = round(rect.minY + (rect.height * 2.0) / 3.0) + 0.5

        let guides = CGMutablePath()
        guides.move(to: CGPoint(x: x1, y: rect.minY))
        guides.addLine(to: CGPoint(x: x1, y: rect.maxY))
        guides.move(to: CGPoint(x: x2, y: rect.minY))
        guides.addLine(to: CGPoint(x: x2, y: rect.maxY))
        guides.move(to: CGPoint(x: rect.minX, y: y1))
        guides.addLine(to: CGPoint(x: rect.maxX, y: y1))
        guides.move(to: CGPoint(x: rect.minX, y: y2))
        guides.addLine(to: CGPoint(x: rect.maxX, y: y2))

        ctx.addPath(guides)
        ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.20).cgColor)
        ctx.setLineWidth(1.2)
        ctx.strokePath()

        ctx.addPath(guides)
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.36).cgColor)
        ctx.setLineWidth(0.6)
        ctx.strokePath()
        ctx.restoreGState()
    }

    private func computedDimensionsPillFrame(for rect: CGRect, in safeBounds: CGRect) -> CGRect {
        let scale = max(1.0, snapshot.scaleFactor)
        let text = "\(Int(round(rect.width * scale))) × \(Int(round(rect.height * scale)))"
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11.0, weight: .semibold)
        ]
        let textSize = (text as NSString).size(withAttributes: attrs)
        let pillW = ceil(textSize.width) + 16
        let pillH: CGFloat = 22
        return placeTopLeftPill(size: CGSize(width: pillW, height: pillH), for: rect, safeBounds: safeBounds, gap: 11)
    }

    private func placeTopLeftPill(size: CGSize, for rect: CGRect, safeBounds: CGRect, gap: CGFloat = 11) -> CGRect {
        let margin: CGFloat = 8

        let aboveY = rect.maxY + gap
        if aboveY + size.height <= safeBounds.maxY - 6 {
            let preferredX = (rect.width < size.width) ? (rect.midX - size.width * 0.5) : rect.minX
            let x = min(
                max(preferredX, safeBounds.minX + margin),
                max(safeBounds.minX + margin, safeBounds.maxX - size.width - margin)
            )
            let y = max(safeBounds.minY + margin, aboveY)
            return CGRect(x: round(x), y: round(y), width: size.width, height: size.height)
        }

        // Near top of safeVisibleBounds: if selection is compact (e.g. 56×56 icon capture), place pill
        // beside top-right / top-left exterior so it NEVER covers the small selection or its corner handles!
        if rect.height < 84 || rect.width < size.width + 24 {
            let sideY = min(
                max(rect.maxY - size.height, safeBounds.minY + margin),
                safeBounds.maxY - margin - size.height
            )
            let rightX = rect.maxX + 11
            let leftX = rect.minX - 11 - size.width
            if rightX + size.width <= safeBounds.maxX - margin {
                return CGRect(x: round(rightX), y: round(sideY), width: size.width, height: size.height)
            } else if leftX >= safeBounds.minX + margin {
                return CGRect(x: round(leftX), y: round(sideY), width: size.width, height: size.height)
            }
        }

        // Large / full-screen selection: smoothly inset inside top-left, clearing the top-left corner handle by 12pt.
        let rawX = max(rect.minX + 12, safeBounds.minX + margin)
        let x = min(rawX, max(safeBounds.minX + margin, safeBounds.maxX - size.width - margin))
        let insideTopY = min(rect.maxY - 12 - size.height, safeBounds.maxY - margin - size.height)
        let y = max(safeBounds.minY + margin, insideTopY)

        return CGRect(x: round(x), y: round(y), width: size.width, height: size.height)
    }

    private func drawFrostedPillBackground(rect: CGRect, radius: CGFloat, in ctx: CGContext) {
        let pillPath = CaptureGeometry.continuousRoundedPath(in: rect, radius: radius)
        ctx.saveGState()
        ctx.setShadow(
            offset: CGSize(width: 0, height: -2),
            blur: 8,
            color: NSColor.black.withAlphaComponent(0.34).cgColor
        )
        ctx.addPath(pillPath)
        ctx.setFillColor(NSColor(srgbRed: 0.08, green: 0.09, blue: 0.12, alpha: 0.89).cgColor)
        ctx.fillPath()
        ctx.restoreGState()

        ctx.saveGState()
        ctx.addPath(pillPath)
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.20).cgColor)
        ctx.setLineWidth(0.75)
        ctx.strokePath()
        ctx.restoreGState()
    }

    private func drawDimensionsPill(
        prefix: String?,
        dimensionsText: String,
        for rect: CGRect,
        safeBounds: CGRect,
        in ctx: CGContext
    ) {
        let dimAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11.0, weight: .semibold),
            .foregroundColor: NSColor.white
        ]
        let prefixAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11.0, weight: .medium),
            .foregroundColor: NSColor(white: 0.78, alpha: 1.0)
        ]

        let dimSize = (dimensionsText as NSString).size(withAttributes: dimAttrs)
        let prefixSize = prefix.map { ($0 as NSString).size(withAttributes: prefixAttrs) } ?? .zero
        let innerGap: CGFloat = prefix != nil ? 6 : 0
        let pillW = ceil(prefixSize.width + innerGap + dimSize.width) + 16
        let pillH: CGFloat = 22

        let pillRect = placeTopLeftPill(size: CGSize(width: pillW, height: pillH), for: rect, safeBounds: safeBounds)
        drawFrostedPillBackground(rect: pillRect, radius: 6.0, in: ctx)

        var cursorX = pillRect.minX + 8
        if let prefix {
            (prefix as NSString).draw(
                at: NSPoint(x: cursorX, y: pillRect.minY + round((pillH - prefixSize.height) * 0.5)),
                withAttributes: prefixAttrs
            )
            cursorX += ceil(prefixSize.width) + innerGap
        }

        (dimensionsText as NSString).draw(
            at: NSPoint(x: cursorX, y: pillRect.minY + round((pillH - dimSize.height) * 0.5)),
            withAttributes: dimAttrs
        )
    }

    private func drawWindowHeaderPill(
        window: WindowSnapshot,
        dimensionsText: String,
        for rect: CGRect,
        safeBounds: CGRect,
        in ctx: CGContext
    ) {
        let maxPillW = min(max(220, safeBounds.width - 20), 460)
        let pillH: CGFloat = 26

        let dimAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11.0, weight: .semibold),
            .foregroundColor: NSColor(srgbRed: 0.46, green: 0.78, blue: 1.0, alpha: 1.0)
        ]
        let dimSize = (dimensionsText as NSString).size(withAttributes: dimAttrs)

        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        let titleAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11.5, weight: .semibold),
            .foregroundColor: NSColor.white,
            .paragraphStyle: paragraph
        ]

        let hasIcon = (window.appIcon != nil)
        let iconLead: CGFloat = hasIcon ? 21 : 0
        let rawTitle = window.headerTitle
        let rawTitleSize = (rawTitle as NSString).size(withAttributes: [
            .font: NSFont.systemFont(ofSize: 11.5, weight: .semibold)
        ])

        // Layout: [9pt] [15×15 icon + 6pt]? [title] [8pt divider 8pt] [W × H] [9pt]
        let fixedChrome = 9 + iconLead + 16 + ceil(dimSize.width) + 9
        let maxTitleW = max(60, maxPillW - fixedChrome)
        let titleDrawW = min(ceil(rawTitleSize.width), maxTitleW)
        let pillW = fixedChrome + titleDrawW

        let pillRect = placeTopLeftPill(size: CGSize(width: pillW, height: pillH), for: rect, safeBounds: safeBounds, gap: 9.5)
        drawFrostedPillBackground(rect: pillRect, radius: 8.0, in: ctx)

        var x = pillRect.minX + 9
        if let icon = window.appIcon {
            let iconRect = NSRect(x: x, y: pillRect.minY + 5.5, width: 15, height: 15)
            icon.draw(in: iconRect, from: .zero, operation: .sourceOver, fraction: 1.0)
            x += 21
        }

        let titleY = pillRect.minY + round((pillH - rawTitleSize.height) * 0.5)
        (rawTitle as NSString).draw(
            in: NSRect(x: x, y: titleY, width: titleDrawW, height: ceil(rawTitleSize.height) + 2),
            withAttributes: titleAttrs
        )
        x += titleDrawW + 8

        // Crisp subtle separator hairline between window title and pixel dimensions
        ctx.saveGState()
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.18).cgColor)
        ctx.setLineWidth(1.0)
        ctx.move(to: CGPoint(x: round(x) + 0.5, y: pillRect.minY + 6))
        ctx.addLine(to: CGPoint(x: round(x) + 0.5, y: pillRect.maxY - 6))
        ctx.strokePath()
        ctx.restoreGState()
        x += 8

        let dimY = pillRect.minY + round((pillH - dimSize.height) * 0.5)
        (dimensionsText as NSString).draw(
            at: NSPoint(x: x, y: dimY),
            withAttributes: dimAttrs
        )
    }

    private func computedWindowHeaderPillFrame(
        window: WindowSnapshot,
        dimensionsText: String,
        for rect: CGRect,
        safeBounds: CGRect
    ) -> CGRect {
        let maxPillW = min(max(220, safeBounds.width - 20), 460)
        let pillH: CGFloat = 26
        let dimSize = (dimensionsText as NSString).size(withAttributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11.0, weight: .semibold)
        ])
        let rawTitleSize = (window.headerTitle as NSString).size(withAttributes: [
            .font: NSFont.systemFont(ofSize: 11.5, weight: .semibold)
        ])
        let iconLead: CGFloat = (window.appIcon != nil) ? 21 : 0
        let fixedChrome = 9 + iconLead + 16 + ceil(dimSize.width) + 9
        let titleDrawW = min(ceil(rawTitleSize.width), max(60, maxPillW - fixedChrome))
        let pillW = fixedChrome + titleDrawW
        return placeTopLeftPill(size: CGSize(width: pillW, height: pillH), for: rect, safeBounds: safeBounds, gap: 9.5)
    }
}

private final class SelectionChromeOverlayView: NSView {
    weak var ownerOverlay: CaptureOverlayView?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ownerOverlay?.drawSelectionChrome(in: ctx)
    }
}
