import AppKit
import CoreGraphics
import CoreText
import ClipPinCore

private func drawTintedSymbol(
    _ image: NSImage,
    in targetRect: CGRect,
    tint: NSColor,
    in ctx: CGContext
) {
    ctx.saveGState()
    ctx.beginTransparencyLayer(auxiliaryInfo: nil)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
    image.draw(in: targetRect, from: .zero, operation: .sourceOver, fraction: 1.0)
    NSGraphicsContext.restoreGraphicsState()
    ctx.setBlendMode(.sourceIn)
    ctx.setFillColor(tint.cgColor)
    ctx.fill(targetRect.insetBy(dx: -2, dy: -2))
    ctx.endTransparencyLayer()
    ctx.restoreGState()
}

private func drawOpticallyCenteredText(
    _ text: String,
    font: NSFont,
    color: NSColor,
    atX x: CGFloat,
    centerY: CGFloat,
    in ctx: CGContext
) -> CGFloat {
    let attr = NSAttributedString(
        string: text,
        attributes: [
            .font: font,
            .foregroundColor: color
        ]
    )
    let ctLine = CTLineCreateWithAttributedString(attr)
    let inkBounds = CTLineGetBoundsWithOptions(ctLine, [.useGlyphPathBounds])
    let typoWidth = CGFloat(CTLineGetTypographicBounds(ctLine, nil, nil, nil))
    let baselineY = centerY - inkBounds.midY
    ctx.saveGState()
    ctx.textMatrix = .identity
    ctx.textPosition = CGPoint(x: x, y: baselineY)
    CTLineDraw(ctLine, ctx)
    ctx.restoreGState()
    return ceil(max(typoWidth, inkBounds.width))
}

// MARK: - PinPanel

final class PinPanel: NSPanel {
    var onEscape: (() -> Bool)?
    var onShortcut: ((NSEvent) -> Bool)?
    var onKeyDownEvent: ((NSEvent) -> Bool)?
    var onScrollEvent: ((NSEvent) -> Bool)?
    var onMagnifyEvent: ((NSEvent) -> Bool)?
    var onSmartMagnifyEvent: ((NSEvent) -> Bool)?
    var onFlagsChangedEvent: ((NSEvent) -> Void)?
    var onDidMoveFrame: (() -> Void)?

    override init(
        contentRect: NSRect,
        styleMask style: NSWindow.StyleMask,
        backing backingStoreType: NSWindow.BackingStoreType,
        defer flag: Bool
    ) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        sharingType = .readOnly
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        hidesOnDeactivate = false
        isMovable = false
        isReleasedWhenClosed = false
        acceptsMouseMovedEvents = true
        invalidateShadow()
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        if onEscape?() == true { return }
        super.cancelOperation(sender)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53, onEscape?() == true { return }
        if onShortcut?(event) == true { return }
        if onKeyDownEvent?(event) == true { return }
        super.keyDown(with: event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.keyCode == 53, onEscape?() == true {
            return true
        }
        if onShortcut?(event) == true {
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func scrollWheel(with event: NSEvent) {
        if onScrollEvent?(event) == true { return }
        super.scrollWheel(with: event)
    }

    override func magnify(with event: NSEvent) {
        if onMagnifyEvent?(event) == true { return }
        super.magnify(with: event)
    }

    override func smartMagnify(with event: NSEvent) {
        if onSmartMagnifyEvent?(event) == true { return }
        super.smartMagnify(with: event)
    }

    override func flagsChanged(with event: NSEvent) {
        super.flagsChanged(with: event)
        onFlagsChangedEvent?(event)
    }

    override func setFrameOrigin(_ point: NSPoint) {
        super.setFrameOrigin(point)
        onDidMoveFrame?()
    }

    override func setFrame(_ frameRect: NSRect, display flag: Bool) {
        let sizeChanged = abs(frame.width - frameRect.width) > 0.25 || abs(frame.height - frameRect.height) > 0.25
        super.setFrame(frameRect, display: flag)
        if sizeChanged {
            invalidateShadow()
        }
        onDidMoveFrame?()
    }
}

// MARK: - Shared Drag & Command-Drag Gesture Tracker

final class PinSurfaceDragTracker {
    private var startMouseScreen: CGPoint?
    private var startWindowOrigin: CGPoint?
    private var lastRawOrigin: CGPoint?
    private var pendingCommandDownEvent: NSEvent?
    private var didStartExternalDrag = false

    var isActivelyDraggingWindow: Bool {
        startWindowOrigin != nil && !didStartExternalDrag
    }

    func beginMouseDown(with event: NSEvent, in view: NSView, onDoubleClick: (() -> Void)?) {
        view.window?.makeKeyAndOrderFront(nil)
        didStartExternalDrag = false

        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if event.clickCount == 2 && !flags.contains(.command) {
            reset()
            onDoubleClick?()
            return
        }

        if flags.contains(.command) {
            pendingCommandDownEvent = event
            startMouseScreen = NSEvent.mouseLocation
            startWindowOrigin = nil
            lastRawOrigin = nil
        } else if let window = view.window {
            pendingCommandDownEvent = nil
            startMouseScreen = NSEvent.mouseLocation
            startWindowOrigin = window.frame.origin
            lastRawOrigin = window.frame.origin
        }
    }

    func updateMouseDragged(
        with event: NSEvent,
        in view: NSView,
        resolveSnappedOrigin: ((CGPoint, NSEvent.ModifierFlags) -> CGPoint)?,
        beginCommandDragOut: ((NSView, NSEvent) -> Void)?
    ) {
        if didStartExternalDrag { return }

        let currentMouse = NSEvent.mouseLocation
        if let downEvent = pendingCommandDownEvent, let startMouseScreen {
            if hypot(currentMouse.x - startMouseScreen.x, currentMouse.y - startMouseScreen.y) >= 3.0 {
                didStartExternalDrag = true
                pendingCommandDownEvent = nil
                beginCommandDragOut?(view, downEvent)
            }
            return
        }

        guard let window = view.window,
              let startMouseScreen,
              let startWindowOrigin else {
            return
        }

        let rawOrigin = CGPoint(
            x: startWindowOrigin.x + (currentMouse.x - startMouseScreen.x),
            y: startWindowOrigin.y + (currentMouse.y - startMouseScreen.y)
        )
        lastRawOrigin = rawOrigin
        let finalOrigin = resolveSnappedOrigin?(rawOrigin, event.modifierFlags) ?? rawOrigin
        window.setFrameOrigin(finalOrigin)
    }

    func updateModifiers(
        _ flags: NSEvent.ModifierFlags,
        in view: NSView,
        resolveSnappedOrigin: ((CGPoint, NSEvent.ModifierFlags) -> CGPoint)?
    ) {
        guard isActivelyDraggingWindow,
              let window = view.window,
              let rawOrigin = lastRawOrigin else {
            return
        }
        let finalOrigin = resolveSnappedOrigin?(rawOrigin, flags) ?? rawOrigin
        window.setFrameOrigin(finalOrigin)
    }

    func endMouseUp() {
        reset()
    }

    func reset() {
        startMouseScreen = nil
        startWindowOrigin = nil
        lastRawOrigin = nil
        pendingCommandDownEvent = nil
        didStartExternalDrag = false
    }
}

// MARK: - PinRimStyle & PinRimOverlayView

enum PinRimStyle: Equatable {
    case standard
    case activeAccent
    case clickThroughLocked
}

/// Non-interactive dual-hairline border & mode-accent halo rendered above pin content.
/// Uses the exact shared `PinUtilities.roundedPath` geometry as all content views so corners
/// match to 0.00px in both WindowServer and `cacheDisplay(in:to:)` with zero outer bleed.
final class PinRimOverlayView: NSView {
    var cornerRadius: CGFloat = PinConstants.cornerRadius {
        didSet {
            if abs(cornerRadius - oldValue) > 0.01 {
                needsDisplay = true
            }
        }
    }

    var isCapsule: Bool = false {
        didSet {
            if isCapsule != oldValue {
                needsDisplay = true
            }
        }
    }

    var rimStyle: PinRimStyle = .standard {
        didSet {
            if rimStyle != oldValue {
                needsDisplay = true
            }
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        layer?.masksToBounds = false
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func layout() {
        super.layout()
        needsDisplay = true
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard bounds.width > 4, bounds.height > 4,
              let ctx = NSGraphicsContext.current?.cgContext else {
            return
        }

        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua

            ctx.saveGState()
            let outerClip = PinUtilities.roundedPath(in: bounds, radius: cornerRadius, isCapsule: isCapsule)
            ctx.addPath(outerClip)
            ctx.clip()

            switch rimStyle {
            case .standard:
                // 1. Outer crisp dark definition hairline (spans 0.0 ... 0.75pt inside boundary)
                let outerInset: CGFloat = 0.375
                let outerPath = PinUtilities.roundedPath(
                    in: bounds.insetBy(dx: outerInset, dy: outerInset),
                    radius: max(0.5, cornerRadius - outerInset),
                    isCapsule: isCapsule
                )
                ctx.addPath(outerPath)
                ctx.setLineWidth(0.75)
                ctx.setStrokeColor(NSColor.black.withAlphaComponent(isDark ? 0.56 : 0.18).cgColor)
                ctx.strokePath()

                // 2. Inner specular white hairline (spans 0.75 ... 1.50pt inside boundary)
                let innerInset: CGFloat = 1.125
                let innerPath = PinUtilities.roundedPath(
                    in: bounds.insetBy(dx: innerInset, dy: innerInset),
                    radius: max(0.5, cornerRadius - innerInset),
                    isCapsule: isCapsule
                )
                ctx.addPath(innerPath)
                ctx.setLineWidth(0.75)
                ctx.setStrokeColor(NSColor.white.withAlphaComponent(isDark ? 0.23 : 0.62).cgColor)
                ctx.strokePath()

            case .activeAccent:
                let glowInset: CGFloat = 1.8
                let glowPath = PinUtilities.roundedPath(
                    in: bounds.insetBy(dx: glowInset, dy: glowInset),
                    radius: max(0.5, cornerRadius - glowInset),
                    isCapsule: isCapsule
                )
                ctx.addPath(glowPath)
                ctx.setLineWidth(3.2)
                ctx.setStrokeColor(NSColor.controlAccentColor.withAlphaComponent(isDark ? 0.32 : 0.24).cgColor)
                ctx.strokePath()

                let ringInset: CGFloat = 0.8
                let ringPath = PinUtilities.roundedPath(
                    in: bounds.insetBy(dx: ringInset, dy: ringInset),
                    radius: max(0.5, cornerRadius - ringInset),
                    isCapsule: isCapsule
                )
                ctx.addPath(ringPath)
                ctx.setLineWidth(1.6)
                ctx.setStrokeColor(NSColor.controlAccentColor.withAlphaComponent(0.95).cgColor)
                ctx.strokePath()

            case .clickThroughLocked:
                let glowInset: CGFloat = 1.7
                let glowPath = PinUtilities.roundedPath(
                    in: bounds.insetBy(dx: glowInset, dy: glowInset),
                    radius: max(0.5, cornerRadius - glowInset),
                    isCapsule: isCapsule
                )
                ctx.addPath(glowPath)
                ctx.setLineWidth(2.8)
                ctx.setStrokeColor(NSColor.systemOrange.withAlphaComponent(0.25).cgColor)
                ctx.strokePath()

                let ringInset: CGFloat = 0.75
                let ringPath = PinUtilities.roundedPath(
                    in: bounds.insetBy(dx: ringInset, dy: ringInset),
                    radius: max(0.5, cornerRadius - ringInset),
                    isCapsule: isCapsule
                )
                ctx.addPath(ringPath)
                ctx.setLineWidth(1.5)
                ctx.setStrokeColor(NSColor.systemOrange.withAlphaComponent(0.90).cgColor)
                ctx.strokePath()
            }

            ctx.restoreGState()
        }
    }
}

// MARK: - PinImageDisplayView

final class PinImageDisplayView: NSView {
    var onDoubleClick: (() -> Void)?
    var onRequestContextMenu: ((NSEvent) -> Void)?
    var onClickOCRBlock: ((RecognizedTextBlock) -> Void)?
    var onScroll: ((NSEvent) -> Bool)?
    var onMagnify: ((NSEvent) -> Bool)?
    var onSmartMagnify: ((NSEvent) -> Bool)?
    var onResolveDragOrigin: ((CGPoint, NSEvent.ModifierFlags) -> CGPoint)?
    var onBeginCommandDragOut: ((NSView, NSEvent) -> Void)?

    private var ocrOverlayViews: [OCRHighlightButton] = []
    private var currentImage: CGImage?
    private var currentZoomScale: CGFloat = 1.0
    private let dragTracker = PinSurfaceDragTracker()
    private var ocrBlocks: [RecognizedTextBlock] = []

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        layer?.masksToBounds = true
        layer?.cornerRadius = PinConstants.cornerRadius
        layer?.cornerCurve = .continuous
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        layoutOCRBoxes()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        needsDisplay = true
    }

    override func isAccessibilityElement() -> Bool {
        true
    }

    override func accessibilityRole() -> NSAccessibility.Role? {
        .image
    }

    override func accessibilityLabel() -> String? {
        "桌面悬浮图片贴图"
    }

    private func fittedImageRect(in containerBounds: CGRect) -> CGRect {
        guard let cgImage = currentImage,
              containerBounds.width > 1,
              containerBounds.height > 1 else {
            return containerBounds
        }
        let imgW = CGFloat(max(1, cgImage.width))
        let imgH = CGFloat(max(1, cgImage.height))
        let scale = min(containerBounds.width / imgW, containerBounds.height / imgH)
        let drawW = imgW * scale
        let drawH = imgH * scale
        return CGRect(
            x: containerBounds.midX - drawW * 0.5,
            y: containerBounds.midY - drawH * 0.5,
            width: drawW,
            height: drawH
        )
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let cgImage = currentImage,
              let ctx = NSGraphicsContext.current?.cgContext,
              bounds.width > 1, bounds.height > 1 else {
            return
        }

        ctx.saveGState()
        let clipPath = PinUtilities.continuousRoundedPath(in: bounds, radius: PinConstants.cornerRadius)
        ctx.addPath(clipPath)
        ctx.clip()

        let drawRect = fittedImageRect(in: bounds)
        ctx.interpolationQuality = currentZoomScale >= 2.25 ? .none : .high
        ctx.draw(cgImage, in: drawRect)
        ctx.restoreGState()
    }

    func updateImage(_ cgImage: CGImage, zoomScale: CGFloat) {
        currentImage = cgImage
        currentZoomScale = zoomScale
        needsDisplay = true
        layoutOCRBoxes()
    }

    func updateZoomScale(_ zoomScale: CGFloat) {
        currentZoomScale = zoomScale
        needsDisplay = true
        layoutOCRBoxes()
    }

    var ocrHighlightButtonsForTesting: [OCRHighlightButton] {
        ocrOverlayViews
    }

    func setOCRBlocks(_ blocks: [RecognizedTextBlock], hoveredIndex: Int? = nil) {
        ocrBlocks = blocks
        ocrOverlayViews.forEach { $0.removeFromSuperview() }
        ocrOverlayViews.removeAll()

        for (index, block) in blocks.enumerated() {
            let button = OCRHighlightButton(block: block) { [weak self] clickedBlock in
                self?.onClickOCRBlock?(clickedBlock)
            }
            if hoveredIndex == index {
                button.setShowcaseHovered(true)
            }
            addSubview(button)
            ocrOverlayViews.append(button)
        }
        layoutOCRBoxes()
    }

    func clearOCRBlocks() {
        ocrBlocks.removeAll()
        ocrOverlayViews.forEach { $0.removeFromSuperview() }
        ocrOverlayViews.removeAll()
    }

    private func layoutOCRBoxes() {
        guard !ocrOverlayViews.isEmpty else { return }
        let imageRect = fittedImageRect(in: bounds)
        let safeBounds = bounds.insetBy(dx: 2.5, dy: 2.5)
        guard safeBounds.width > 4, safeBounds.height > 4 else { return }

        for button in ocrOverlayViews {
            let rawRect = PinUtilities.viewRect(fromVisionNormalized: button.block.normalizedRect, in: imageRect)
            let padded = rawRect.insetBy(dx: -4.5, dy: -2.5)
            let clamped = padded.intersection(safeBounds)
            if clamped.isNull || clamped.width < 3.0 || clamped.height < 3.0 {
                button.frame = .zero
                button.isHidden = true
            } else {
                button.frame = clamped
                button.isHidden = false
            }
        }
    }

    override func mouseDown(with event: NSEvent) {
        dragTracker.beginMouseDown(with: event, in: self, onDoubleClick: onDoubleClick)
    }

    override func mouseDragged(with event: NSEvent) {
        dragTracker.updateMouseDragged(
            with: event,
            in: self,
            resolveSnappedOrigin: onResolveDragOrigin,
            beginCommandDragOut: onBeginCommandDragOut
        )
    }

    override func mouseUp(with event: NSEvent) {
        dragTracker.endMouseUp()
    }

    func handleDragModifiersChanged(_ flags: NSEvent.ModifierFlags) {
        dragTracker.updateModifiers(flags, in: self, resolveSnappedOrigin: onResolveDragOrigin)
    }

    override func rightMouseDown(with event: NSEvent) {
        window?.makeKeyAndOrderFront(nil)
        onRequestContextMenu?(event)
    }

    override func scrollWheel(with event: NSEvent) {
        if onScroll?(event) == true { return }
        super.scrollWheel(with: event)
    }

    override func magnify(with event: NSEvent) {
        if onMagnify?(event) == true { return }
        super.magnify(with: event)
    }

    override func smartMagnify(with event: NSEvent) {
        if onSmartMagnify?(event) == true { return }
        super.smartMagnify(with: event)
    }
}

final class OCRHighlightButton: NSView {
    let block: RecognizedTextBlock
    private let onClick: (RecognizedTextBlock) -> Void
    private var trackingAreaRef: NSTrackingArea?
    private(set) var isHovered = false
    private(set) var isFlashingCopied = false

    init(block: RecognizedTextBlock, onClick: @escaping (RecognizedTextBlock) -> Void) {
        self.block = block
        self.onClick = onClick
        super.init(frame: .zero)
        wantsLayer = true
        toolTip = "点击复制：\(block.text)"
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setShowcaseHovered(_ hovered: Bool) {
        isHovered = hovered
        needsDisplay = true
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef {
            removeTrackingArea(trackingAreaRef)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        onClick(block)
        isFlashingCopied = true
        needsDisplay = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            self?.isFlashingCopied = false
            self?.needsDisplay = true
        }
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func isAccessibilityElement() -> Bool {
        true
    }

    override func accessibilityRole() -> NSAccessibility.Role? {
        .button
    }

    override func accessibilityLabel() -> String? {
        "复制识别文字：\(block.text)"
    }

    override func accessibilityPerformPress() -> Bool {
        onClick(block)
        return true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard bounds.width > 3, bounds.height > 3,
              let ctx = NSGraphicsContext.current?.cgContext else {
            return
        }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let radius: CGFloat = min(4.5, min(bounds.width, bounds.height) * 0.36)

            let fillColor: NSColor
            let outerShadowColor: NSColor
            let primaryStrokeColor: NSColor
            let primaryStrokeWidth: CGFloat
            let innerHighlightColor: NSColor

            if isFlashingCopied {
                fillColor = NSColor.systemGreen.withAlphaComponent(isDark ? 0.30 : 0.24)
                outerShadowColor = NSColor.black.withAlphaComponent(0.34)
                primaryStrokeColor = NSColor(srgbRed: 0.16, green: 0.80, blue: 0.40, alpha: 0.96)
                primaryStrokeWidth = 1.4
                innerHighlightColor = NSColor.white.withAlphaComponent(0.56)
            } else if isHovered {
                fillColor = NSColor(srgbRed: 0.10, green: 0.58, blue: 1.00, alpha: isDark ? 0.26 : 0.20)
                outerShadowColor = NSColor.black.withAlphaComponent(0.40)
                primaryStrokeColor = isDark
                    ? NSColor(srgbRed: 0.38, green: 0.78, blue: 1.00, alpha: 1.00)
                    : NSColor(srgbRed: 0.02, green: 0.48, blue: 1.00, alpha: 0.98)
                primaryStrokeWidth = 1.5
                innerHighlightColor = NSColor.white.withAlphaComponent(0.66)
            } else {
                fillColor = NSColor(srgbRed: 0.10, green: 0.56, blue: 1.00, alpha: isDark ? 0.15 : 0.11)
                outerShadowColor = NSColor.black.withAlphaComponent(0.28)
                primaryStrokeColor = isDark
                    ? NSColor(srgbRed: 0.30, green: 0.72, blue: 1.00, alpha: 0.90)
                    : NSColor(srgbRed: 0.04, green: 0.50, blue: 0.98, alpha: 0.86)
                primaryStrokeWidth = 1.1
                innerHighlightColor = NSColor.white.withAlphaComponent(0.44)
            }

            ctx.saveGState()

            // 1. Interior translucent tint wash
            let fillPath = PinUtilities.continuousRoundedPath(in: bounds.insetBy(dx: 0.5, dy: 0.5), radius: max(1.5, radius - 0.5))
            ctx.addPath(fillPath)
            ctx.setFillColor(fillColor.cgColor)
            ctx.fillPath()

            // 2. Outer subtle dark halo so box separates cleanly over pure-white & blue regions
            let outerRect = bounds.insetBy(dx: 0.25, dy: 0.25)
            let outerPath = PinUtilities.continuousRoundedPath(in: outerRect, radius: max(1.0, radius - 0.25))
            ctx.addPath(outerPath)
            ctx.setLineWidth(0.5)
            ctx.setStrokeColor(outerShadowColor.cgColor)
            ctx.strokePath()

            // 3. Primary luminous accent border
            let mainInset: CGFloat = 0.85
            if bounds.width > mainInset * 2 + 1, bounds.height > mainInset * 2 + 1 {
                let mainRect = bounds.insetBy(dx: mainInset, dy: mainInset)
                let mainPath = PinUtilities.continuousRoundedPath(
                    in: mainRect,
                    radius: max(1.0, radius - mainInset)
                )
                ctx.addPath(mainPath)
                ctx.setLineWidth(primaryStrokeWidth)
                ctx.setStrokeColor(primaryStrokeColor.cgColor)
                ctx.strokePath()
            }

            // 4. Inner white highlight rim so box pops crisply over dark/navy/black image regions
            let innerInset: CGFloat = 0.85 + primaryStrokeWidth * 0.5 + 0.25
            if bounds.width > innerInset * 2 + 2, bounds.height > innerInset * 2 + 2 {
                let innerRect = bounds.insetBy(dx: innerInset, dy: innerInset)
                let innerPath = PinUtilities.continuousRoundedPath(
                    in: innerRect,
                    radius: max(1.0, radius - innerInset)
                )
                ctx.addPath(innerPath)
                ctx.setLineWidth(0.5)
                ctx.setStrokeColor(innerHighlightColor.cgColor)
                ctx.strokePath()
            }

            ctx.restoreGState()
        }
    }
}

// MARK: - PinTextCardView

final class PinTextCardView: NSVisualEffectView {
    var onDoubleClick: (() -> Void)?
    var onRequestContextMenu: ((NSEvent) -> Void)?
    var onCopyRequested: (() -> Void)?
    var onScroll: ((NSEvent) -> Bool)?
    var onMagnify: ((NSEvent) -> Bool)?
    var onSmartMagnify: ((NSEvent) -> Bool)?
    var onKeyDown: ((NSEvent) -> Bool)?
    var onEscape: (() -> Bool)?
    var onResolveDragOrigin: ((CGPoint, NSEvent.ModifierFlags) -> CGPoint)?
    var onBeginCommandDragOut: ((NSView, NSEvent) -> Void)?

    private let backdropTintView = PinTextCardBackdropView()
    private let headerBar = NSView()
    private let headerTitleView: PinTextHeaderTitleView
    private let quickCopyButton = PinQuickCopyPillButton()
    private let scrollView = NSScrollView()
    private let textView = PinSelectableTextView()
    private let dragTracker = PinSurfaceDragTracker()
    private let rawText: String
    private let isCodeSnippet: Bool
    private var currentZoomScale: CGFloat
    private var lastMaskSize: NSSize = .zero

    var selectedText: String? {
        let range = textView.selectedRange()
        guard range.length > 0 else { return nil }
        let rawSel = (textView.string as NSString).substring(with: range)
        return PinCodeSyntaxHighlighter.stripSoftBreaks(rawSel)
    }

    var hasScrollableOverflow: Bool {
        guard let docView = scrollView.documentView else { return false }
        return docView.frame.height > scrollView.contentView.bounds.height + 2.0
    }

    init(text: String, zoomScale: CGFloat) {
        self.rawText = text
        let isCode = PinUtilities.looksLikeCodeSnippet(text)
        self.isCodeSnippet = isCode
        self.currentZoomScale = zoomScale
        self.headerTitleView = PinTextHeaderTitleView(
            title: PinUtilities.textMetadataTitle(for: text),
            isCodeSnippet: isCode
        )
        super.init(frame: .zero)
        material = .popover
        blendingMode = .behindWindow
        state = .active
        wantsLayer = true
        layer?.cornerRadius = PinConstants.textCornerRadius
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true

        backdropTintView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(backdropTintView)

        headerBar.translatesAutoresizingMaskIntoConstraints = false
        addSubview(headerBar)

        headerTitleView.translatesAutoresizingMaskIntoConstraints = false
        headerBar.addSubview(headerTitleView)

        quickCopyButton.translatesAutoresizingMaskIntoConstraints = false
        quickCopyButton.onTrigger = { [weak self] in
            self?.onCopyRequested?()
        }
        headerBar.addSubview(quickCopyButton)

        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        textView.string = text
        textView.isEditable = false
        textView.isSelectable = true
        textView.drawsBackground = false
        textView.textColor = .labelColor
        textView.isRichText = false
        textView.importsGraphics = false
        textView.textContainerInset = NSSize(width: 4, height: 4)
        textView.textContainer?.lineFragmentPadding = 2
        textView.textContainer?.widthTracksTextView = true
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.onDoubleClick = { [weak self] in self?.onDoubleClick?() }
        textView.onRequestContextMenu = { [weak self] event in self?.onRequestContextMenu?(event) }
        textView.onScroll = { [weak self] event in
            guard let self else { return false }
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            // When long text overflows vertically, plain scroll scrolls the text inside NSScrollView;
            // Option+Scroll adjusts pin opacity, Command+Scroll (or Pinch) zooms the card.
            if self.hasScrollableOverflow && !flags.contains(.option) && !flags.contains(.command) && !flags.contains(.control) {
                return false
            }
            return self.onScroll?(event) ?? false
        }
        textView.onMagnify = { [weak self] event in self?.onMagnify?(event) ?? false }
        textView.onSmartMagnify = { [weak self] event in self?.onSmartMagnify?(event) ?? false }
        textView.onKeyDown = { [weak self] event in self?.onKeyDown?(event) ?? false }
        textView.onEscape = { [weak self] in self?.onEscape?() ?? false }
        textView.onBeginCommandDragOut = { [weak self] downEvent in
            guard let self else { return }
            self.onBeginCommandDragOut?(self, downEvent)
        }
        updateFontScale(zoomScale)

        scrollView.documentView = textView
        addSubview(scrollView)

        NSLayoutConstraint.activate([
            backdropTintView.leadingAnchor.constraint(equalTo: leadingAnchor),
            backdropTintView.trailingAnchor.constraint(equalTo: trailingAnchor),
            backdropTintView.topAnchor.constraint(equalTo: topAnchor),
            backdropTintView.bottomAnchor.constraint(equalTo: bottomAnchor),

            headerBar.leadingAnchor.constraint(equalTo: leadingAnchor),
            headerBar.trailingAnchor.constraint(equalTo: trailingAnchor),
            headerBar.topAnchor.constraint(equalTo: topAnchor),
            headerBar.heightAnchor.constraint(equalToConstant: PinConstants.textHeaderHeight),

            headerTitleView.leadingAnchor.constraint(equalTo: headerBar.leadingAnchor, constant: 12),
            headerTitleView.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),
            headerTitleView.heightAnchor.constraint(equalToConstant: 20),
            headerTitleView.trailingAnchor.constraint(lessThanOrEqualTo: quickCopyButton.leadingAnchor, constant: -8),

            quickCopyButton.trailingAnchor.constraint(equalTo: headerBar.trailingAnchor, constant: -8),
            quickCopyButton.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),
            quickCopyButton.heightAnchor.constraint(equalToConstant: 20),

            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            scrollView.topAnchor.constraint(equalTo: headerBar.bottomAnchor, constant: 6.5),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10)
        ])

        updateGlassAppearance()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        if bounds.size != lastMaskSize && bounds.width >= 2 && bounds.height >= 2 {
            lastMaskSize = bounds.size
            maskImage = PinUtilities.makeRoundedMaskImage(
                size: bounds.size,
                radius: PinConstants.textCornerRadius,
                isCapsule: false,
                scale: window?.backingScaleFactor ?? 2.0
            )
        }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        lastMaskSize = .zero
        needsLayout = true
        needsDisplay = true
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateGlassAppearance()
    }

    private func updateGlassAppearance() {
        backdropTintView.needsDisplay = true
        headerTitleView.needsDisplay = true
        quickCopyButton.refreshAppearance()
        if isCodeSnippet {
            applyFormattedText()
        }
    }

    func flashCopiedConfirmation() {
        quickCopyButton.flashCopied()
    }

    func updateFontScale(_ zoomScale: CGFloat) {
        currentZoomScale = zoomScale
        applyFormattedText()
    }

    private func applyFormattedText() {
        let previousSelection = textView.selectedRange()
        let typo = PinUtilities.textTypography(for: rawText, zoomScale: currentZoomScale)

        if isCodeSnippet {
            var isDark = false
            effectiveAppearance.performAsCurrentDrawingAppearance {
                isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            }
            let fontSize = max(9.5, PinConstants.baseCodeFontSize * PinUtilities.clamp(currentZoomScale, min: PinConstants.minZoom, max: PinConstants.maxZoom))
            let highlighted = PinCodeSyntaxHighlighter.highlight(
                rawText,
                fontSize: fontSize,
                lineSpacing: typo.lineSpacing,
                isDark: isDark
            )
            textView.textStorage?.setAttributedString(highlighted)
        } else {
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineSpacing = typo.lineSpacing
            textView.defaultParagraphStyle = paragraph
            textView.font = typo.font
            if textView.string != rawText {
                textView.string = rawText
            }
            if let storage = textView.textStorage, storage.length > 0 {
                let fullRange = NSRange(location: 0, length: storage.length)
                storage.beginEditing()
                storage.setAttributes(
                    [
                        .font: typo.font,
                        .paragraphStyle: paragraph,
                        .foregroundColor: NSColor.labelColor
                    ],
                    range: fullRange
                )
                storage.endEditing()
            }
        }

        let currentLen = (textView.string as NSString).length
        if previousSelection.length > 0 && NSMaxRange(previousSelection) <= currentLen {
            textView.setSelectedRange(previousSelection)
        }
    }

    override func mouseDown(with event: NSEvent) {
        dragTracker.beginMouseDown(with: event, in: self, onDoubleClick: onDoubleClick)
    }

    override func mouseDragged(with event: NSEvent) {
        dragTracker.updateMouseDragged(
            with: event,
            in: self,
            resolveSnappedOrigin: onResolveDragOrigin,
            beginCommandDragOut: onBeginCommandDragOut
        )
    }

    override func mouseUp(with event: NSEvent) {
        dragTracker.endMouseUp()
    }

    func handleDragModifiersChanged(_ flags: NSEvent.ModifierFlags) {
        dragTracker.updateModifiers(flags, in: self, resolveSnappedOrigin: onResolveDragOrigin)
    }

    override func rightMouseDown(with event: NSEvent) {
        window?.makeKeyAndOrderFront(nil)
        onRequestContextMenu?(event)
    }

    override func scrollWheel(with event: NSEvent) {
        if onScroll?(event) == true { return }
        super.scrollWheel(with: event)
    }

    override func magnify(with event: NSEvent) {
        if onMagnify?(event) == true { return }
        super.magnify(with: event)
    }

    override func smartMagnify(with event: NSEvent) {
        if onSmartMagnify?(event) == true { return }
        super.smartMagnify(with: event)
    }
}

private final class PinTextCardBackdropView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard bounds.width > 2, bounds.height > 2,
              let ctx = NSGraphicsContext.current?.cgContext else {
            return
        }

        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua

            ctx.saveGState()
            let clipPath = PinUtilities.continuousRoundedPath(in: bounds, radius: PinConstants.textCornerRadius)
            ctx.addPath(clipPath)
            ctx.clip()

            let bgColor = isDark
                ? NSColor(srgbRed: 0.13, green: 0.14, blue: 0.16, alpha: 0.90)
                : NSColor(srgbRed: 0.99, green: 0.99, blue: 1.00, alpha: 0.94)
            ctx.setFillColor(bgColor.cgColor)
            ctx.fill(bounds)

            // Subtle top metadata header tint band
            let headerBottomY = bounds.maxY - PinConstants.textHeaderHeight
            let headerRect = CGRect(
                x: bounds.minX,
                y: headerBottomY,
                width: bounds.width,
                height: PinConstants.textHeaderHeight
            )
            let headerTint = isDark
                ? NSColor.white.withAlphaComponent(0.036)
                : NSColor.black.withAlphaComponent(0.022)
            ctx.setFillColor(headerTint.cgColor)
            ctx.fill(headerRect)

            // True 0.5pt (1 physical Retina pixel @2x) header separator hairline
            let dividerColor = isDark
                ? NSColor.white.withAlphaComponent(0.095)
                : NSColor.black.withAlphaComponent(0.075)
            ctx.setFillColor(dividerColor.cgColor)
            ctx.fill(CGRect(
                x: bounds.minX + 10.0,
                y: headerBottomY - 0.5,
                width: max(0, bounds.width - 20.0),
                height: 0.5
            ))

            ctx.restoreGState()
        }
    }
}

private final class PinTextHeaderTitleView: NSView {
    private let title: String
    private let isCodeSnippet: Bool
    private let font = NSFont.monospacedDigitSystemFont(ofSize: 11.0, weight: .medium)

    init(title: String, isCodeSnippet: Bool) {
        self.title = title
        self.isCodeSnippet = isCodeSnippet
        super.init(frame: .zero)
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override var intrinsicContentSize: NSSize {
        let attr = NSAttributedString(string: title, attributes: [.font: font])
        let w = ceil(attr.size().width) + 19.0
        return NSSize(width: w, height: 20.0)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let midY = bounds.midY
            let symbolName = isCodeSnippet ? "chevron.left.forwardslash.chevron.right" : "note.text"
            let iconConfig = NSImage.SymbolConfiguration(pointSize: 10.5, weight: .semibold)
            let iconTint = isCodeSnippet
                ? NSColor.controlAccentColor.withAlphaComponent(0.90)
                : NSColor.secondaryLabelColor

            if let sym = NSImage(systemSymbolName: symbolName, accessibilityDescription: "文本贴图")?
                .withSymbolConfiguration(iconConfig) {
                let symSize = sym.size
                let symRect = CGRect(
                    x: 0,
                    y: midY - symSize.height * 0.5,
                    width: symSize.width,
                    height: symSize.height
                )
                drawTintedSymbol(sym, in: symRect, tint: iconTint, in: ctx)
            }

            _ = drawOpticallyCenteredText(
                title,
                font: font,
                color: .secondaryLabelColor,
                atX: 18.0,
                centerY: midY,
                in: ctx
            )
        }
    }
}

private final class PinQuickCopyPillButton: NSView {
    var onTrigger: (() -> Void)?
    private let font = NSFont.systemFont(ofSize: 10.5, weight: .medium)
    private var trackingAreaRef: NSTrackingArea?
    private var isHovered = false
    private var isPressed = false
    private var isShowingCopied = false
    private var resetWorkItem: DispatchWorkItem?

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        toolTip = "复制文本 (⌘C)"
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var intrinsicContentSize: NSSize {
        let titleText = isShowingCopied ? "已复制" : "复制"
        let attr = NSAttributedString(string: titleText, attributes: [.font: font])
        let textW = ceil(attr.size().width)
        // 7pt left + 11pt symbol + 3.5pt gap + textW + 7.5pt right
        return NSSize(width: 29.0 + textW, height: 20.0)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef {
            removeTrackingArea(trackingAreaRef)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        refreshAppearance()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        isPressed = false
        refreshAppearance()
    }

    override func mouseDown(with event: NSEvent) {
        isPressed = true
        refreshAppearance()
    }

    override func mouseUp(with event: NSEvent) {
        let wasPressed = isPressed
        isPressed = false
        refreshAppearance()
        let loc = convert(event.locationInWindow, from: nil)
        if wasPressed && bounds.contains(loc) {
            onTrigger?()
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshAppearance()
    }

    func flashCopied() {
        resetWorkItem?.cancel()
        isShowingCopied = true
        invalidateIntrinsicContentSize()
        refreshAppearance()

        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.isShowingCopied = false
            self.invalidateIntrinsicContentSize()
            self.refreshAppearance()
        }
        resetWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.1, execute: work)
    }

    func refreshAppearance() {
        needsDisplay = true
    }

    override func isAccessibilityElement() -> Bool {
        true
    }

    override func accessibilityRole() -> NSAccessibility.Role? {
        .button
    }

    override func accessibilityLabel() -> String? {
        isShowingCopied ? "已复制文本" : "复制文本"
    }

    override func accessibilityPerformPress() -> Bool {
        onTrigger?()
        return true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard bounds.width > 2, bounds.height > 2,
              let ctx = NSGraphicsContext.current?.cgContext else {
            return
        }

        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let bgColor: NSColor
            let borderColor: NSColor
            let fgColor: NSColor

            if isShowingCopied {
                bgColor = NSColor.systemGreen.withAlphaComponent(isDark ? 0.24 : 0.15)
                borderColor = NSColor.systemGreen.withAlphaComponent(isDark ? 0.46 : 0.30)
                fgColor = isDark ? .systemGreen : NSColor(srgbRed: 0.08, green: 0.54, blue: 0.24, alpha: 1.0)
            } else if isPressed {
                bgColor = NSColor.controlAccentColor.withAlphaComponent(isDark ? 0.36 : 0.22)
                borderColor = NSColor.controlAccentColor.withAlphaComponent(isDark ? 0.52 : 0.34)
                fgColor = .controlAccentColor
            } else if isHovered {
                bgColor = NSColor.controlAccentColor.withAlphaComponent(isDark ? 0.26 : 0.13)
                borderColor = NSColor.controlAccentColor.withAlphaComponent(isDark ? 0.44 : 0.28)
                fgColor = .controlAccentColor
            } else {
                bgColor = isDark
                    ? NSColor.white.withAlphaComponent(0.085)
                    : NSColor.black.withAlphaComponent(0.048)
                borderColor = isDark
                    ? NSColor.white.withAlphaComponent(0.14)
                    : NSColor.black.withAlphaComponent(0.08)
                fgColor = .secondaryLabelColor
            }

            ctx.saveGState()
            let outerPath = PinUtilities.continuousRoundedPath(in: bounds, radius: 6.0)
            ctx.addPath(outerPath)
            ctx.clip()

            ctx.setFillColor(bgColor.cgColor)
            ctx.fill(bounds)

            // Crisp 0.5pt border (`white 0.14` dark / `black 0.08` light)
            let strokePath = PinUtilities.continuousRoundedPath(
                in: bounds.insetBy(dx: 0.25, dy: 0.25),
                radius: 5.75
            )
            ctx.addPath(strokePath)
            ctx.setLineWidth(0.5)
            ctx.setStrokeColor(borderColor.cgColor)
            ctx.strokePath()

            let midY = bounds.midY
            let symbolName = isShowingCopied ? "checkmark" : "doc.on.doc"
            let titleText = isShowingCopied ? "已复制" : "复制"
            let symConfig = NSImage.SymbolConfiguration(pointSize: 9.5, weight: .semibold)
            if let sym = NSImage(systemSymbolName: symbolName, accessibilityDescription: titleText)?
                .withSymbolConfiguration(symConfig) {
                let symSize = sym.size
                let symRect = CGRect(
                    x: 7.0 + (11.0 - symSize.width) * 0.5,
                    y: midY - symSize.height * 0.5,
                    width: symSize.width,
                    height: symSize.height
                )
                drawTintedSymbol(sym, in: symRect, tint: fgColor, in: ctx)
            }

            _ = drawOpticallyCenteredText(
                titleText,
                font: font,
                color: fgColor,
                atX: 21.5,
                centerY: midY,
                in: ctx
            )

            ctx.restoreGState()
        }
    }
}

private final class PinSelectableTextView: NSTextView {
    var onDoubleClick: (() -> Void)?
    var onRequestContextMenu: ((NSEvent) -> Void)?
    var onScroll: ((NSEvent) -> Bool)?
    var onMagnify: ((NSEvent) -> Bool)?
    var onSmartMagnify: ((NSEvent) -> Bool)?
    var onKeyDown: ((NSEvent) -> Bool)?
    var onEscape: (() -> Bool)?
    var onBeginCommandDragOut: ((NSEvent) -> Void)?

    private var pendingCommandDownEvent: NSEvent?
    private var commandDownScreenPoint: CGPoint?
    private var didTriggerCommandDrag = false

    override func writeSelection(to pboard: NSPasteboard, types: [NSPasteboard.PasteboardType]) -> Bool {
        let sel = selectedRange()
        guard sel.length > 0 else {
            return super.writeSelection(to: pboard, types: types)
        }
        let raw = (string as NSString).substring(with: sel)
        let cleaned = PinCodeSyntaxHighlighter.stripSoftBreaks(raw)
        pboard.clearContents()
        return pboard.setString(cleaned, forType: .string)
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeKeyAndOrderFront(nil)
        didTriggerCommandDrag = false
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

        if flags.contains(.command) {
            pendingCommandDownEvent = event
            commandDownScreenPoint = NSEvent.mouseLocation
            return
        }
        pendingCommandDownEvent = nil
        commandDownScreenPoint = nil

        if event.clickCount == 2 {
            onDoubleClick?()
            return
        }
        super.mouseDown(with: event)
    }

    override func mouseDragged(with event: NSEvent) {
        if let downEvent = pendingCommandDownEvent, let start = commandDownScreenPoint {
            if !didTriggerCommandDrag {
                let now = NSEvent.mouseLocation
                if hypot(now.x - start.x, now.y - start.y) >= 3.0 {
                    didTriggerCommandDrag = true
                    pendingCommandDownEvent = nil
                    onBeginCommandDragOut?(downEvent)
                }
            }
            return
        }
        super.mouseDragged(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        if pendingCommandDownEvent != nil || didTriggerCommandDrag {
            pendingCommandDownEvent = nil
            commandDownScreenPoint = nil
            didTriggerCommandDrag = false
            return
        }
        super.mouseUp(with: event)
    }

    override func rightMouseDown(with event: NSEvent) {
        window?.makeKeyAndOrderFront(nil)
        onRequestContextMenu?(event)
    }

    override func cancelOperation(_ sender: Any?) {
        if selectedRange().length > 0 {
            setSelectedRange(NSRange(location: 0, length: 0))
            return
        }
        if onEscape?() == true { return }
        super.cancelOperation(sender)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            if selectedRange().length > 0 {
                setSelectedRange(NSRange(location: 0, length: 0))
                return
            }
            if onEscape?() == true { return }
        }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        // Allow Shift+Arrows to extend an active text selection; otherwise let PinPanel handle micro-nudges & Space.
        let isExtendingSelection = flags == .shift && selectedRange().length > 0
        if !isExtendingSelection, onKeyDown?(event) == true {
            return
        }
        super.keyDown(with: event)
    }

    override func scrollWheel(with event: NSEvent) {
        if onScroll?(event) == true { return }
        super.scrollWheel(with: event)
    }

    override func magnify(with event: NSEvent) {
        if onMagnify?(event) == true { return }
        super.magnify(with: event)
    }

    override func smartMagnify(with event: NSEvent) {
        if onSmartMagnify?(event) == true { return }
        super.smartMagnify(with: event)
    }
}

// MARK: - PinMiniBadgeView

final class PinMiniBadgeView: NSVisualEffectView {
    var onDoubleClick: (() -> Void)?
    var onExpandRequested: (() -> Void)?
    var onRequestContextMenu: ((NSEvent) -> Void)?
    var onResolveDragOrigin: ((CGPoint, NSEvent.ModifierFlags) -> CGPoint)?
    var onBeginCommandDragOut: ((NSView, NSEvent) -> Void)?

    private let backdropView = PinMiniBadgeBackdropView()
    private let labelView: PinMiniLabelView
    private let expandButton = PinMiniExpandButton()
    private let dragTracker = PinSurfaceDragTracker()
    private var trackingAreaRef: NSTrackingArea?
    private var lastMaskSize: NSSize = .zero

    var preferredCapsuleWidth: CGFloat {
        let textWidth = ceil(labelView.intrinsicContentSize.width)
        // 6pt left + 22pt badge + 8pt gap + textWidth + 8pt gap + 22pt expand circle + 6pt right
        return PinUtilities.clamp(72.0 + textWidth, min: 126.0, max: 198.0)
    }

    init(thumbnail: NSImage?, title: String, isCodeText: Bool = false) {
        self.labelView = PinMiniLabelView(title: title)
        super.init(frame: .zero)
        material = .hudWindow
        blendingMode = .behindWindow
        state = .active
        wantsLayer = true
        layer?.cornerRadius = PinConstants.miniBadgeHeight / 2
        layer?.cornerCurve = .circular
        layer?.masksToBounds = true

        backdropView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(backdropView)

        let leadingBadge: NSView
        if let thumbnail {
            let thumbView = PinMiniThumbView(thumbnail: thumbnail)
            thumbView.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                thumbView.widthAnchor.constraint(equalToConstant: 22),
                thumbView.heightAnchor.constraint(equalToConstant: 22)
            ])
            leadingBadge = thumbView
        } else {
            let symbolHost = PinMiniSymbolBadgeView(
                symbolName: isCodeText ? "chevron.left.forwardslash.chevron.right" : "note.text"
            )
            symbolHost.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                symbolHost.widthAnchor.constraint(equalToConstant: 22),
                symbolHost.heightAnchor.constraint(equalToConstant: 22)
            ])
            leadingBadge = symbolHost
        }

        labelView.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        labelView.translatesAutoresizingMaskIntoConstraints = false

        expandButton.translatesAutoresizingMaskIntoConstraints = false
        expandButton.toolTip = "展开贴图 (双击 / Space)"
        expandButton.onClick = { [weak self] in
            if let onExpand = self?.onExpandRequested {
                onExpand()
            } else {
                self?.onDoubleClick?()
            }
        }

        addSubview(leadingBadge)
        addSubview(labelView)
        addSubview(expandButton)

        NSLayoutConstraint.activate([
            backdropView.leadingAnchor.constraint(equalTo: leadingAnchor),
            backdropView.trailingAnchor.constraint(equalTo: trailingAnchor),
            backdropView.topAnchor.constraint(equalTo: topAnchor),
            backdropView.bottomAnchor.constraint(equalTo: bottomAnchor),

            leadingBadge.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            leadingBadge.centerYAnchor.constraint(equalTo: centerYAnchor),

            expandButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            expandButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            expandButton.widthAnchor.constraint(equalToConstant: 22),
            expandButton.heightAnchor.constraint(equalToConstant: 22),

            labelView.leadingAnchor.constraint(equalTo: leadingBadge.trailingAnchor, constant: 8),
            labelView.trailingAnchor.constraint(equalTo: expandButton.leadingAnchor, constant: -8),
            labelView.centerYAnchor.constraint(equalTo: centerYAnchor),
            labelView.heightAnchor.constraint(equalToConstant: 22)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        if bounds.size != lastMaskSize && bounds.width >= 2 && bounds.height >= 2 {
            lastMaskSize = bounds.size
            maskImage = PinUtilities.makeRoundedMaskImage(
                size: bounds.size,
                radius: bounds.height * 0.5,
                isCapsule: true,
                scale: window?.backingScaleFactor ?? 2.0
            )
        }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        lastMaskSize = .zero
        needsLayout = true
        needsDisplay = true
    }

    override func accessibilityRole() -> NSAccessibility.Role? {
        .group
    }

    override func accessibilityLabel() -> String? {
        "已折叠贴图浮标"
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef {
            removeTrackingArea(trackingAreaRef)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        backdropView.isHovered = true
    }

    override func mouseExited(with event: NSEvent) {
        backdropView.isHovered = false
    }

    override func mouseDown(with event: NSEvent) {
        dragTracker.beginMouseDown(with: event, in: self, onDoubleClick: onDoubleClick)
    }

    override func mouseDragged(with event: NSEvent) {
        dragTracker.updateMouseDragged(
            with: event,
            in: self,
            resolveSnappedOrigin: onResolveDragOrigin,
            beginCommandDragOut: onBeginCommandDragOut
        )
    }

    override func mouseUp(with event: NSEvent) {
        dragTracker.endMouseUp()
    }

    override func rightMouseDown(with event: NSEvent) {
        window?.makeKeyAndOrderFront(nil)
        onRequestContextMenu?(event)
    }
}

private final class PinMiniBadgeBackdropView: NSView {
    var isHovered = false {
        didSet {
            if isHovered != oldValue {
                needsDisplay = true
            }
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard bounds.width > 2, bounds.height > 2,
              let ctx = NSGraphicsContext.current?.cgContext else {
            return
        }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let fill: NSColor
            if isDark {
                fill = NSColor(srgbRed: 0.14, green: 0.15, blue: 0.18, alpha: isHovered ? 0.94 : 0.88)
            } else {
                fill = NSColor(srgbRed: 0.98, green: 0.99, blue: 1.00, alpha: isHovered ? 0.97 : 0.93)
            }
            ctx.saveGState()
            let capsulePath = PinUtilities.roundedPath(in: bounds, radius: bounds.height * 0.5, isCapsule: true)
            ctx.addPath(capsulePath)
            ctx.clip()
            ctx.setFillColor(fill.cgColor)
            ctx.fill(bounds)
            ctx.restoreGState()
        }
    }
}

private final class PinMiniThumbView: NSView {
    private let thumbnail: NSImage

    init(thumbnail: NSImage) {
        self.thumbnail = thumbnail
        super.init(frame: .zero)
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func draw(_ dirtyRect: NSRect) {
        guard bounds.width > 2, bounds.height > 2,
              let ctx = NSGraphicsContext.current?.cgContext else {
            return
        }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ctx.saveGState()
            let circle = CGPath(ellipseIn: bounds, transform: nil)
            ctx.addPath(circle)
            ctx.clip()

            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
            thumbnail.draw(in: bounds)
            NSGraphicsContext.restoreGraphicsState()

            let rimCircle = CGPath(ellipseIn: bounds.insetBy(dx: 0.25, dy: 0.25), transform: nil)
            ctx.addPath(rimCircle)
            ctx.setLineWidth(0.5)
            ctx.setStrokeColor((isDark
                ? NSColor.white.withAlphaComponent(0.26)
                : NSColor.black.withAlphaComponent(0.14)).cgColor)
            ctx.strokePath()
            ctx.restoreGState()
        }
    }
}

private final class PinMiniLabelView: NSView {
    private let title: String
    private let font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)

    init(title: String) {
        self.title = title
        super.init(frame: .zero)
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override var intrinsicContentSize: NSSize {
        let attr = NSAttributedString(string: title, attributes: [.font: font])
        return NSSize(width: ceil(attr.size().width), height: 22.0)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext, bounds.width > 2 else { return }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            ctx.saveGState()
            ctx.clip(to: bounds)
            let attr = NSAttributedString(
                string: title,
                attributes: [
                    .font: font,
                    .foregroundColor: NSColor.labelColor
                ]
            )
            let fullLine = CTLineCreateWithAttributedString(attr)
            let fullWidth = CGFloat(CTLineGetTypographicBounds(fullLine, nil, nil, nil))
            let lineToDraw: CTLine
            if fullWidth > bounds.width {
                let tokenAttr = NSAttributedString(
                    string: "…",
                    attributes: [.font: font, .foregroundColor: NSColor.labelColor]
                )
                let tokenLine = CTLineCreateWithAttributedString(tokenAttr)
                lineToDraw = CTLineCreateTruncatedLine(fullLine, Double(bounds.width), .end, tokenLine) ?? fullLine
            } else {
                lineToDraw = fullLine
            }
            let inkBounds = CTLineGetBoundsWithOptions(lineToDraw, [.useGlyphPathBounds])
            let baselineY = bounds.midY - inkBounds.midY
            ctx.textMatrix = .identity
            ctx.textPosition = CGPoint(x: 0, y: baselineY)
            CTLineDraw(lineToDraw, ctx)
            ctx.restoreGState()
        }
    }
}

private final class PinMiniSymbolBadgeView: NSView {
    private let symbolName: String

    init(symbolName: String) {
        self.symbolName = symbolName
        super.init(frame: .zero)
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard bounds.width > 2, bounds.height > 2,
              let ctx = NSGraphicsContext.current?.cgContext else {
            return
        }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ctx.saveGState()
            let circle = CGPath(ellipseIn: bounds, transform: nil)
            ctx.addPath(circle)
            ctx.setFillColor(NSColor.controlAccentColor.withAlphaComponent(isDark ? 0.24 : 0.13).cgColor)
            ctx.fillPath()

            let config = NSImage.SymbolConfiguration(pointSize: 10.5, weight: .semibold)
            if let sym = NSImage(systemSymbolName: symbolName, accessibilityDescription: "文本贴图")?
                .withSymbolConfiguration(config) {
                let sz = sym.size
                let rect = CGRect(
                    x: bounds.midX - sz.width * 0.5,
                    y: bounds.midY - sz.height * 0.5,
                    width: sz.width,
                    height: sz.height
                )
                drawTintedSymbol(sym, in: rect, tint: .controlAccentColor, in: ctx)
            }
            ctx.restoreGState()
        }
    }
}

private final class PinMiniExpandButton: NSView {
    var onClick: (() -> Void)?
    private var trackingAreaRef: NSTrackingArea?
    private var isHovered = false
    private var isPressed = false

    init() {
        super.init(frame: .zero)
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef {
            removeTrackingArea(trackingAreaRef)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        isPressed = false
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        isPressed = true
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        let wasPressed = isPressed
        isPressed = false
        needsDisplay = true
        let loc = convert(event.locationInWindow, from: nil)
        if wasPressed && bounds.contains(loc) {
            onClick?()
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func isAccessibilityElement() -> Bool {
        true
    }

    override func accessibilityRole() -> NSAccessibility.Role? {
        .button
    }

    override func accessibilityLabel() -> String? {
        "展开贴图"
    }

    override func accessibilityPerformPress() -> Bool {
        onClick?()
        return true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard bounds.width > 2, bounds.height > 2,
              let ctx = NSGraphicsContext.current?.cgContext else {
            return
        }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let bg: NSColor
            let fg: NSColor
            if isPressed {
                bg = NSColor.controlAccentColor.withAlphaComponent(isDark ? 0.40 : 0.24)
                fg = .controlAccentColor
            } else if isHovered {
                bg = NSColor.controlAccentColor.withAlphaComponent(isDark ? 0.30 : 0.16)
                fg = .controlAccentColor
            } else {
                bg = isDark
                    ? NSColor.white.withAlphaComponent(0.09)
                    : NSColor.black.withAlphaComponent(0.055)
                fg = .secondaryLabelColor
            }

            ctx.saveGState()
            let circle = CGPath(ellipseIn: bounds, transform: nil)
            ctx.addPath(circle)
            ctx.setFillColor(bg.cgColor)
            ctx.fillPath()

            let config = NSImage.SymbolConfiguration(pointSize: 9.5, weight: .semibold)
            if let sym = NSImage(
                systemSymbolName: "arrow.up.left.and.arrow.down.right",
                accessibilityDescription: "展开贴图"
            )?.withSymbolConfiguration(config) {
                let sz = sym.size
                let rect = CGRect(
                    x: bounds.midX - sz.width * 0.5,
                    y: bounds.midY - sz.height * 0.5,
                    width: sz.width,
                    height: sz.height
                )
                drawTintedSymbol(sym, in: rect, tint: fg, in: ctx)
            }
            ctx.restoreGState()
        }
    }
}

// MARK: - PinActionStripView

enum PinActionButtonID: Hashable {
    case copy
    case annotate
    case ocr
    case save
    case lock
    case collapse
    case close
}

struct PinActionButtonSpec {
    let id: PinActionButtonID
    let symbolName: String
    let tooltip: String
    let accessibilityTitle: String
    let isDestructive: Bool
    let action: () -> Void

    init(
        id: PinActionButtonID,
        symbolName: String,
        tooltip: String,
        accessibilityTitle: String? = nil,
        isDestructive: Bool,
        action: @escaping () -> Void
    ) {
        self.id = id
        self.symbolName = symbolName
        self.tooltip = tooltip
        self.accessibilityTitle = accessibilityTitle ?? Self.stripShortcutSuffix(from: tooltip)
        self.isDestructive = isDestructive
        self.action = action
    }

    private static func stripShortcutSuffix(from raw: String) -> String {
        if let idx = raw.firstIndex(of: "(") {
            let prefix = raw[..<idx].trimmingCharacters(in: .whitespaces)
            if !prefix.isEmpty { return prefix }
        }
        return raw
    }
}

final class PinActionIconButton: NSView {
    var onTrigger: (() -> Void)?
    private let symbolName: String
    private let accessibleTitle: String
    private var trackingAreaRef: NSTrackingArea?
    private var isHovered = false
    private var isPressed = false
    var isActiveState = false {
        didSet {
            if isActiveState != oldValue {
                needsDisplay = true
            }
        }
    }
    let isDestructiveAction: Bool

    init(symbolName: String, tooltip: String, accessibilityTitle: String, isDestructive: Bool) {
        self.symbolName = symbolName
        self.accessibleTitle = accessibilityTitle
        self.isDestructiveAction = isDestructive
        super.init(frame: .zero)
        wantsLayer = true
        self.toolTip = tooltip
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func isAccessibilityElement() -> Bool {
        true
    }

    override func accessibilityRole() -> NSAccessibility.Role? {
        .button
    }

    override func accessibilityLabel() -> String? {
        isActiveState ? "\(accessibleTitle)（已开启）" : accessibleTitle
    }

    override func accessibilityPerformPress() -> Bool {
        onTrigger?()
        return true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        isPressed = false
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        isPressed = true
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        let wasPressed = isPressed
        isPressed = false
        needsDisplay = true
        let loc = convert(event.locationInWindow, from: nil)
        if wasPressed && bounds.contains(loc) {
            onTrigger?()
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard bounds.width > 2, bounds.height > 2,
              let ctx = NSGraphicsContext.current?.cgContext else {
            return
        }
        let bgColor: NSColor?
        let fgColor: NSColor
        if isActiveState {
            let alpha: CGFloat = isPressed ? 0.80 : (isHovered ? 1.0 : 0.92)
            bgColor = NSColor.controlAccentColor.withAlphaComponent(alpha)
            fgColor = .white
        } else if isPressed || isHovered {
            if isDestructiveAction {
                bgColor = NSColor.systemRed.withAlphaComponent(isPressed ? 0.42 : 0.30)
                fgColor = NSColor(srgbRed: 1.0, green: 0.42, blue: 0.40, alpha: 1.0)
            } else {
                bgColor = NSColor.white.withAlphaComponent(isPressed ? 0.28 : 0.18)
                fgColor = .white
            }
        } else {
            bgColor = nil
            fgColor = isDestructiveAction
                ? NSColor(srgbRed: 1.0, green: 0.45, blue: 0.42, alpha: 0.95)
                : NSColor.white.withAlphaComponent(0.92)
        }

        ctx.saveGState()
        if let bgColor {
            let pillPath = PinUtilities.continuousRoundedPath(in: bounds, radius: 6.5)
            ctx.addPath(pillPath)
            ctx.setFillColor(bgColor.cgColor)
            ctx.fillPath()
        }

        let config = NSImage.SymbolConfiguration(pointSize: 12.0, weight: .medium)
        if let sym = NSImage(systemSymbolName: symbolName, accessibilityDescription: toolTip)?
            .withSymbolConfiguration(config) {
            let sz = sym.size
            let rect = CGRect(
                x: bounds.midX - sz.width * 0.5,
                y: bounds.midY - sz.height * 0.5,
                width: sz.width,
                height: sz.height
            )
            drawTintedSymbol(sym, in: rect, tint: fgColor, in: ctx)
        }
        ctx.restoreGState()
    }
}

private final class PinActionStripBackdropView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func draw(_ dirtyRect: NSRect) {
        guard bounds.width > 2, bounds.height > 2,
              let ctx = NSGraphicsContext.current?.cgContext else {
            return
        }
        ctx.saveGState()
        let path = PinUtilities.continuousRoundedPath(in: bounds, radius: 9.5)
        ctx.addPath(path)
        ctx.clip()
        ctx.setFillColor(NSColor(calibratedWhite: 0.08, alpha: 0.82).cgColor)
        ctx.fill(bounds)

        let rimPath = PinUtilities.continuousRoundedPath(in: bounds.insetBy(dx: 0.25, dy: 0.25), radius: 9.25)
        ctx.addPath(rimPath)
        ctx.setLineWidth(0.5)
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.22).cgColor)
        ctx.strokePath()
        ctx.restoreGState()
    }
}

final class PinActionStripView: NSVisualEffectView {
    private let backdropView = PinActionStripBackdropView()
    private var buttonsByID: [PinActionButtonID: PinActionIconButton] = [:]
    private var targetVisibility = false
    private var lastMaskSize: NSSize = .zero

    init(buttons: [PinActionButtonSpec]) {
        super.init(frame: .zero)
        material = .hudWindow
        blendingMode = .withinWindow
        state = .active
        appearance = NSAppearance(named: .darkAqua)
        wantsLayer = true
        layer?.cornerRadius = 9.5
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        alphaValue = 0.0
        isHidden = true

        backdropView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(backdropView)

        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.spacing = 2
        stack.alignment = .centerY
        stack.edgeInsets = NSEdgeInsets(top: 3, left: 3, bottom: 3, right: 3)
        stack.translatesAutoresizingMaskIntoConstraints = false

        for spec in buttons {
            let button = PinActionIconButton(
                symbolName: spec.symbolName,
                tooltip: spec.tooltip,
                accessibilityTitle: spec.accessibilityTitle,
                isDestructive: spec.isDestructive
            )
            button.onTrigger = spec.action
            button.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                button.widthAnchor.constraint(equalToConstant: 24),
                button.heightAnchor.constraint(equalToConstant: 22)
            ])
            buttonsByID[spec.id] = button
            stack.addArrangedSubview(button)
        }

        addSubview(stack)
        NSLayoutConstraint.activate([
            backdropView.leadingAnchor.constraint(equalTo: leadingAnchor),
            backdropView.trailingAnchor.constraint(equalTo: trailingAnchor),
            backdropView.topAnchor.constraint(equalTo: topAnchor),
            backdropView.bottomAnchor.constraint(equalTo: bottomAnchor),

            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        if bounds.size != lastMaskSize && bounds.width >= 2 && bounds.height >= 2 {
            lastMaskSize = bounds.size
            maskImage = PinUtilities.makeRoundedMaskImage(
                size: bounds.size,
                radius: 9.5,
                isCapsule: false,
                scale: window?.backingScaleFactor ?? 2.0
            )
        }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        lastMaskSize = .zero
        needsLayout = true
        needsDisplay = true
    }

    func setActive(_ active: Bool, for id: PinActionButtonID) {
        buttonsByID[id]?.isActiveState = active
    }

    func setVisible(_ visible: Bool, animated: Bool = true) {
        let shouldAnimate = animated && !PinUtilities.shouldReduceMotion
        if !shouldAnimate {
            targetVisibility = visible
            alphaValue = visible ? 1.0 : 0.0
            isHidden = !visible
            return
        }
        guard visible != targetVisibility || (visible && isHidden) else { return }
        targetVisibility = visible

        if visible {
            isHidden = false
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.12
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                animator().alphaValue = 1.0
            }
        } else {
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.12
                ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
                animator().alphaValue = 0.0
            }, completionHandler: { [weak self] in
                guard let self, !self.targetVisibility else { return }
                self.isHidden = true
            })
        }
    }
}

// MARK: - PinLockBadgeView

final class PinLockBadgeView: NSView {
    private let font = NSFont.systemFont(ofSize: 10.5, weight: .semibold)
    private let titleText = "穿透锁定"

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        isHidden = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var intrinsicContentSize: NSSize {
        let attr = NSAttributedString(string: titleText, attributes: [.font: font])
        return NSSize(width: ceil(attr.size().width) + 27.0, height: 22.0)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func draw(_ dirtyRect: NSRect) {
        guard bounds.width > 2, bounds.height > 2,
              let ctx = NSGraphicsContext.current?.cgContext else {
            return
        }
        ctx.saveGState()
        let path = PinUtilities.continuousRoundedPath(in: bounds, radius: 7.5)
        ctx.addPath(path)
        ctx.clip()

        ctx.setFillColor(NSColor(calibratedWhite: 0.08, alpha: 0.84).cgColor)
        ctx.fill(bounds)

        let borderPath = PinUtilities.continuousRoundedPath(
            in: bounds.insetBy(dx: 0.38, dy: 0.38),
            radius: 7.12
        )
        ctx.addPath(borderPath)
        ctx.setLineWidth(0.75)
        ctx.setStrokeColor(NSColor.systemOrange.withAlphaComponent(0.88).cgColor)
        ctx.strokePath()

        let midY = bounds.midY
        let config = NSImage.SymbolConfiguration(pointSize: 9.5, weight: .semibold)
        if let sym = NSImage(systemSymbolName: "lock.fill", accessibilityDescription: titleText)?
            .withSymbolConfiguration(config) {
            let sz = sym.size
            let rect = CGRect(
                x: 7.0,
                y: midY - sz.height * 0.5,
                width: sz.width,
                height: sz.height
            )
            drawTintedSymbol(sym, in: rect, tint: .systemOrange, in: ctx)
        }

        _ = drawOpticallyCenteredText(
            titleText,
            font: font,
            color: .white,
            atX: 20.0,
            centerY: midY,
            in: ctx
        )
        ctx.restoreGState()
    }
}

// MARK: - PinHUDToastView

final class PinHUDToastView: NSView {
    private let font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold)
    private let horizontalPad: CGFloat = 11.5
    private let pillHeight: CGFloat = 24.0
    private var messageText: String = ""
    private var dismissWorkItem: DispatchWorkItem?

    var currentMessageForTesting: String {
        messageText
    }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        alphaValue = 0.0
        isHidden = true
        setContentHuggingPriority(.required, for: .horizontal)
        setContentHuggingPriority(.required, for: .vertical)
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .vertical)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var intrinsicContentSize: NSSize {
        guard !messageText.isEmpty else {
            return NSSize(width: 44.0, height: pillHeight)
        }
        let attr = NSAttributedString(string: messageText, attributes: [.font: font])
        let line = CTLineCreateWithAttributedString(attr)
        let typoW = ceil(CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)))
        return NSSize(width: max(44.0, typoW + horizontalPad * 2.0), height: pillHeight)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    func showImmediate(message: String) {
        dismissWorkItem?.cancel()
        dismissWorkItem = nil
        messageText = message
        invalidateIntrinsicContentSize()
        isHidden = false
        alphaValue = 1.0
        needsDisplay = true
    }

    func show(message: String, duration: TimeInterval = 0.90) {
        dismissWorkItem?.cancel()
        messageText = message
        invalidateIntrinsicContentSize()
        superview?.layoutSubtreeIfNeeded()
        needsDisplay = true
        isHidden = false
        if PinUtilities.shouldReduceMotion {
            alphaValue = 1.0
        } else {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.10
                animator().alphaValue = 1.0
            }
        }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            if PinUtilities.shouldReduceMotion {
                self.alphaValue = 0.0
                self.isHidden = true
            } else {
                NSAnimationContext.runAnimationGroup({ ctx in
                    ctx.duration = 0.18
                    self.animator().alphaValue = 0.0
                }, completionHandler: { [weak self] in
                    if self?.alphaValue == 0.0 {
                        self?.isHidden = true
                    }
                })
            }
        }
        dismissWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard bounds.width > 6, bounds.height > 6,
              !messageText.isEmpty,
              let ctx = NSGraphicsContext.current?.cgContext else {
            return
        }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let radius = bounds.height * 0.5
            let fill = isDark
                ? NSColor(srgbRed: 0.08, green: 0.09, blue: 0.12, alpha: 0.90)
                : NSColor(srgbRed: 0.10, green: 0.12, blue: 0.16, alpha: 0.88)

            ctx.saveGState()
            let capsulePath = PinUtilities.roundedPath(in: bounds, radius: radius, isCapsule: true)
            ctx.addPath(capsulePath)
            ctx.clip()
            ctx.setFillColor(fill.cgColor)
            ctx.fill(bounds)

            // Dual-contrast capsule rim: outer dark shadow hairline (for bright white images)
            // + inner subtle white highlight (for dark/black images)
            let outerRect = bounds.insetBy(dx: 0.25, dy: 0.25)
            let outerPath = PinUtilities.roundedPath(in: outerRect, radius: outerRect.height * 0.5, isCapsule: true)
            ctx.addPath(outerPath)
            ctx.setLineWidth(0.5)
            ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.42).cgColor)
            ctx.strokePath()

            let innerRect = bounds.insetBy(dx: 0.75, dy: 0.75)
            if innerRect.width > 2, innerRect.height > 2 {
                let innerPath = PinUtilities.roundedPath(in: innerRect, radius: innerRect.height * 0.5, isCapsule: true)
                ctx.addPath(innerPath)
                ctx.setLineWidth(0.5)
                ctx.setStrokeColor(NSColor.white.withAlphaComponent(isDark ? 0.26 : 0.24).cgColor)
                ctx.strokePath()
            }

            let fg = NSColor.white.withAlphaComponent(0.97)
            let availTextW = max(8.0, bounds.width - horizontalPad * 2.0)
            let textClipRect = CGRect(
                x: horizontalPad,
                y: 0,
                width: availTextW,
                height: bounds.height
            )
            ctx.clip(to: textClipRect)

            let fullAttr = NSAttributedString(
                string: messageText,
                attributes: [.font: font, .foregroundColor: fg]
            )
            let fullLine = CTLineCreateWithAttributedString(fullAttr)
            let fullW = CGFloat(CTLineGetTypographicBounds(fullLine, nil, nil, nil))
            let lineToDraw: CTLine
            if fullW > availTextW + 0.5 {
                let tokenLine = CTLineCreateWithAttributedString(
                    NSAttributedString(string: "…", attributes: [.font: font, .foregroundColor: fg])
                )
                lineToDraw = CTLineCreateTruncatedLine(fullLine, Double(availTextW), .end, tokenLine) ?? fullLine
            } else {
                lineToDraw = fullLine
            }
            let drawnW = CGFloat(CTLineGetTypographicBounds(lineToDraw, nil, nil, nil))
            let inkBounds = CTLineGetBoundsWithOptions(lineToDraw, [.useGlyphPathBounds])
            let drawX = max(horizontalPad, (bounds.width - drawnW) * 0.5)
            let baselineY = bounds.midY - inkBounds.midY

            ctx.textMatrix = .identity
            ctx.textPosition = CGPoint(x: drawX, y: baselineY)
            CTLineDraw(lineToDraw, ctx)
            ctx.restoreGState()
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }
}

// MARK: - PinOCRPopoverViewController

final class PinOCRPopoverViewController: NSViewController {
    static let popoverWidth: CGFloat = 384.0
    static let minPopoverHeight: CGFloat = 140.0
    static let maxPopoverHeight: CGFloat = 360.0

    private static let outerPadX: CGFloat = 14.0
    private static let cardInnerPadX: CGFloat = 10.0
    private static let cardInnerPadY: CGFloat = 8.0
    private static let bodyFont = NSFont.systemFont(ofSize: 12.5, weight: .regular)
    private static let bodyLineSpacing: CGFloat = 3.0

    private let result: OCRAnalysisResult
    private let displayText: String
    private let onCopyText: (String) -> Void
    private let onOpenURL: ((URL) -> Void)?
    private let onClearHighlights: () -> Void
    private let onClose: () -> Void

    private(set) var ocrTextViewForTesting: NSTextView?
    private(set) var textSectionHeaderForTesting: NSView?
    private(set) var detectedOpenableQRURLs: [URL] = []

    var computedPopoverSize: NSSize {
        _ = view
        return preferredContentSize
    }

    init(
        result: OCRAnalysisResult,
        onCopyText: @escaping (String) -> Void,
        onOpenURL: ((URL) -> Void)? = nil,
        onClearHighlights: @escaping () -> Void,
        onClose: @escaping () -> Void
    ) {
        self.result = result
        self.displayText = result.fullText.trimmingCharacters(in: .newlines)
        self.onCopyText = onCopyText
        self.onOpenURL = onOpenURL
        self.onClearHighlights = onClearHighlights
        self.onClose = onClose
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    static func validWebURL(from rawPayload: String) -> URL? {
        let trimmed = rawPayload.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = components.host,
              !host.isEmpty,
              let url = components.url else {
            return nil
        }
        return url
    }

    override func loadView() {
        let trimmedCheck = displayText.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasText = !trimmedCheck.isEmpty
        let hasQR = !result.qrPayloads.isEmpty
        let width = Self.popoverWidth
        let cardWidth = width - Self.outerPadX * 2.0
        let textColumnWidth = cardWidth - Self.cardInnerPadX * 2.0
        let flushContentLeading = Self.outerPadX + Self.cardInnerPadX

        // Fixed outer vertical chrome:
        // top(11) + header(20) + gap(7) + hairline(1) + topContentGap(8) = 47pt
        // bottomContentGap(10) + footer(28) + bottom(12) = 50pt -> total fixed chrome = 97pt
        let topChromeHeight: CGFloat = 47.0
        let bottomChromeHeight: CGFloat = 50.0
        let outerChromeHeight = topChromeHeight + bottomChromeHeight

        let qrCount = result.qrPayloads.count
        let rawQRListHeight: CGFloat = hasQR
            ? CGFloat(qrCount) * 34.0 + CGFloat(max(0, qrCount - 1)) * 6.0
            : 0.0
        let qrListCap: CGFloat = hasText ? 86.0 : 194.0
        let qrListHeight = min(rawQRListHeight, qrListCap)
        let qrSectionHeight: CGFloat = hasQR ? (14.0 + 5.0 + qrListHeight) : 0.0
        let interSectionGap: CGFloat = (hasQR && hasText) ? 9.0 : 0.0

        let idealTextCardHeight: CGFloat
        if hasText {
            let measured = Self.measureExactTextHeight(
                displayText,
                width: textColumnWidth,
                font: Self.bodyFont,
                lineSpacing: Self.bodyLineSpacing
            )
            idealTextCardHeight = max(34.0, ceil(measured) + Self.cardInnerPadY * 2.0)
        } else {
            idealTextCardHeight = 0.0
        }
        let textSectionHeaderAndGap: CGFloat = hasText ? (14.0 + 5.0) : 0.0

        let rawTotalHeight: CGFloat
        if !hasQR && !hasText {
            rawTotalHeight = outerChromeHeight + 43.0
        } else {
            rawTotalHeight = outerChromeHeight
                + qrSectionHeight
                + interSectionGap
                + textSectionHeaderAndGap
                + idealTextCardHeight
        }

        let totalHeight = PinUtilities.clamp(
            ceil(rawTotalHeight),
            min: Self.minPopoverHeight,
            max: Self.maxPopoverHeight
        )
        let finalSize = NSSize(width: width, height: totalHeight)
        preferredContentSize = finalSize

        let root = PinOCRPopoverRootView(frame: NSRect(origin: .zero, size: finalSize))
        root.onEscape = { [weak self] in
            self?.onClose()
        }
        root.onPrimaryCopy = { [weak self] in
            self?.handlePrimaryCopy()
        }

        // 1. Header Bar
        let headerBar = NSView()
        headerBar.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(headerBar)

        let symbolName = (hasQR && !hasText) ? "qrcode.viewfinder" : "text.viewfinder"
        let headerTitle: String
        if hasQR && hasText {
            headerTitle = "文字与二维码识别"
        } else if hasQR {
            headerTitle = "识别到二维码"
        } else if hasText {
            headerTitle = "OCR 文字识别"
        } else {
            headerTitle = "文字与二维码识别"
        }

        let metadataBadge: String
        if hasText && hasQR {
            metadataBadge = "\(trimmedCheck.count) 字 · \(qrCount) 码"
        } else if hasText {
            if result.blocks.count > 1 {
                metadataBadge = "\(result.blocks.count) 段 · \(trimmedCheck.count) 字"
            } else {
                metadataBadge = "\(trimmedCheck.count) 字"
            }
        } else if hasQR {
            metadataBadge = "\(qrCount) 个二维码"
        } else {
            metadataBadge = ""
        }

        let headerTitleView = PinOCRHeaderTitleView(
            symbolName: symbolName,
            title: headerTitle,
            badge: metadataBadge
        )
        headerTitleView.translatesAutoresizingMaskIntoConstraints = false
        headerBar.addSubview(headerTitleView)

        let closeIconBtn = PinOCRCloseButton()
        closeIconBtn.toolTip = "关闭 (ESC)"
        closeIconBtn.onClick = { [weak self] in
            self?.onClose()
        }
        closeIconBtn.translatesAutoresizingMaskIntoConstraints = false
        headerBar.addSubview(closeIconBtn)

        let hairline = PinOCRHeaderHairlineView()
        hairline.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(hairline)

        // 2. Footer Bar
        let footerBar = NSView()
        footerBar.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(footerBar)

        if hasText || hasQR {
            let clearBtn = PinOCRCapsuleButton(
                title: "清除高亮",
                symbolName: nil,
                style: .secondaryFooter
            ) { [weak self] in
                self?.onClearHighlights()
            }
            clearBtn.toolTip = "清除贴图上的识别高亮框"
            footerBar.addSubview(clearBtn)
            NSLayoutConstraint.activate([
                clearBtn.leadingAnchor.constraint(equalTo: footerBar.leadingAnchor),
                clearBtn.centerYAnchor.constraint(equalTo: footerBar.centerYAnchor),
                clearBtn.widthAnchor.constraint(equalToConstant: 78),
                clearBtn.heightAnchor.constraint(equalToConstant: 28)
            ])
        }

        let closeFooterBtn = PinOCRCapsuleButton(
            title: "关闭 (ESC)",
            symbolName: nil,
            style: .secondaryFooter
        ) { [weak self] in
            self?.onClose()
        }

        var trailingAnchorForClose = footerBar.trailingAnchor
        var trailingConstantForClose: CGFloat = 0

        if hasText {
            let copyAllBtn = PinOCRCapsuleButton(
                title: "复制全部文字",
                symbolName: "doc.on.doc",
                style: .primaryAccent
            )
            copyAllBtn.onTrigger = { [weak self, weak copyAllBtn] in
                guard let self else { return }
                self.onCopyText(self.displayText)
                copyAllBtn?.flashCopied()
            }
            footerBar.addSubview(copyAllBtn)
            NSLayoutConstraint.activate([
                copyAllBtn.trailingAnchor.constraint(equalTo: footerBar.trailingAnchor),
                copyAllBtn.centerYAnchor.constraint(equalTo: footerBar.centerYAnchor),
                copyAllBtn.widthAnchor.constraint(equalToConstant: 120),
                copyAllBtn.heightAnchor.constraint(equalToConstant: 28)
            ])
            trailingAnchorForClose = copyAllBtn.leadingAnchor
            trailingConstantForClose = -8
        } else if let firstQR = result.qrPayloads.first {
            let copyQRPrimaryBtn = PinOCRCapsuleButton(
                title: "复制二维码",
                symbolName: "doc.on.doc",
                style: .primaryAccent
            )
            copyQRPrimaryBtn.onTrigger = { [weak self, weak copyQRPrimaryBtn] in
                self?.onCopyText(firstQR)
                copyQRPrimaryBtn?.flashCopied()
            }
            footerBar.addSubview(copyQRPrimaryBtn)
            NSLayoutConstraint.activate([
                copyQRPrimaryBtn.trailingAnchor.constraint(equalTo: footerBar.trailingAnchor),
                copyQRPrimaryBtn.centerYAnchor.constraint(equalTo: footerBar.centerYAnchor),
                copyQRPrimaryBtn.widthAnchor.constraint(equalToConstant: 110),
                copyQRPrimaryBtn.heightAnchor.constraint(equalToConstant: 28)
            ])
            trailingAnchorForClose = copyQRPrimaryBtn.leadingAnchor
            trailingConstantForClose = -8
        }

        footerBar.addSubview(closeFooterBtn)
        NSLayoutConstraint.activate([
            closeFooterBtn.trailingAnchor.constraint(equalTo: trailingAnchorForClose, constant: trailingConstantForClose),
            closeFooterBtn.centerYAnchor.constraint(equalTo: footerBar.centerYAnchor),
            closeFooterBtn.widthAnchor.constraint(equalToConstant: 88),
            closeFooterBtn.heightAnchor.constraint(equalToConstant: 28)
        ])

        NSLayoutConstraint.activate([
            headerBar.topAnchor.constraint(equalTo: root.topAnchor, constant: 11),
            headerBar.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: Self.outerPadX),
            headerBar.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -Self.outerPadX),
            headerBar.heightAnchor.constraint(equalToConstant: 20),

            headerTitleView.leadingAnchor.constraint(equalTo: headerBar.leadingAnchor),
            headerTitleView.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),
            headerTitleView.heightAnchor.constraint(equalToConstant: 20),
            headerTitleView.trailingAnchor.constraint(lessThanOrEqualTo: closeIconBtn.leadingAnchor, constant: -8),

            closeIconBtn.trailingAnchor.constraint(equalTo: headerBar.trailingAnchor),
            closeIconBtn.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),
            closeIconBtn.widthAnchor.constraint(equalToConstant: 20),
            closeIconBtn.heightAnchor.constraint(equalToConstant: 20),

            hairline.topAnchor.constraint(equalTo: headerBar.bottomAnchor, constant: 7),
            hairline.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: Self.outerPadX),
            hairline.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -Self.outerPadX),
            hairline.heightAnchor.constraint(equalToConstant: 1),

            footerBar.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -12),
            footerBar.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: Self.outerPadX),
            footerBar.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -Self.outerPadX),
            footerBar.heightAnchor.constraint(equalToConstant: 28)
        ])

        // 3. Content Sections
        detectedOpenableQRURLs.removeAll()

        if !hasQR && !hasText {
            let emptyCard = PinOCRAdaptiveCardView(cornerRadius: 9.0)
            emptyCard.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(emptyCard)

            let emptyLabel = NSTextField(labelWithString: "未在当前贴图中检测到文字或二维码")
            emptyLabel.font = NSFont.systemFont(ofSize: 12.5, weight: .regular)
            emptyLabel.textColor = .secondaryLabelColor
            emptyLabel.alignment = .center
            emptyLabel.translatesAutoresizingMaskIntoConstraints = false
            emptyCard.addSubview(emptyLabel)

            NSLayoutConstraint.activate([
                emptyCard.topAnchor.constraint(equalTo: hairline.bottomAnchor, constant: 8),
                emptyCard.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: Self.outerPadX),
                emptyCard.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -Self.outerPadX),
                emptyCard.bottomAnchor.constraint(equalTo: footerBar.topAnchor, constant: -10),

                emptyLabel.centerXAnchor.constraint(equalTo: emptyCard.centerXAnchor),
                emptyLabel.centerYAnchor.constraint(equalTo: emptyCard.centerYAnchor)
            ])
        } else {
            var nextTopAnchor = hairline.bottomAnchor
            var nextTopSpacing: CGFloat = 8.0

            if hasQR {
                let qrHeaderTitle = qrCount > 1 ? "二维码内容 (\(qrCount))" : "二维码内容"
                let qrHeader = PinOCRSectionHeaderView(title: qrHeaderTitle)
                qrHeader.translatesAutoresizingMaskIntoConstraints = false
                root.addSubview(qrHeader)

                NSLayoutConstraint.activate([
                    qrHeader.topAnchor.constraint(equalTo: nextTopAnchor, constant: nextTopSpacing),
                    qrHeader.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: flushContentLeading),
                    qrHeader.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -Self.outerPadX),
                    qrHeader.heightAnchor.constraint(equalToConstant: 14)
                ])

                let qrStack = NSStackView()
                qrStack.orientation = .vertical
                qrStack.alignment = .leading
                qrStack.spacing = 6
                qrStack.translatesAutoresizingMaskIntoConstraints = false

                for payload in result.qrPayloads {
                    let qrCard = makeQRCardView(payload: payload)
                    qrStack.addArrangedSubview(qrCard)
                    qrCard.widthAnchor.constraint(equalTo: qrStack.widthAnchor).isActive = true
                }

                if rawQRListHeight > qrListCap {
                    let qrScroll = NSScrollView()
                    qrScroll.borderType = .noBorder
                    qrScroll.drawsBackground = false
                    qrScroll.hasVerticalScroller = true
                    qrScroll.autohidesScrollers = true
                    qrScroll.scrollerStyle = .overlay
                    qrScroll.translatesAutoresizingMaskIntoConstraints = false

                    let docContainer = PinFlippedContainerView(
                        frame: NSRect(x: 0, y: 0, width: cardWidth, height: rawQRListHeight)
                    )
                    docContainer.addSubview(qrStack)
                    NSLayoutConstraint.activate([
                        qrStack.topAnchor.constraint(equalTo: docContainer.topAnchor),
                        qrStack.leadingAnchor.constraint(equalTo: docContainer.leadingAnchor),
                        qrStack.trailingAnchor.constraint(equalTo: docContainer.trailingAnchor)
                    ])
                    qrScroll.documentView = docContainer
                    root.addSubview(qrScroll)

                    NSLayoutConstraint.activate([
                        qrScroll.topAnchor.constraint(equalTo: qrHeader.bottomAnchor, constant: 5),
                        qrScroll.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: Self.outerPadX),
                        qrScroll.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -Self.outerPadX),
                        qrScroll.heightAnchor.constraint(equalToConstant: qrListHeight)
                    ])
                    nextTopAnchor = qrScroll.bottomAnchor
                } else {
                    root.addSubview(qrStack)
                    NSLayoutConstraint.activate([
                        qrStack.topAnchor.constraint(equalTo: qrHeader.bottomAnchor, constant: 5),
                        qrStack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: Self.outerPadX),
                        qrStack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -Self.outerPadX),
                        qrStack.heightAnchor.constraint(equalToConstant: qrListHeight)
                    ])
                    nextTopAnchor = qrStack.bottomAnchor
                }
                nextTopSpacing = interSectionGap
            }

            if hasText {
                let textHeaderStr = !result.blocks.isEmpty
                    ? "识别文字 · 点击贴图高亮框可分段复制"
                    : "识别文字 · 可直接划词选中复制"
                let textHeader = PinOCRSectionHeaderView(title: textHeaderStr)
                textHeader.translatesAutoresizingMaskIntoConstraints = false
                root.addSubview(textHeader)
                self.textSectionHeaderForTesting = textHeader

                let textCard = PinOCRAdaptiveCardView(cornerRadius: 9.0)
                textCard.translatesAutoresizingMaskIntoConstraints = false
                root.addSubview(textCard)

                let scroll = NSScrollView()
                scroll.hasVerticalScroller = true
                scroll.hasHorizontalScroller = false
                scroll.autohidesScrollers = true
                scroll.scrollerStyle = .overlay
                scroll.borderType = .noBorder
                scroll.drawsBackground = false
                scroll.translatesAutoresizingMaskIntoConstraints = false
                textCard.addSubview(scroll)

                let paragraph = NSMutableParagraphStyle()
                paragraph.lineSpacing = Self.bodyLineSpacing

                let textView = PinOCRReadOnlyTextView(
                    frame: NSRect(x: 0, y: 0, width: textColumnWidth, height: max(20, idealTextCardHeight - 16))
                )
                textView.isEditable = false
                textView.isSelectable = true
                textView.isRichText = false
                textView.importsGraphics = false
                textView.drawsBackground = false
                textView.textContainerInset = .zero
                textView.textContainer?.lineFragmentPadding = 0
                textView.textContainer?.widthTracksTextView = true
                textView.isVerticallyResizable = true
                textView.isHorizontallyResizable = false
                textView.autoresizingMask = [.width]
                textView.defaultParagraphStyle = paragraph
                textView.font = Self.bodyFont
                textView.textColor = .labelColor
                textView.typingAttributes = [
                    .font: Self.bodyFont,
                    .foregroundColor: NSColor.labelColor,
                    .paragraphStyle: paragraph
                ]
                textView.string = displayText
                if let storage = textView.textStorage, storage.length > 0 {
                    storage.addAttributes(
                        [
                            .font: Self.bodyFont,
                            .foregroundColor: NSColor.labelColor,
                            .paragraphStyle: paragraph
                        ],
                        range: NSRange(location: 0, length: storage.length)
                    )
                }
                textView.onEscape = { [weak self] in
                    self?.onClose()
                }
                textView.onCopyAllFallback = { [weak self] in
                    guard let self else { return }
                    self.onCopyText(self.displayText)
                }
                textView.onPrimaryReturn = { [weak self] in
                    self?.handlePrimaryCopy()
                }
                scroll.documentView = textView
                self.ocrTextViewForTesting = textView

                NSLayoutConstraint.activate([
                    textHeader.topAnchor.constraint(equalTo: nextTopAnchor, constant: nextTopSpacing),
                    textHeader.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: flushContentLeading),
                    textHeader.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -Self.outerPadX),
                    textHeader.heightAnchor.constraint(equalToConstant: 14),

                    textCard.topAnchor.constraint(equalTo: textHeader.bottomAnchor, constant: 5),
                    textCard.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: Self.outerPadX),
                    textCard.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -Self.outerPadX),
                    textCard.bottomAnchor.constraint(equalTo: footerBar.topAnchor, constant: -10),

                    scroll.topAnchor.constraint(equalTo: textCard.topAnchor, constant: Self.cardInnerPadY),
                    scroll.bottomAnchor.constraint(equalTo: textCard.bottomAnchor, constant: -Self.cardInnerPadY),
                    scroll.leadingAnchor.constraint(equalTo: textCard.leadingAnchor, constant: Self.cardInnerPadX),
                    scroll.trailingAnchor.constraint(equalTo: textCard.trailingAnchor, constant: -Self.cardInnerPadX)
                ])
            }
        }

        view = root
    }

    private func makeQRCardView(payload: String) -> NSView {
        let qrCard = PinOCRAdaptiveCardView(cornerRadius: 8.5)
        qrCard.translatesAutoresizingMaskIntoConstraints = false

        let qrIcon = PinOCRSymbolView(symbolName: "qrcode", pointSize: 12.0, weight: .medium)
        qrIcon.translatesAutoresizingMaskIntoConstraints = false
        qrCard.addSubview(qrIcon)

        let payloadField = NSTextField(string: payload)
        payloadField.isEditable = false
        payloadField.isSelectable = true
        payloadField.isBordered = false
        payloadField.isBezeled = false
        payloadField.drawsBackground = false
        payloadField.font = NSFont.monospacedSystemFont(ofSize: 11.0, weight: .regular)
        payloadField.textColor = .labelColor
        payloadField.lineBreakMode = .byTruncatingMiddle
        payloadField.maximumNumberOfLines = 1
        payloadField.usesSingleLineMode = true
        payloadField.toolTip = payload
        payloadField.setContentHuggingPriority(.defaultLow, for: .horizontal)
        payloadField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        payloadField.translatesAutoresizingMaskIntoConstraints = false
        qrCard.addSubview(payloadField)

        let copyBtn = PinOCRCapsuleButton(
            title: "复制",
            symbolName: "doc.on.doc",
            style: .cardAction
        )
        copyBtn.toolTip = "复制二维码内容"
        copyBtn.onTrigger = { [weak self, weak copyBtn] in
            self?.onCopyText(payload)
            copyBtn?.flashCopied()
        }
        qrCard.addSubview(copyBtn)

        var leftmostActionLeading = copyBtn.leadingAnchor

        if let webURL = Self.validWebURL(from: payload) {
            detectedOpenableQRURLs.append(webURL)
            let openBtn = PinOCRCapsuleButton(
                title: "打开",
                symbolName: "arrow.up.right.square",
                style: .cardAccentAction
            ) { [weak self] in
                guard let self else { return }
                if let onOpenURL = self.onOpenURL {
                    onOpenURL(webURL)
                } else {
                    NSWorkspace.shared.open(webURL)
                    self.onClose()
                }
            }
            openBtn.toolTip = "在默认浏览器中打开链接"
            qrCard.addSubview(openBtn)
            NSLayoutConstraint.activate([
                openBtn.trailingAnchor.constraint(equalTo: copyBtn.leadingAnchor, constant: -5),
                openBtn.centerYAnchor.constraint(equalTo: qrCard.centerYAnchor),
                openBtn.widthAnchor.constraint(equalToConstant: 56),
                openBtn.heightAnchor.constraint(equalToConstant: 23)
            ])
            leftmostActionLeading = openBtn.leadingAnchor
        }

        NSLayoutConstraint.activate([
            qrCard.heightAnchor.constraint(equalToConstant: 34),

            qrIcon.leadingAnchor.constraint(equalTo: qrCard.leadingAnchor, constant: Self.cardInnerPadX),
            qrIcon.centerYAnchor.constraint(equalTo: qrCard.centerYAnchor),
            qrIcon.widthAnchor.constraint(equalToConstant: 14),
            qrIcon.heightAnchor.constraint(equalToConstant: 14),

            payloadField.leadingAnchor.constraint(equalTo: qrIcon.trailingAnchor, constant: 7),
            payloadField.trailingAnchor.constraint(equalTo: leftmostActionLeading, constant: -8),
            payloadField.centerYAnchor.constraint(equalTo: qrCard.centerYAnchor),

            copyBtn.trailingAnchor.constraint(equalTo: qrCard.trailingAnchor, constant: -6),
            copyBtn.centerYAnchor.constraint(equalTo: qrCard.centerYAnchor),
            copyBtn.widthAnchor.constraint(equalToConstant: 56),
            copyBtn.heightAnchor.constraint(equalToConstant: 23)
        ])

        return qrCard
    }

    private func handlePrimaryCopy() {
        let trimmed = displayText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            onCopyText(displayText)
        } else if let firstQR = result.qrPayloads.first {
            onCopyText(firstQR)
        }
    }

    private static func measureExactTextHeight(
        _ text: String,
        width: CGFloat,
        font: NSFont,
        lineSpacing: CGFloat
    ) -> CGFloat {
        guard !text.isEmpty, width > 10 else { return 18.0 }
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = lineSpacing
        let storage = NSTextStorage(
            string: text,
            attributes: [
                .font: font,
                .paragraphStyle: paragraph
            ]
        )
        let layoutManager = NSLayoutManager()
        let container = NSTextContainer(
            containerSize: NSSize(width: width, height: .greatestFiniteMagnitude)
        )
        container.lineFragmentPadding = 0
        layoutManager.addTextContainer(container)
        storage.addLayoutManager(layoutManager)
        layoutManager.ensureLayout(for: container)
        let used = layoutManager.usedRect(for: container)
        return max(17.0, ceil(used.height))
    }
}

private final class PinOCRPopoverRootView: NSView {
    var onEscape: (() -> Void)?
    var onPrimaryCopy: (() -> Void)?

    override var acceptsFirstResponder: Bool { true }

    override func cancelOperation(_ sender: Any?) {
        onEscape?()
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            onEscape?()
            return
        }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if (event.keyCode == 36 || event.keyCode == 76) && flags.isEmpty {
            onPrimaryCopy?()
            return
        }
        super.keyDown(with: event)
    }
}

private final class PinFlippedContainerView: NSView {
    override var isFlipped: Bool { true }
}

private final class PinOCRHeaderTitleView: NSView {
    private let symbolName: String
    private let title: String
    private let badge: String
    private let titleFont = NSFont.systemFont(ofSize: 13.0, weight: .semibold)
    private let badgeFont = NSFont.monospacedDigitSystemFont(ofSize: 11.0, weight: .medium)

    init(symbolName: String, title: String, badge: String) {
        self.symbolName = symbolName
        self.title = title
        self.badge = badge
        super.init(frame: .zero)
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var intrinsicContentSize: NSSize {
        let titleW = ceil((title as NSString).size(withAttributes: [.font: titleFont]).width)
        let badgeW = badge.isEmpty
            ? 0
            : 8 + ceil((badge as NSString).size(withAttributes: [.font: badgeFont]).width)
        return NSSize(width: 21 + titleW + badgeW + 2, height: 20)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext, bounds.width > 4 else { return }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let midY = bounds.midY
            let cfg = NSImage.SymbolConfiguration(pointSize: 13.0, weight: .semibold)
            if let sym = NSImage(systemSymbolName: symbolName, accessibilityDescription: title)?
                .withSymbolConfiguration(cfg) {
                let sz = sym.size
                let iconRect = CGRect(
                    x: 0,
                    y: midY - sz.height * 0.5,
                    width: sz.width,
                    height: sz.height
                )
                drawTintedSymbol(sym, in: iconRect, tint: .controlAccentColor, in: ctx)
            }
            let titleWidth = drawOpticallyCenteredText(
                title,
                font: titleFont,
                color: .labelColor,
                atX: 21.0,
                centerY: midY,
                in: ctx
            )
            if !badge.isEmpty {
                _ = drawOpticallyCenteredText(
                    badge,
                    font: badgeFont,
                    color: .secondaryLabelColor,
                    atX: 21.0 + titleWidth + 8.0,
                    centerY: midY,
                    in: ctx
                )
            }
        }
    }
}

private final class PinOCRHeaderHairlineView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext, bounds.width > 2 else { return }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let color = isDark
                ? NSColor.white.withAlphaComponent(0.11)
                : NSColor.black.withAlphaComponent(0.08)
            ctx.saveGState()
            ctx.setFillColor(color.cgColor)
            ctx.fill(CGRect(x: 0, y: 0.25, width: bounds.width, height: 0.5))
            ctx.restoreGState()
        }
    }
}

private final class PinOCRSectionHeaderView: NSView {
    private let title: String
    private let font = NSFont.systemFont(ofSize: 11.0, weight: .semibold)

    init(title: String) {
        self.title = title
        super.init(frame: .zero)
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext, bounds.width > 2 else { return }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            // Draws directly at x = 0.0 so first glyph aligns 0.0px flush with lineFragmentPadding = 0 body text!
            _ = drawOpticallyCenteredText(
                title,
                font: font,
                color: .secondaryLabelColor,
                atX: 0.0,
                centerY: bounds.midY,
                in: ctx
            )
        }
    }
}

private final class PinOCRSymbolView: NSView {
    private let symbolName: String
    private let pointSize: CGFloat
    private let weight: NSFont.Weight

    init(symbolName: String, pointSize: CGFloat, weight: NSFont.Weight) {
        self.symbolName = symbolName
        self.pointSize = pointSize
        self.weight = weight
        super.init(frame: .zero)
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext, bounds.width > 2 else { return }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let cfg = NSImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
            if let sym = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
                .withSymbolConfiguration(cfg) {
                let sz = sym.size
                let rect = CGRect(
                    x: bounds.midX - sz.width * 0.5,
                    y: bounds.midY - sz.height * 0.5,
                    width: sz.width,
                    height: sz.height
                )
                drawTintedSymbol(sym, in: rect, tint: .secondaryLabelColor, in: ctx)
            }
        }
    }
}

private final class PinOCRAdaptiveCardView: NSView {
    private let cornerRadius: CGFloat

    init(cornerRadius: CGFloat) {
        self.cornerRadius = cornerRadius
        super.init(frame: .zero)
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard bounds.width > 2, bounds.height > 2,
              let ctx = NSGraphicsContext.current?.cgContext else {
            return
        }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let fill = isDark
                ? NSColor(srgbRed: 0.09, green: 0.10, blue: 0.13, alpha: 0.80)
                : NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.94)
            let border = isDark
                ? NSColor.white.withAlphaComponent(0.14)
                : NSColor.black.withAlphaComponent(0.10)

            ctx.saveGState()
            let fillPath = PinUtilities.continuousRoundedPath(in: bounds, radius: cornerRadius)
            ctx.addPath(fillPath)
            ctx.setFillColor(fill.cgColor)
            ctx.fillPath()

            let strokeRect = bounds.insetBy(dx: 0.25, dy: 0.25)
            let strokePath = PinUtilities.continuousRoundedPath(
                in: strokeRect,
                radius: max(1.0, cornerRadius - 0.25)
            )
            ctx.addPath(strokePath)
            ctx.setLineWidth(0.5)
            ctx.setStrokeColor(border.cgColor)
            ctx.strokePath()
            ctx.restoreGState()
        }
    }
}

private final class PinOCRCapsuleButton: NSView {
    enum Style {
        case primaryAccent
        case secondaryFooter
        case cardAction
        case cardAccentAction
    }

    var onTrigger: (() -> Void)?
    private let title: String
    private let symbolName: String?
    private let style: Style
    private var trackingAreaRef: NSTrackingArea?
    private var isHovered = false
    private var isPressed = false
    private var isFlashingCopied = false
    private var flashResetWorkItem: DispatchWorkItem?

    init(
        title: String,
        symbolName: String?,
        style: Style,
        onTrigger: (() -> Void)? = nil
    ) {
        self.title = title
        self.symbolName = symbolName
        self.style = style
        self.onTrigger = onTrigger
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func flashCopied() {
        flashResetWorkItem?.cancel()
        isFlashingCopied = true
        needsDisplay = true
        let work = DispatchWorkItem { [weak self] in
            self?.isFlashingCopied = false
            self?.needsDisplay = true
        }
        flashResetWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.90, execute: work)
    }

    override func isAccessibilityElement() -> Bool {
        true
    }

    override func accessibilityRole() -> NSAccessibility.Role? {
        .button
    }

    override func accessibilityLabel() -> String? {
        isFlashingCopied ? "已复制" : title
    }

    override func accessibilityPerformPress() -> Bool {
        onTrigger?()
        return true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        isPressed = false
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        isPressed = true
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        let wasPressed = isPressed
        isPressed = false
        needsDisplay = true
        let loc = convert(event.locationInWindow, from: nil)
        if wasPressed && bounds.contains(loc) {
            onTrigger?()
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard bounds.width > 4, bounds.height > 4,
              let ctx = NSGraphicsContext.current?.cgContext else {
            return
        }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let isCompact = (style == .cardAction || style == .cardAccentAction)
            let radius: CGFloat = isCompact ? 6.0 : 7.0

            let fillColor: NSColor
            let borderColor: NSColor?
            let fgColor: NSColor

            if isFlashingCopied {
                if style == .primaryAccent {
                    fillColor = NSColor(srgbRed: 0.16, green: 0.72, blue: 0.36, alpha: 1.0)
                    borderColor = nil
                    fgColor = .white
                } else {
                    fillColor = NSColor.systemGreen.withAlphaComponent(isDark ? 0.24 : 0.14)
                    borderColor = NSColor.systemGreen.withAlphaComponent(isDark ? 0.48 : 0.34)
                    fgColor = isDark
                        ? NSColor(srgbRed: 0.38, green: 0.90, blue: 0.54, alpha: 1.0)
                        : NSColor(srgbRed: 0.10, green: 0.58, blue: 0.26, alpha: 1.0)
                }
            } else {
                switch style {
                case .primaryAccent:
                    let alpha: CGFloat = isPressed ? 0.80 : (isHovered ? 0.91 : 1.0)
                    let accent = NSColor.controlAccentColor.usingColorSpace(.sRGB)
                        ?? NSColor(srgbRed: 0.04, green: 0.52, blue: 1.0, alpha: 1.0)
                    fillColor = accent.withAlphaComponent(alpha)
                    borderColor = nil
                    fgColor = .white

                case .secondaryFooter:
                    if isDark {
                        let alpha: CGFloat = isPressed ? 0.22 : (isHovered ? 0.16 : 0.10)
                        fillColor = NSColor.white.withAlphaComponent(alpha)
                        borderColor = NSColor.white.withAlphaComponent(0.16)
                        fgColor = NSColor(white: 0.92, alpha: 1.0)
                    } else {
                        // Crisp elevated white surface over Light-mode `.popover` backdrop (zero muddy gray fill!)
                        let alpha: CGFloat = isPressed ? 0.68 : (isHovered ? 0.97 : 0.88)
                        fillColor = NSColor.white.withAlphaComponent(alpha)
                        borderColor = NSColor.black.withAlphaComponent(0.14)
                        fgColor = NSColor(white: 0.15, alpha: 1.0)
                    }

                case .cardAction:
                    if isDark {
                        let alpha: CGFloat = isPressed ? 0.22 : (isHovered ? 0.16 : 0.10)
                        fillColor = NSColor.white.withAlphaComponent(alpha)
                        borderColor = NSColor.white.withAlphaComponent(0.15)
                        fgColor = NSColor(white: 0.92, alpha: 1.0)
                    } else {
                        let alpha: CGFloat = isPressed ? 1.0 : (isHovered ? 0.98 : 0.92)
                        fillColor = NSColor(srgbRed: 0.94, green: 0.95, blue: 0.97, alpha: alpha)
                        borderColor = NSColor.black.withAlphaComponent(0.12)
                        fgColor = NSColor(white: 0.16, alpha: 1.0)
                    }

                case .cardAccentAction:
                    if isDark {
                        let alpha: CGFloat = isPressed ? 0.34 : (isHovered ? 0.26 : 0.18)
                        fillColor = NSColor.controlAccentColor.withAlphaComponent(alpha)
                        borderColor = NSColor.controlAccentColor.withAlphaComponent(0.40)
                        fgColor = NSColor(srgbRed: 0.48, green: 0.77, blue: 1.0, alpha: 1.0)
                    } else {
                        let alpha: CGFloat = isPressed ? 0.22 : (isHovered ? 0.15 : 0.09)
                        fillColor = NSColor.controlAccentColor.withAlphaComponent(alpha)
                        borderColor = NSColor.controlAccentColor.withAlphaComponent(0.28)
                        fgColor = .controlAccentColor
                    }
                }
            }

            ctx.saveGState()
            let fillPath = PinUtilities.continuousRoundedPath(in: bounds, radius: radius)
            ctx.addPath(fillPath)
            ctx.setFillColor(fillColor.cgColor)
            ctx.fillPath()

            if let borderColor {
                let strokeRect = bounds.insetBy(dx: 0.25, dy: 0.25)
                let strokePath = PinUtilities.continuousRoundedPath(
                    in: strokeRect,
                    radius: max(1.0, radius - 0.25)
                )
                ctx.addPath(strokePath)
                ctx.setLineWidth(0.5)
                ctx.setStrokeColor(borderColor.cgColor)
                ctx.strokePath()
            }

            let activeTitle = isFlashingCopied ? "已复制" : title
            let activeSymbol = isFlashingCopied ? "checkmark" : symbolName
            let font = NSFont.systemFont(
                ofSize: isCompact ? 11.0 : 12.0,
                weight: style == .primaryAccent ? .semibold : .medium
            )
            let textAttr = NSAttributedString(string: activeTitle, attributes: [.font: font])
            let ctLine = CTLineCreateWithAttributedString(textAttr)
            let textTypoW = CGFloat(CTLineGetTypographicBounds(ctLine, nil, nil, nil))

            let symConfig = NSImage.SymbolConfiguration(
                pointSize: isCompact ? 10.0 : 11.0,
                weight: .semibold
            )
            let symImage = activeSymbol.flatMap {
                NSImage(systemSymbolName: $0, accessibilityDescription: activeTitle)?
                    .withSymbolConfiguration(symConfig)
            }

            let midY = bounds.midY
            if let symImage {
                let symSize = symImage.size
                let gap: CGFloat = isCompact ? 3.5 : 4.5
                let totalW = symSize.width + gap + textTypoW
                let startX = max(4.0, (bounds.width - totalW) * 0.5)
                let symRect = CGRect(
                    x: startX,
                    y: midY - symSize.height * 0.5,
                    width: symSize.width,
                    height: symSize.height
                )
                drawTintedSymbol(symImage, in: symRect, tint: fgColor, in: ctx)
                _ = drawOpticallyCenteredText(
                    activeTitle,
                    font: font,
                    color: fgColor,
                    atX: startX + symSize.width + gap,
                    centerY: midY,
                    in: ctx
                )
            } else {
                let startX = max(4.0, (bounds.width - textTypoW) * 0.5)
                _ = drawOpticallyCenteredText(
                    activeTitle,
                    font: font,
                    color: fgColor,
                    atX: startX,
                    centerY: midY,
                    in: ctx
                )
            }
            ctx.restoreGState()
        }
    }
}

private final class PinOCRCloseButton: NSView {
    var onClick: (() -> Void)?
    private var trackingAreaRef: NSTrackingArea?
    private var isHovered = false
    private var isPressed = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func isAccessibilityElement() -> Bool {
        true
    }

    override func accessibilityRole() -> NSAccessibility.Role? {
        .button
    }

    override func accessibilityLabel() -> String? {
        "关闭识别浮窗"
    }

    override func accessibilityPerformPress() -> Bool {
        onClick?()
        return true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        isPressed = false
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        isPressed = true
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        let wasPressed = isPressed
        isPressed = false
        needsDisplay = true
        let loc = convert(event.locationInWindow, from: nil)
        if wasPressed && bounds.contains(loc) {
            onClick?()
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext, bounds.width > 4 else { return }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let tint: NSColor
            if isPressed {
                tint = .labelColor
            } else if isHovered {
                tint = .secondaryLabelColor
            } else {
                tint = .tertiaryLabelColor
            }
            let cfg = NSImage.SymbolConfiguration(pointSize: 14.0, weight: .medium)
            if let sym = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "关闭")?
                .withSymbolConfiguration(cfg) {
                let sz = sym.size
                let rect = CGRect(
                    x: bounds.midX - sz.width * 0.5,
                    y: bounds.midY - sz.height * 0.5,
                    width: sz.width,
                    height: sz.height
                )
                drawTintedSymbol(sym, in: rect, tint: tint, in: ctx)
            }
        }
    }
}

private final class PinOCRReadOnlyTextView: NSTextView {
    var onEscape: (() -> Void)?
    var onCopyAllFallback: (() -> Void)?
    var onPrimaryReturn: (() -> Void)?

    override func cancelOperation(_ sender: Any?) {
        if selectedRange().length > 0 {
            setSelectedRange(NSRange(location: 0, length: 0))
            return
        }
        onEscape?()
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            if selectedRange().length > 0 {
                setSelectedRange(NSRange(location: 0, length: 0))
                return
            }
            onEscape?()
            return
        }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if (event.keyCode == 36 || event.keyCode == 76) && flags.isEmpty && selectedRange().length == 0 {
            onPrimaryReturn?()
            return
        }
        if flags == .command, event.charactersIgnoringModifiers?.lowercased() == "c", selectedRange().length == 0 {
            onCopyAllFallback?()
            return
        }
        super.keyDown(with: event)
    }
}

// MARK: - PinRootContainerView

final class PinRootContainerView: NSView {
    var onHoverChanged: ((Bool) -> Void)?
    var onAppearanceChanged: (() -> Void)?
    private var trackingAreaRef: NSTrackingArea?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerCurve = .continuous
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        onAppearanceChanged?()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef {
            removeTrackingArea(trackingAreaRef)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        onHoverChanged?(true)
    }

    override func mouseExited(with event: NSEvent) {
        onHoverChanged?(false)
    }
}
