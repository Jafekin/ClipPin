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
    var shortcutSettings: AppSettings = .shared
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

    override var canBecomeKey: Bool { PanelFocusReturn.allowsKey(self) }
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

    // animator() returns an AppKit proxy typed as Self. Keep these calls
    // dynamically dispatched so only the real panel reads onDidMoveFrame.
    dynamic override func setFrameOrigin(_ point: NSPoint) {
        super.setFrameOrigin(point)
        onDidMoveFrame?()
    }

    dynamic override func setFrame(_ frameRect: NSRect, display flag: Bool) {
        let sizeChanged = abs(frame.width - frameRect.width) > 0.25 || abs(frame.height - frameRect.height) > 0.25
        super.setFrame(frameRect, display: flag)
        if sizeChanged {
            invalidateShadow()
        }
        onDidMoveFrame?()
    }
}

// MARK: - Window movement and drag export

private func matchesExportDrag(_ event: NSEvent, in window: NSWindow?) -> Bool {
    let settings = (window as? PinPanel)?.shortcutSettings ?? .shared
    return settings.localShortcut(for: .pinDragExport).matches(event)
}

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
        guard let window = view.window else { return }
        // Focus changes can take long enough for the live cursor to move past the press.
        startMouseScreen = window.convertPoint(toScreen: event.locationInWindow)
        window.makeKeyAndOrderFront(nil)
        didStartExternalDrag = false

        let exporting = matchesExportDrag(event, in: window)
        if event.clickCount == 2 && !exporting {
            reset()
            onDoubleClick?()
            return
        }

        if exporting {
            pendingCommandDownEvent = event
            startWindowOrigin = nil
            lastRawOrigin = nil
        } else {
            pendingCommandDownEvent = nil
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
        guard !didStartExternalDrag, let window = view.window, let startMouseScreen else { return }
        let currentMouse = window.convertPoint(toScreen: event.locationInWindow)
        if let downEvent = pendingCommandDownEvent {
            if hypot(currentMouse.x - startMouseScreen.x, currentMouse.y - startMouseScreen.y) >= 3.0 {
                didStartExternalDrag = true
                pendingCommandDownEvent = nil
                beginCommandDragOut?(view, downEvent)
            }
            return
        }

        guard let startWindowOrigin else { return }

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

// MARK: - Custom pin buttons

class PinButtonView: NSView {
    // A pin is shown without becoming key. Handle the first click like an NSButton
    // so switching from another app or pin doesn't consume the mouse-down.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
}

// MARK: - PinImageDisplayView

final class PinImageDisplayView: NSView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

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

final class OCRHighlightButton: PinButtonView {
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
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    var onDoubleClick: (() -> Void)?
    var onRequestContextMenu: ((NSEvent) -> Void)?
    var onCopyRequested: (() -> Void)?
    var onDidWriteSelectionToGeneralPasteboard: ((Int) -> Void)?
    var onScroll: ((NSEvent) -> Bool)?
    var onMagnify: ((NSEvent) -> Bool)?
    var onSmartMagnify: ((NSEvent) -> Bool)?
    var onKeyDown: ((NSEvent) -> Bool)?
    var onEscape: (() -> Bool)?
    var onResolveDragOrigin: ((CGPoint, NSEvent.ModifierFlags) -> CGPoint)?
    var onBeginCommandDragOut: ((NSView, NSEvent) -> Void)?

    private let backdropTintView = PinTextCardBackdropView()
    private let headerBar = NSLayoutGuide()
    private let headerTitleView: PinTextHeaderTitleView
    private let quickCopyButton = PinQuickCopyPillButton()
    private let scrollView = NSScrollView()
    private let textView = PinSelectableTextView()
    private var savedScrollOrigin: NSPoint = .zero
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

    func prepareForCollapse() {
        savedScrollOrigin = scrollView.contentView.bounds.origin
        // Hold the expanded size at the top left so the text never reflows to the badge width.
        autoresizingMask = [.maxXMargin, .minYMargin]
    }

    func finishExpansion() {
        autoresizingMask = [.width, .height]
        // AppKit can scroll the text view while only part of the card is visible.
        layoutSubtreeIfNeeded()
        textView.scroll(savedScrollOrigin)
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

        // Keep the header draggable without putting another hit target over the card.
        addLayoutGuide(headerBar)

        headerTitleView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(headerTitleView)

        quickCopyButton.translatesAutoresizingMaskIntoConstraints = false
        quickCopyButton.onTrigger = { [weak self] in
            self?.onCopyRequested?()
        }
        addSubview(quickCopyButton)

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
        textView.onDidWriteSelectionToGeneralPasteboard = { [weak self] changeCount in
            self?.onDidWriteSelectionToGeneralPasteboard?(changeCount)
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

private final class PinQuickCopyPillButton: PinButtonView {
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
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    var onDoubleClick: (() -> Void)?
    var onRequestContextMenu: ((NSEvent) -> Void)?
    var onScroll: ((NSEvent) -> Bool)?
    var onMagnify: ((NSEvent) -> Bool)?
    var onSmartMagnify: ((NSEvent) -> Bool)?
    var onKeyDown: ((NSEvent) -> Bool)?
    var onEscape: (() -> Bool)?
    var onBeginCommandDragOut: ((NSEvent) -> Void)?
    var onDidWriteSelectionToGeneralPasteboard: ((Int) -> Void)?

    private var pendingCommandDownEvent: NSEvent?
    private var didTriggerCommandDrag = false

    override func writeSelection(to pboard: NSPasteboard, types: [NSPasteboard.PasteboardType]) -> Bool {
        let sel = selectedRange()
        guard sel.length > 0 else {
            return super.writeSelection(to: pboard, types: types)
        }
        let raw = (string as NSString).substring(with: sel)
        let cleaned = PinCodeSyntaxHighlighter.stripSoftBreaks(raw)
        pboard.clearContents()
        let wrote = pboard.setString(cleaned, forType: .string)
        if wrote && pboard === NSPasteboard.general {
            onDidWriteSelectionToGeneralPasteboard?(pboard.changeCount)
        }
        return wrote
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeKeyAndOrderFront(nil)
        didTriggerCommandDrag = false
        if matchesExportDrag(event, in: window) {
            pendingCommandDownEvent = event
            return
        }
        pendingCommandDownEvent = nil

        if event.clickCount == 2 {
            onDoubleClick?()
            return
        }
        super.mouseDown(with: event)
    }

    override func mouseDragged(with event: NSEvent) {
        guard !didTriggerCommandDrag else { return }
        if let downEvent = pendingCommandDownEvent {
            let start = downEvent.locationInWindow
            let now = event.locationInWindow
            if hypot(now.x - start.x, now.y - start.y) >= 3.0 {
                didTriggerCommandDrag = true
                pendingCommandDownEvent = nil
                onBeginCommandDragOut?(downEvent)
            }
            return
        }
        super.mouseDragged(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        if pendingCommandDownEvent != nil || didTriggerCommandDrag {
            pendingCommandDownEvent = nil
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
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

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

private final class PinMiniExpandButton: PinButtonView {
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

final class PinActionIconButton: PinButtonView {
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

    func setTooltip(_ text: String, for id: PinActionButtonID) {
        buttonsByID[id]?.toolTip = text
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
