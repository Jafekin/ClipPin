import AppKit
import CoreGraphics
import ClipPinCore

// MARK: - PinPanel

final class PinPanel: NSPanel {
    var onEscape: (() -> Bool)?
    var onShortcut: ((NSEvent) -> Bool)?
    var onKeyDownEvent: ((NSEvent) -> Bool)?
    var onScrollEvent: ((NSEvent) -> Bool)?
    var onMagnifyEvent: ((NSEvent) -> Bool)?
    var onSmartMagnifyEvent: ((NSEvent) -> Bool)?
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
    private var pendingCommandDownEvent: NSEvent?
    private var didStartExternalDrag = false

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
        } else if let window = view.window {
            pendingCommandDownEvent = nil
            startMouseScreen = NSEvent.mouseLocation
            startWindowOrigin = window.frame.origin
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
        let finalOrigin = resolveSnappedOrigin?(rawOrigin, event.modifierFlags) ?? rawOrigin
        window.setFrameOrigin(finalOrigin)
    }

    func endMouseUp() {
        reset()
    }

    func reset() {
        startMouseScreen = nil
        startWindowOrigin = nil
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
/// Ensures dark screenshots never disappear into dark wallpapers (via subtle inner white rim)
/// and white screenshots never disappear into white documents (via subtle outer dark hairline),
/// while highlighting Secondary Annotation (`⌘E`), OCR, and Click-Through Lock states.
final class PinRimOverlayView: NSView {
    var cornerRadius: CGFloat = PinConstants.cornerRadius {
        didSet {
            if abs(cornerRadius - oldValue) > 0.01 {
                syncRimLayers()
            }
        }
    }

    var isCapsule: Bool = false {
        didSet {
            if isCapsule != oldValue {
                syncRimLayers()
            }
        }
    }

    var rimStyle: PinRimStyle = .standard {
        didSet {
            if rimStyle != oldValue {
                syncRimLayers()
            }
        }
    }

    private let glowView = NSView()
    private let outerRimView = NSView()
    private let innerRimView = NSView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false

        for sub in [glowView, outerRimView, innerRimView] {
            sub.wantsLayer = true
            sub.layer?.backgroundColor = NSColor.clear.cgColor
            addSubview(sub)
        }
        syncRimLayers()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func layout() {
        super.layout()
        syncRimLayers()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        syncRimLayers()
    }

    private func syncRimLayers() {
        guard bounds.width > 4, bounds.height > 4 else { return }
        let curve: CALayerCornerCurve = isCapsule ? .circular : .continuous

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua

            switch rimStyle {
            case .standard:
                glowView.isHidden = true

                outerRimView.isHidden = false
                outerRimView.frame = bounds
                outerRimView.layer?.cornerCurve = curve
                outerRimView.layer?.cornerRadius = cornerRadius
                outerRimView.layer?.borderWidth = 0.75
                outerRimView.layer?.borderColor = NSColor.black
                    .withAlphaComponent(isDark ? 0.54 : 0.17)
                    .cgColor

                let innerFrame = bounds.insetBy(dx: 0.75, dy: 0.75)
                innerRimView.isHidden = false
                innerRimView.frame = innerFrame
                innerRimView.layer?.cornerCurve = curve
                innerRimView.layer?.cornerRadius = max(1, cornerRadius - 0.75)
                innerRimView.layer?.borderWidth = 0.75
                innerRimView.layer?.borderColor = NSColor.white
                    .withAlphaComponent(isDark ? 0.22 : 0.62)
                    .cgColor

            case .activeAccent:
                let glowFrame = bounds.insetBy(dx: 0.5, dy: 0.5)
                glowView.isHidden = false
                glowView.frame = glowFrame
                glowView.layer?.cornerCurve = curve
                glowView.layer?.cornerRadius = max(1, cornerRadius - 0.5)
                glowView.layer?.borderWidth = 3.2
                glowView.layer?.borderColor = NSColor.controlAccentColor
                    .withAlphaComponent(isDark ? 0.30 : 0.22)
                    .cgColor

                outerRimView.isHidden = false
                outerRimView.frame = bounds
                outerRimView.layer?.cornerCurve = curve
                outerRimView.layer?.cornerRadius = cornerRadius
                outerRimView.layer?.borderWidth = 1.6
                outerRimView.layer?.borderColor = NSColor.controlAccentColor
                    .withAlphaComponent(0.94)
                    .cgColor

                innerRimView.isHidden = true

            case .clickThroughLocked:
                let glowFrame = bounds.insetBy(dx: 0.5, dy: 0.5)
                glowView.isHidden = false
                glowView.frame = glowFrame
                glowView.layer?.cornerCurve = curve
                glowView.layer?.cornerRadius = max(1, cornerRadius - 0.5)
                glowView.layer?.borderWidth = 2.8
                glowView.layer?.borderColor = NSColor.systemOrange
                    .withAlphaComponent(0.24)
                    .cgColor

                outerRimView.isHidden = false
                outerRimView.frame = bounds
                outerRimView.layer?.cornerCurve = curve
                outerRimView.layer?.cornerRadius = cornerRadius
                outerRimView.layer?.borderWidth = 1.5
                outerRimView.layer?.borderColor = NSColor.systemOrange
                    .withAlphaComponent(0.88)
                    .cgColor

                innerRimView.isHidden = true
            }
        }

        CATransaction.commit()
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

    override func draw(_ dirtyRect: NSRect) {
        guard let cgImage = currentImage,
              let ctx = NSGraphicsContext.current?.cgContext,
              bounds.width > 1, bounds.height > 1 else {
            return
        }

        ctx.saveGState()
        let clipPath = NSBezierPath(
            roundedRect: bounds,
            xRadius: PinConstants.cornerRadius,
            yRadius: PinConstants.cornerRadius
        )
        clipPath.addClip()

        // Fit proportionally inside bounds (bounds matches aspect ratio at 1:1 and scaled sizes).
        let imgW = CGFloat(max(1, cgImage.width))
        let imgH = CGFloat(max(1, cgImage.height))
        let scale = min(bounds.width / imgW, bounds.height / imgH)
        let drawW = imgW * scale
        let drawH = imgH * scale
        let drawRect = CGRect(
            x: bounds.midX - drawW * 0.5,
            y: bounds.midY - drawH * 0.5,
            width: drawW,
            height: drawH
        )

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

    func setOCRBlocks(_ blocks: [RecognizedTextBlock]) {
        ocrBlocks = blocks
        ocrOverlayViews.forEach { $0.removeFromSuperview() }
        ocrOverlayViews.removeAll()

        for block in blocks {
            let button = OCRHighlightButton(block: block) { [weak self] clickedBlock in
                self?.onClickOCRBlock?(clickedBlock)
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
        for button in ocrOverlayViews {
            let rect = PinUtilities.viewRect(fromVisionNormalized: button.block.normalizedRect, in: bounds)
            button.frame = rect.insetBy(dx: -2.0, dy: -1.5)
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

private final class OCRHighlightButton: NSView {
    let block: RecognizedTextBlock
    private let onClick: (RecognizedTextBlock) -> Void
    private var trackingAreaRef: NSTrackingArea?
    private var isHovered = false
    private var isFlashingCopied = false

    init(block: RecognizedTextBlock, onClick: @escaping (RecognizedTextBlock) -> Void) {
        self.block = block
        self.onClick = onClick
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 4
        layer?.cornerCurve = .continuous
        layer?.borderWidth = 1.0
        toolTip = "点击复制：\(block.text)"
        updateAppearance()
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
        updateAppearance()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        updateAppearance()
    }

    override func mouseDown(with event: NSEvent) {
        onClick(block)
        isFlashingCopied = true
        updateAppearance()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) { [weak self] in
            self?.isFlashingCopied = false
            self?.updateAppearance()
        }
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }

    private func updateAppearance() {
        if isFlashingCopied {
            layer?.backgroundColor = NSColor.systemGreen.withAlphaComponent(0.34).cgColor
            layer?.borderColor = NSColor.systemGreen.withAlphaComponent(0.92).cgColor
        } else if isHovered {
            layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.28).cgColor
            layer?.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.92).cgColor
        } else {
            layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.14).cgColor
            layer?.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.62).cgColor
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
    private let headerIconView = NSImageView()
    private let metadataLabel = NSTextField(labelWithString: "")
    private let quickCopyButton = PinQuickCopyPillButton()
    private let headerDivider = NSView()
    private let scrollView = NSScrollView()
    private let textView = PinSelectableTextView()
    private let dragTracker = PinSurfaceDragTracker()
    private let rawText: String
    private let isCodeSnippet: Bool

    var selectedText: String? {
        let range = textView.selectedRange()
        guard range.length > 0 else { return nil }
        return (textView.string as NSString).substring(with: range)
    }

    var hasScrollableOverflow: Bool {
        guard let docView = scrollView.documentView else { return false }
        return docView.frame.height > scrollView.contentView.bounds.height + 2.0
    }

    init(text: String, zoomScale: CGFloat) {
        self.rawText = text
        self.isCodeSnippet = PinUtilities.looksLikeCodeSnippet(text)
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

        let iconSymbol = isCodeSnippet ? "chevron.left.forwardslash.chevron.right" : "note.text"
        let iconConfig = NSImage.SymbolConfiguration(pointSize: 10.5, weight: .semibold)
        headerIconView.image = NSImage(systemSymbolName: iconSymbol, accessibilityDescription: "文本贴图")?
            .withSymbolConfiguration(iconConfig)
        headerIconView.contentTintColor = .secondaryLabelColor
        headerIconView.translatesAutoresizingMaskIntoConstraints = false
        headerBar.addSubview(headerIconView)

        metadataLabel.stringValue = PinUtilities.textMetadataTitle(for: text)
        metadataLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11.0, weight: .medium)
        metadataLabel.textColor = .secondaryLabelColor
        metadataLabel.lineBreakMode = .byTruncatingTail
        metadataLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        metadataLabel.translatesAutoresizingMaskIntoConstraints = false
        headerBar.addSubview(metadataLabel)

        quickCopyButton.translatesAutoresizingMaskIntoConstraints = false
        quickCopyButton.onTrigger = { [weak self] in
            self?.onCopyRequested?()
        }
        headerBar.addSubview(quickCopyButton)

        headerDivider.wantsLayer = true
        headerDivider.translatesAutoresizingMaskIntoConstraints = false
        addSubview(headerDivider)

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

            headerIconView.leadingAnchor.constraint(equalTo: headerBar.leadingAnchor, constant: 12),
            headerIconView.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),
            headerIconView.widthAnchor.constraint(equalToConstant: 14),
            headerIconView.heightAnchor.constraint(equalToConstant: 14),

            metadataLabel.leadingAnchor.constraint(equalTo: headerIconView.trailingAnchor, constant: 5),
            metadataLabel.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),
            metadataLabel.trailingAnchor.constraint(lessThanOrEqualTo: quickCopyButton.leadingAnchor, constant: -8),

            quickCopyButton.trailingAnchor.constraint(equalTo: headerBar.trailingAnchor, constant: -8),
            quickCopyButton.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),
            quickCopyButton.heightAnchor.constraint(equalToConstant: 20),

            headerDivider.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            headerDivider.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            headerDivider.topAnchor.constraint(equalTo: headerBar.bottomAnchor),
            headerDivider.heightAnchor.constraint(equalToConstant: 1),

            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            scrollView.topAnchor.constraint(equalTo: headerDivider.bottomAnchor, constant: 6),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10)
        ])

        updateGlassAppearance()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateGlassAppearance()
    }

    private func updateGlassAppearance() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            headerDivider.layer?.backgroundColor = (isDark
                ? NSColor.white.withAlphaComponent(0.09)
                : NSColor.black.withAlphaComponent(0.07)).cgColor
            headerIconView.contentTintColor = isCodeSnippet
                ? NSColor.controlAccentColor.withAlphaComponent(0.88)
                : NSColor.secondaryLabelColor
        }
        backdropTintView.needsDisplay = true
        quickCopyButton.refreshAppearance()
    }

    func flashCopiedConfirmation() {
        quickCopyButton.flashCopied()
    }

    func updateFontScale(_ zoomScale: CGFloat) {
        let typo = PinUtilities.textTypography(for: rawText, zoomScale: zoomScale)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = typo.lineSpacing
        textView.defaultParagraphStyle = paragraph
        textView.font = typo.font
        if let storage = textView.textStorage, storage.length > 0 {
            let fullRange = NSRange(location: 0, length: storage.length)
            storage.beginEditing()
            storage.addAttributes(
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
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let bgColor = isDark
                ? NSColor(srgbRed: 0.13, green: 0.14, blue: 0.16, alpha: 0.88)
                : NSColor(srgbRed: 0.99, green: 0.99, blue: 1.00, alpha: 0.93)
            bgColor.setFill()
            bounds.fill()

            // Subtle header tint band for refined visual hierarchy
            let headerRect = CGRect(
                x: bounds.minX,
                y: bounds.maxY - PinConstants.textHeaderHeight,
                width: bounds.width,
                height: PinConstants.textHeaderHeight
            )
            let headerTint = isDark
                ? NSColor.white.withAlphaComponent(0.035)
                : NSColor.black.withAlphaComponent(0.024)
            headerTint.setFill()
            headerRect.fill()
        }
    }
}

private final class PinQuickCopyPillButton: NSView {
    var onTrigger: (() -> Void)?
    private let iconView = NSImageView()
    private let titleField = NSTextField(labelWithString: "复制")
    private var trackingAreaRef: NSTrackingArea?
    private var isHovered = false
    private var isPressed = false
    private var isShowingCopied = false
    private var resetWorkItem: DispatchWorkItem?

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.cornerCurve = .continuous
        toolTip = "复制文本 (⌘C)"

        iconView.translatesAutoresizingMaskIntoConstraints = false
        titleField.font = NSFont.systemFont(ofSize: 10.5, weight: .medium)
        titleField.translatesAutoresizingMaskIntoConstraints = false

        addSubview(iconView)
        addSubview(titleField)

        NSLayoutConstraint.activate([
            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 7),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 11),
            iconView.heightAnchor.constraint(equalToConstant: 11),

            titleField.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 3.5),
            titleField.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -7.5),
            titleField.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])

        applyContent(copied: false)
        refreshAppearance()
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
        applyContent(copied: true)
        refreshAppearance()

        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.isShowingCopied = false
            self.applyContent(copied: false)
            self.refreshAppearance()
        }
        resetWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.1, execute: work)
    }

    private func applyContent(copied: Bool) {
        let symbolName = copied ? "checkmark" : "doc.on.doc"
        let titleText = copied ? "已复制" : "复制"
        let config = NSImage.SymbolConfiguration(pointSize: 9.5, weight: .semibold)
        iconView.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: titleText)?
            .withSymbolConfiguration(config)
        titleField.stringValue = titleText
        invalidateIntrinsicContentSize()
    }

    func refreshAppearance() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let fg: NSColor
            if isShowingCopied {
                layer?.backgroundColor = NSColor.systemGreen.withAlphaComponent(isDark ? 0.24 : 0.16).cgColor
                fg = isDark ? .systemGreen : NSColor(srgbRed: 0.08, green: 0.54, blue: 0.24, alpha: 1.0)
            } else if isPressed {
                layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(isDark ? 0.36 : 0.22).cgColor
                fg = .controlAccentColor
            } else if isHovered {
                layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(isDark ? 0.26 : 0.14).cgColor
                fg = .controlAccentColor
            } else {
                layer?.backgroundColor = (isDark
                    ? NSColor.white.withAlphaComponent(0.09)
                    : NSColor.black.withAlphaComponent(0.055)).cgColor
                fg = .secondaryLabelColor
            }
            iconView.contentTintColor = fg
            titleField.textColor = fg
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
    private let label = NSTextField(labelWithString: "")
    private let expandButton = PinMiniExpandButton()
    private let dragTracker = PinSurfaceDragTracker()
    private var trackingAreaRef: NSTrackingArea?

    var preferredCapsuleWidth: CGFloat {
        let textWidth = ceil(label.intrinsicContentSize.width)
        // 6pt left + 22pt badge + 8pt gap + textWidth + 8pt gap + 22pt expand circle + 6pt right
        return PinUtilities.clamp(72.0 + textWidth, min: 126.0, max: 198.0)
    }

    init(thumbnail: NSImage?, title: String, isCodeText: Bool = false) {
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
            let thumbContainer = NSView()
            thumbContainer.wantsLayer = true
            thumbContainer.layer?.cornerRadius = 11
            thumbContainer.layer?.cornerCurve = .circular
            thumbContainer.layer?.masksToBounds = true
            thumbContainer.layer?.borderWidth = 0.5
            thumbContainer.layer?.borderColor = NSColor.white.withAlphaComponent(0.28).cgColor
            thumbContainer.translatesAutoresizingMaskIntoConstraints = false

            let iconView = NSImageView()
            iconView.translatesAutoresizingMaskIntoConstraints = false
            iconView.imageScaling = .scaleProportionallyUpOrDown
            iconView.image = thumbnail
            thumbContainer.addSubview(iconView)
            NSLayoutConstraint.activate([
                thumbContainer.widthAnchor.constraint(equalToConstant: 22),
                thumbContainer.heightAnchor.constraint(equalToConstant: 22),
                iconView.leadingAnchor.constraint(equalTo: thumbContainer.leadingAnchor),
                iconView.trailingAnchor.constraint(equalTo: thumbContainer.trailingAnchor),
                iconView.topAnchor.constraint(equalTo: thumbContainer.topAnchor),
                iconView.bottomAnchor.constraint(equalTo: thumbContainer.bottomAnchor)
            ])
            leadingBadge = thumbContainer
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

        label.stringValue = title
        label.font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)
        label.textColor = .labelColor
        label.lineBreakMode = .byTruncatingTail
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.translatesAutoresizingMaskIntoConstraints = false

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
        addSubview(label)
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

            label.leadingAnchor.constraint(equalTo: leadingBadge.trailingAnchor, constant: 8),
            label.trailingAnchor.constraint(lessThanOrEqualTo: expandButton.leadingAnchor, constant: -8),
            label.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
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
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let fill: NSColor
            if isDark {
                fill = NSColor(srgbRed: 0.14, green: 0.15, blue: 0.18, alpha: isHovered ? 0.92 : 0.84)
            } else {
                fill = NSColor(srgbRed: 0.98, green: 0.99, blue: 1.00, alpha: isHovered ? 0.96 : 0.90)
            }
            fill.setFill()
            bounds.fill()
        }
    }
}

private final class PinMiniSymbolBadgeView: NSView {
    private let iconView = NSImageView()

    init(symbolName: String) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 11
        layer?.cornerCurve = .circular

        let config = NSImage.SymbolConfiguration(pointSize: 11.0, weight: .semibold)
        iconView.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: "文本贴图")?
            .withSymbolConfiguration(config)
        iconView.contentTintColor = .controlAccentColor
        iconView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(iconView)
        NSLayoutConstraint.activate([
            iconView.centerXAnchor.constraint(equalTo: centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
        refreshColors()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshColors()
    }

    private func refreshColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(isDark ? 0.24 : 0.13).cgColor
        }
    }
}

private final class PinMiniExpandButton: NSView {
    var onClick: (() -> Void)?
    private let iconView = NSImageView()
    private var trackingAreaRef: NSTrackingArea?
    private var isHovered = false
    private var isPressed = false

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 11
        layer?.cornerCurve = .circular

        let config = NSImage.SymbolConfiguration(pointSize: 10.0, weight: .semibold)
        iconView.image = NSImage(
            systemSymbolName: "arrow.up.left.and.arrow.down.right",
            accessibilityDescription: "展开贴图"
        )?.withSymbolConfiguration(config)
        iconView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(iconView)
        NSLayoutConstraint.activate([
            iconView.centerXAnchor.constraint(equalTo: centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
        refreshAppearance()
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
            onClick?()
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshAppearance()
    }

    private func refreshAppearance() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            if isPressed {
                layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(isDark ? 0.40 : 0.24).cgColor
                iconView.contentTintColor = .controlAccentColor
            } else if isHovered {
                layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(isDark ? 0.30 : 0.16).cgColor
                iconView.contentTintColor = .controlAccentColor
            } else {
                layer?.backgroundColor = (isDark
                    ? NSColor.white.withAlphaComponent(0.09)
                    : NSColor.black.withAlphaComponent(0.055)).cgColor
                iconView.contentTintColor = .secondaryLabelColor
            }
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
    let isDestructive: Bool
    let action: () -> Void
}

private final class PinStripHoverButton: NSView {
    var onTrigger: (() -> Void)?
    private let iconView = NSImageView()
    private var trackingAreaRef: NSTrackingArea?
    private var isHovered = false
    private var isPressed = false
    var isActiveState = false {
        didSet {
            if isActiveState != oldValue {
                updateAppearance()
            }
        }
    }
    let isDestructiveAction: Bool

    init(symbolName: String, tooltip: String, isDestructive: Bool) {
        self.isDestructiveAction = isDestructive
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 6.5
        layer?.cornerCurve = .continuous
        self.toolTip = tooltip

        let config = NSImage.SymbolConfiguration(pointSize: 11.5, weight: .medium)
        iconView.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: tooltip)?
            .withSymbolConfiguration(config)
        iconView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(iconView)
        NSLayoutConstraint.activate([
            iconView.centerXAnchor.constraint(equalTo: centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
        updateAppearance()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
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
        updateAppearance()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        isPressed = false
        updateAppearance()
    }

    override func mouseDown(with event: NSEvent) {
        isPressed = true
        updateAppearance()
    }

    override func mouseUp(with event: NSEvent) {
        let wasPressed = isPressed
        isPressed = false
        updateAppearance()
        let loc = convert(event.locationInWindow, from: nil)
        if wasPressed && bounds.contains(loc) {
            onTrigger?()
        }
    }

    func updateAppearance() {
        if isActiveState {
            let alpha: CGFloat = isPressed ? 0.78 : (isHovered ? 1.0 : 0.90)
            layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(alpha).cgColor
            iconView.contentTintColor = .white
            return
        }
        if isPressed || isHovered {
            if isDestructiveAction {
                layer?.backgroundColor = NSColor.systemRed.withAlphaComponent(isPressed ? 0.42 : 0.30).cgColor
                iconView.contentTintColor = NSColor(srgbRed: 1.0, green: 0.42, blue: 0.40, alpha: 1.0)
            } else {
                layer?.backgroundColor = NSColor.white.withAlphaComponent(isPressed ? 0.28 : 0.18).cgColor
                iconView.contentTintColor = .white
            }
        } else {
            layer?.backgroundColor = NSColor.clear.cgColor
            iconView.contentTintColor = isDestructiveAction
                ? NSColor(srgbRed: 1.0, green: 0.45, blue: 0.42, alpha: 0.95)
                : NSColor.white.withAlphaComponent(0.92)
        }
    }
}

final class PinActionStripView: NSVisualEffectView {
    private var buttonsByID: [PinActionButtonID: PinStripHoverButton] = [:]
    private var targetVisibility = false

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
        layer?.backgroundColor = NSColor(calibratedWhite: 0.09, alpha: 0.78).cgColor
        layer?.borderWidth = 0.5
        layer?.borderColor = NSColor.white.withAlphaComponent(0.22).cgColor
        alphaValue = 0.0
        isHidden = true

        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.spacing = 2
        stack.alignment = .centerY
        stack.edgeInsets = NSEdgeInsets(top: 3, left: 3, bottom: 3, right: 3)
        stack.translatesAutoresizingMaskIntoConstraints = false

        for spec in buttons {
            let button = PinStripHoverButton(
                symbolName: spec.symbolName,
                tooltip: spec.tooltip,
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
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setActive(_ active: Bool, for id: PinActionButtonID) {
        buttonsByID[id]?.isActiveState = active
    }

    func setVisible(_ visible: Bool) {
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
    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 9.5
        layer?.cornerCurve = .continuous
        layer?.backgroundColor = NSColor(calibratedWhite: 0.08, alpha: 0.76).cgColor
        layer?.borderWidth = 0.75
        layer?.borderColor = NSColor.systemOrange.withAlphaComponent(0.82).cgColor
        isHidden = true

        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.spacing = 4
        stack.alignment = .centerY
        stack.edgeInsets = NSEdgeInsets(top: 2.5, left: 6.5, bottom: 2.5, right: 7.5)
        stack.translatesAutoresizingMaskIntoConstraints = false

        let icon = NSImageView()
        let config = NSImage.SymbolConfiguration(pointSize: 9.5, weight: .semibold)
        icon.image = NSImage(systemSymbolName: "lock.fill", accessibilityDescription: "穿透锁定")?
            .withSymbolConfiguration(config)
        icon.contentTintColor = .systemOrange

        let label = NSTextField(labelWithString: "穿透锁定")
        label.font = NSFont.systemFont(ofSize: 10, weight: .semibold)
        label.textColor = .white

        stack.addArrangedSubview(icon)
        stack.addArrangedSubview(label)
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }
}

// MARK: - PinHUDToastView

final class PinHUDToastView: NSView {
    private let label = NSTextField(labelWithString: "")
    private var dismissWorkItem: DispatchWorkItem?

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 11.5
        layer?.cornerCurve = .continuous
        layer?.backgroundColor = NSColor(calibratedWhite: 0.08, alpha: 0.80).cgColor
        layer?.borderWidth = 0.5
        layer?.borderColor = NSColor.white.withAlphaComponent(0.20).cgColor
        alphaValue = 0.0
        isHidden = true

        label.font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold)
        label.textColor = .white
        label.alignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)

        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            label.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func show(message: String, duration: TimeInterval = 0.90) {
        dismissWorkItem?.cancel()
        label.stringValue = message
        layoutSubtreeIfNeeded()
        isHidden = false
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.10
            animator().alphaValue = 1.0
        }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.18
                self.animator().alphaValue = 0.0
            }, completionHandler: { [weak self] in
                if self?.alphaValue == 0.0 {
                    self?.isHidden = true
                }
            })
        }
        dismissWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }
}

// MARK: - PinOCRPopoverViewController

final class PinOCRPopoverViewController: NSViewController {
    private let result: OCRAnalysisResult
    private let onCopyText: (String) -> Void
    private let onClearHighlights: () -> Void
    private let onClose: () -> Void

    init(
        result: OCRAnalysisResult,
        onCopyText: @escaping (String) -> Void,
        onClearHighlights: @escaping () -> Void,
        onClose: @escaping () -> Void
    ) {
        self.result = result
        self.onCopyText = onCopyText
        self.onClearHighlights = onClearHighlights
        self.onClose = onClose
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 344, height: 284))

        let mainStack = NSStackView()
        mainStack.orientation = .vertical
        mainStack.spacing = 10
        mainStack.alignment = .leading
        mainStack.edgeInsets = NSEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
        mainStack.translatesAutoresizingMaskIntoConstraints = false

        let headerRow = NSStackView()
        headerRow.orientation = .horizontal
        headerRow.spacing = 6
        headerRow.alignment = .centerY
        headerRow.translatesAutoresizingMaskIntoConstraints = false

        let headerIcon = NSImageView()
        let iconConfig = NSImage.SymbolConfiguration(pointSize: 12.5, weight: .semibold)
        headerIcon.image = NSImage(systemSymbolName: "text.viewfinder", accessibilityDescription: "OCR")?
            .withSymbolConfiguration(iconConfig)
        headerIcon.contentTintColor = .controlAccentColor

        let titleLabel = NSTextField(labelWithString: "文字与二维码识别")
        titleLabel.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        let summaryLabel = NSTextField(
            labelWithString: "\(result.blocks.count) 段文字 · \(result.qrPayloads.count) 个二维码"
        )
        summaryLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        summaryLabel.textColor = .secondaryLabelColor
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)

        headerRow.addArrangedSubview(headerIcon)
        headerRow.addArrangedSubview(titleLabel)
        headerRow.addArrangedSubview(spacer)
        headerRow.addArrangedSubview(summaryLabel)
        mainStack.addArrangedSubview(headerRow)
        headerRow.widthAnchor.constraint(equalTo: mainStack.widthAnchor, constant: -24).isActive = true

        let hasText = !result.fullText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let hasQR = !result.qrPayloads.isEmpty

        if !hasText && !hasQR {
            let emptyLabel = NSTextField(labelWithString: "未在当前贴图中检测到文字或二维码")
            emptyLabel.font = NSFont.systemFont(ofSize: 12)
            emptyLabel.textColor = .secondaryLabelColor
            emptyLabel.alignment = .center
            emptyLabel.translatesAutoresizingMaskIntoConstraints = false
            mainStack.addArrangedSubview(emptyLabel)
            emptyLabel.widthAnchor.constraint(equalTo: mainStack.widthAnchor, constant: -24).isActive = true
            root.frame = NSRect(x: 0, y: 0, width: 304, height: 112)
        } else {
            if hasQR {
                let qrTitle = NSTextField(labelWithString: "二维码内容")
                qrTitle.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
                qrTitle.textColor = .secondaryLabelColor
                mainStack.addArrangedSubview(qrTitle)

                for (idx, payload) in result.qrPayloads.enumerated() {
                    let qrRow = NSStackView()
                    qrRow.orientation = .horizontal
                    qrRow.spacing = 6
                    qrRow.alignment = .centerY
                    qrRow.wantsLayer = true
                    qrRow.layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
                    qrRow.layer?.cornerRadius = 6
                    qrRow.layer?.cornerCurve = .continuous
                    qrRow.edgeInsets = NSEdgeInsets(top: 5, left: 8, bottom: 5, right: 6)

                    let payloadField = NSTextField(wrappingLabelWithString: payload)
                    payloadField.isSelectable = true
                    payloadField.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
                    payloadField.lineBreakMode = .byCharWrapping
                    payloadField.maximumNumberOfLines = 3
                    payloadField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

                    let copyBtn = NSButton(title: "复制二维码", target: self, action: #selector(handleCopyQR(_:)))
                    copyBtn.tag = idx
                    copyBtn.bezelStyle = .rounded
                    copyBtn.controlSize = .small
                    copyBtn.setContentCompressionResistancePriority(.required, for: .horizontal)

                    qrRow.addArrangedSubview(payloadField)
                    qrRow.addArrangedSubview(copyBtn)
                    mainStack.addArrangedSubview(qrRow)
                    qrRow.widthAnchor.constraint(equalTo: mainStack.widthAnchor, constant: -24).isActive = true
                }
            }

            if hasText {
                let textTitle = NSTextField(labelWithString: "识别文字（点击图中高亮框也可分段复制）")
                textTitle.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
                textTitle.textColor = .secondaryLabelColor
                mainStack.addArrangedSubview(textTitle)

                let scroll = NSScrollView()
                scroll.hasVerticalScroller = true
                scroll.autohidesScrollers = true
                scroll.borderType = .bezelBorder
                scroll.translatesAutoresizingMaskIntoConstraints = false

                let textView = NSTextView()
                textView.string = result.fullText
                textView.isEditable = false
                textView.isSelectable = true
                textView.font = NSFont.systemFont(ofSize: 12.5)
                textView.textColor = .labelColor
                textView.textContainerInset = NSSize(width: 6, height: 6)
                textView.isVerticallyResizable = true
                textView.isHorizontallyResizable = false
                textView.autoresizingMask = [.width]
                scroll.documentView = textView

                mainStack.addArrangedSubview(scroll)
                NSLayoutConstraint.activate([
                    scroll.widthAnchor.constraint(equalTo: mainStack.widthAnchor, constant: -24),
                    scroll.heightAnchor.constraint(equalToConstant: hasQR ? 120 : 165)
                ])
            }
        }

        let footer = NSStackView()
        footer.orientation = .horizontal
        footer.spacing = 8
        footer.alignment = .centerY

        if hasText {
            let copyAllBtn = NSButton(title: "复制全部文字", target: self, action: #selector(handleCopyAll))
            copyAllBtn.bezelStyle = .rounded
            copyAllBtn.controlSize = .small
            copyAllBtn.keyEquivalent = "\r"
            footer.addArrangedSubview(copyAllBtn)
        }
        if hasText || hasQR {
            let clearBtn = NSButton(title: "清除高亮", target: self, action: #selector(handleClear))
            clearBtn.bezelStyle = .rounded
            clearBtn.controlSize = .small
            footer.addArrangedSubview(clearBtn)
        }

        let footerSpacer = NSView()
        footerSpacer.setContentHuggingPriority(.init(1), for: .horizontal)
        footer.addArrangedSubview(footerSpacer)

        let closeBtn = NSButton(title: "关闭", target: self, action: #selector(handleClose))
        closeBtn.bezelStyle = .rounded
        closeBtn.controlSize = .small
        footer.addArrangedSubview(closeBtn)

        mainStack.addArrangedSubview(footer)
        footer.widthAnchor.constraint(equalTo: mainStack.widthAnchor, constant: -24).isActive = true

        root.addSubview(mainStack)
        NSLayoutConstraint.activate([
            mainStack.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            mainStack.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            mainStack.topAnchor.constraint(equalTo: root.topAnchor),
            mainStack.bottomAnchor.constraint(equalTo: root.bottomAnchor)
        ])

        view = root
    }

    @objc private func handleCopyAll() {
        onCopyText(result.fullText)
    }

    @objc private func handleCopyQR(_ sender: NSButton) {
        guard sender.tag >= 0 && sender.tag < result.qrPayloads.count else { return }
        onCopyText(result.qrPayloads[sender.tag])
    }

    @objc private func handleClear() {
        onClearHighlights()
    }

    @objc private func handleClose() {
        onClose()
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
