import AppKit
import CoreGraphics
import ClipPinCore

// MARK: - PinPanel

final class PinPanel: NSPanel {
    var onEscape: (() -> Bool)?
    var onShortcut: ((NSEvent) -> Bool)?
    var onScrollEvent: ((NSEvent) -> Bool)?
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
        if event.keyCode == 53 { // ESC
            if onEscape?() == true { return }
        }
        if onShortcut?(event) == true { return }
        super.keyDown(with: event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.keyCode == 53 && onEscape?() == true {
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

    override func setFrameOrigin(_ point: NSPoint) {
        super.setFrameOrigin(point)
        onDidMoveFrame?()
    }

    override func setFrame(_ frameRect: NSRect, display flag: Bool) {
        super.setFrame(frameRect, display: flag)
        onDidMoveFrame?()
    }
}

// MARK: - PinInteractionOverlay / Drag Helpers

private final class PinDragSession {
    let startMouseLocation: CGPoint
    let startOrigin: CGPoint

    init(startMouseLocation: CGPoint, startOrigin: CGPoint) {
        self.startMouseLocation = startMouseLocation
        self.startOrigin = startOrigin
    }

    func newOrigin(for currentMouseLocation: CGPoint) -> CGPoint {
        CGPoint(
            x: startOrigin.x + (currentMouseLocation.x - startMouseLocation.x),
            y: startOrigin.y + (currentMouseLocation.y - startMouseLocation.y)
        )
    }
}

// MARK: - PinImageDisplayView

final class PinImageDisplayView: NSView {
    var onDoubleClick: (() -> Void)?
    var onRequestContextMenu: ((NSEvent) -> Void)?
    var onClickOCRBlock: ((RecognizedTextBlock) -> Void)?
    var onScroll: ((NSEvent) -> Bool)?

    private let imageLayer = CALayer()
    private var ocrOverlayViews: [OCRHighlightButton] = []
    private var currentImage: CGImage?
    private var currentZoomScale: CGFloat = 1.0
    private var dragSession: PinDragSession?
    private var ocrBlocks: [RecognizedTextBlock] = []

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = true
        layer?.cornerRadius = PinConstants.cornerRadius
        layer?.addSublayer(imageLayer)
        imageLayer.contentsGravity = .resizeAspect
        imageLayer.masksToBounds = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        imageLayer.frame = bounds
        CATransaction.commit()
        layoutOCRBoxes()
    }

    func updateImage(_ cgImage: CGImage, zoomScale: CGFloat) {
        currentImage = cgImage
        currentZoomScale = zoomScale
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        imageLayer.contents = cgImage
        imageLayer.contentsScale = window?.backingScaleFactor ?? 2.0
        imageLayer.magnificationFilter = zoomScale >= 2.25 ? .nearest : .linear
        imageLayer.minificationFilter = .trilinear
        imageLayer.frame = bounds
        CATransaction.commit()
    }

    func updateZoomScale(_ zoomScale: CGFloat) {
        currentZoomScale = zoomScale
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        imageLayer.magnificationFilter = zoomScale >= 2.25 ? .nearest : .linear
        CATransaction.commit()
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
            button.frame = rect.insetBy(dx: -1.5, dy: -1.0)
        }
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeKeyAndOrderFront(nil)
        if event.clickCount == 2 {
            dragSession = nil
            onDoubleClick?()
            return
        }
        if let window {
            dragSession = PinDragSession(startMouseLocation: NSEvent.mouseLocation, startOrigin: window.frame.origin)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let session = dragSession, let window else { return }
        window.setFrameOrigin(session.newOrigin(for: NSEvent.mouseLocation))
    }

    override func mouseUp(with event: NSEvent) {
        dragSession = nil
    }

    override func rightMouseDown(with event: NSEvent) {
        window?.makeKeyAndOrderFront(nil)
        onRequestContextMenu?(event)
    }

    override func scrollWheel(with event: NSEvent) {
        if onScroll?(event) == true { return }
        super.scrollWheel(with: event)
    }
}

private final class OCRHighlightButton: NSView {
    let block: RecognizedTextBlock
    private let onClick: (RecognizedTextBlock) -> Void
    private var trackingAreaRef: NSTrackingArea?
    private var isHovered = false

    init(block: RecognizedTextBlock, onClick: @escaping (RecognizedTextBlock) -> Void) {
        self.block = block
        self.onClick = onClick
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 3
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
        // Brief flash confirmation
        layer?.backgroundColor = NSColor.systemGreen.withAlphaComponent(0.32).cgColor
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { [weak self] in
            self?.updateAppearance()
        }
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }

    private func updateAppearance() {
        if isHovered {
            layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.28).cgColor
            layer?.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.88).cgColor
        } else {
            layer?.backgroundColor = NSColor.systemYellow.withAlphaComponent(0.18).cgColor
            layer?.borderColor = NSColor.systemOrange.withAlphaComponent(0.65).cgColor
        }
    }
}

// MARK: - PinTextCardView

final class PinTextCardView: NSVisualEffectView {
    var onDoubleClick: (() -> Void)?
    var onRequestContextMenu: ((NSEvent) -> Void)?
    var onScroll: ((NSEvent) -> Bool)?

    private let veilLayer = CALayer()
    private let scrollView = NSScrollView()
    private let textView = PinSelectableTextView()
    private let gripPill = NSView()
    private var dragSession: PinDragSession?

    var selectedText: String? {
        let range = textView.selectedRange()
        guard range.length > 0 else { return nil }
        return (textView.string as NSString).substring(with: range)
    }

    init(text: String, zoomScale: CGFloat) {
        super.init(frame: .zero)
        material = .hudWindow
        blendingMode = .behindWindow
        state = .active
        wantsLayer = true
        layer?.cornerRadius = PinConstants.textCornerRadius
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.borderWidth = 0.5

        veilLayer.cornerRadius = PinConstants.textCornerRadius
        veilLayer.cornerCurve = .continuous
        layer?.addSublayer(veilLayer)

        gripPill.wantsLayer = true
        gripPill.layer?.cornerRadius = 2.0
        gripPill.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.16).cgColor
        gripPill.translatesAutoresizingMaskIntoConstraints = false
        addSubview(gripPill)

        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 3.0
        textView.defaultParagraphStyle = paragraph
        textView.string = text
        textView.isEditable = false
        textView.isSelectable = true
        textView.drawsBackground = false
        textView.textColor = .labelColor
        textView.isRichText = false
        textView.importsGraphics = false
        textView.textContainerInset = NSSize(width: 2, height: 2)
        textView.textContainer?.widthTracksTextView = true
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.onDoubleClick = { [weak self] in self?.onDoubleClick?() }
        textView.onRequestContextMenu = { [weak self] event in self?.onRequestContextMenu?(event) }
        textView.onScroll = { [weak self] event in self?.onScroll?(event) ?? false }
        updateFontScale(zoomScale)

        scrollView.documentView = textView
        addSubview(scrollView)

        NSLayoutConstraint.activate([
            gripPill.topAnchor.constraint(equalTo: topAnchor, constant: 7),
            gripPill.centerXAnchor.constraint(equalTo: centerXAnchor),
            gripPill.widthAnchor.constraint(equalToConstant: 34),
            gripPill.heightAnchor.constraint(equalToConstant: 3.5),

            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            scrollView.topAnchor.constraint(equalTo: topAnchor, constant: 18),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12)
        ])
        updateGlassAppearance()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        veilLayer.frame = bounds
        CATransaction.commit()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateGlassAppearance()
    }

    private func updateGlassAppearance() {
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        if isDark {
            veilLayer.backgroundColor = NSColor(calibratedWhite: 0.12, alpha: 0.76).cgColor
            layer?.borderColor = NSColor.white.withAlphaComponent(0.16).cgColor
        } else {
            veilLayer.backgroundColor = NSColor.white.withAlphaComponent(0.86).cgColor
            layer?.borderColor = NSColor.black.withAlphaComponent(0.11).cgColor
        }
    }

    func updateFontScale(_ zoomScale: CGFloat) {
        let size = max(9.0, PinConstants.baseTextFontSize * zoomScale)
        textView.font = NSFont.systemFont(ofSize: size, weight: .regular)
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeKeyAndOrderFront(nil)
        if event.clickCount == 2 {
            dragSession = nil
            onDoubleClick?()
            return
        }
        if let window {
            dragSession = PinDragSession(startMouseLocation: NSEvent.mouseLocation, startOrigin: window.frame.origin)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let session = dragSession, let window else { return }
        window.setFrameOrigin(session.newOrigin(for: NSEvent.mouseLocation))
    }

    override func mouseUp(with event: NSEvent) {
        dragSession = nil
    }

    override func rightMouseDown(with event: NSEvent) {
        window?.makeKeyAndOrderFront(nil)
        onRequestContextMenu?(event)
    }

    override func scrollWheel(with event: NSEvent) {
        if onScroll?(event) == true { return }
        super.scrollWheel(with: event)
    }
}

private final class PinSelectableTextView: NSTextView {
    var onDoubleClick: (() -> Void)?
    var onRequestContextMenu: ((NSEvent) -> Void)?
    var onScroll: ((NSEvent) -> Bool)?

    override func mouseDown(with event: NSEvent) {
        window?.makeKeyAndOrderFront(nil)
        if event.clickCount == 2 {
            onDoubleClick?()
            return
        }
        super.mouseDown(with: event)
    }

    override func rightMouseDown(with event: NSEvent) {
        window?.makeKeyAndOrderFront(nil)
        onRequestContextMenu?(event)
    }

    override func scrollWheel(with event: NSEvent) {
        if onScroll?(event) == true { return }
        super.scrollWheel(with: event)
    }
}

// MARK: - PinMiniBadgeView

final class PinMiniBadgeView: NSVisualEffectView {
    var onDoubleClick: (() -> Void)?
    var onRequestContextMenu: ((NSEvent) -> Void)?

    private var dragSession: PinDragSession?

    init(thumbnail: NSImage?, title: String) {
        super.init(frame: .zero)
        material = .hudWindow
        blendingMode = .behindWindow
        state = .active
        wantsLayer = true
        layer?.cornerRadius = PinConstants.miniBadgeHeight / 2
        layer?.masksToBounds = true
        layer?.borderWidth = 1.0
        layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.55).cgColor

        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.spacing = 6
        stack.alignment = .centerY
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 8, bottom: 0, right: 10)
        stack.translatesAutoresizingMaskIntoConstraints = false

        let iconView = NSImageView()
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.wantsLayer = true
        iconView.layer?.cornerRadius = 4
        iconView.layer?.masksToBounds = true
        if let thumbnail {
            iconView.image = thumbnail
        } else {
            let sym = NSImage(systemSymbolName: "doc.text", accessibilityDescription: "文本贴图")
            iconView.image = sym
            iconView.contentTintColor = .labelColor
        }
        NSLayoutConstraint.activate([
            iconView.widthAnchor.constraint(equalToConstant: 20),
            iconView.heightAnchor.constraint(equalToConstant: 20)
        ])

        let label = NSTextField(labelWithString: title)
        label.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        label.textColor = .labelColor
        label.lineBreakMode = .byTruncatingMiddle
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        stack.addArrangedSubview(iconView)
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

    override func mouseDown(with event: NSEvent) {
        window?.makeKeyAndOrderFront(nil)
        if event.clickCount == 2 {
            dragSession = nil
            onDoubleClick?()
            return
        }
        if let window {
            dragSession = PinDragSession(startMouseLocation: NSEvent.mouseLocation, startOrigin: window.frame.origin)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let session = dragSession, let window else { return }
        window.setFrameOrigin(session.newOrigin(for: NSEvent.mouseLocation))
    }

    override func mouseUp(with event: NSEvent) {
        dragSession = nil
    }

    override func rightMouseDown(with event: NSEvent) {
        window?.makeKeyAndOrderFront(nil)
        onRequestContextMenu?(event)
    }
}

// MARK: - PinActionStripView

struct PinActionButtonSpec {
    let symbolName: String
    let tooltip: String
    let isDestructive: Bool
    let action: () -> Void
}

private final class PinStripHoverButton: NSButton {
    private var trackingAreaRef: NSTrackingArea?
    private var isHovered = false
    let isDestructiveAction: Bool

    init(isDestructive: Bool) {
        self.isDestructiveAction = isDestructive
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.cornerCurve = .continuous
        focusRingType = .none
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
        updateAppearance()
    }

    func updateAppearance() {
        if isHovered {
            if isDestructiveAction {
                layer?.backgroundColor = NSColor.systemRed.withAlphaComponent(0.28).cgColor
                contentTintColor = .systemRed
            } else {
                layer?.backgroundColor = NSColor.white.withAlphaComponent(0.18).cgColor
                contentTintColor = .white
            }
        } else {
            layer?.backgroundColor = NSColor.clear.cgColor
            contentTintColor = isDestructiveAction
                ? NSColor.systemRed.withAlphaComponent(0.92)
                : NSColor.white.withAlphaComponent(0.90)
        }
    }
}

final class PinActionStripView: NSVisualEffectView {
    private var actions: [() -> Void] = []

    init(buttons: [PinActionButtonSpec]) {
        super.init(frame: .zero)
        material = .hudWindow
        blendingMode = .behindWindow
        state = .active
        appearance = NSAppearance(named: .darkAqua)
        wantsLayer = true
        layer?.cornerRadius = 11
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.backgroundColor = NSColor(calibratedWhite: 0.08, alpha: 0.74).cgColor
        layer?.borderWidth = 0.5
        layer?.borderColor = NSColor.white.withAlphaComponent(0.20).cgColor
        alphaValue = 0.0
        isHidden = true

        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.spacing = 2
        stack.alignment = .centerY
        stack.edgeInsets = NSEdgeInsets(top: 3, left: 4, bottom: 3, right: 4)
        stack.translatesAutoresizingMaskIntoConstraints = false

        for (index, spec) in buttons.enumerated() {
            actions.append(spec.action)
            let button = PinStripHoverButton(isDestructive: spec.isDestructive)
            button.bezelStyle = .shadowlessSquare
            button.isBordered = false
            button.title = ""
            button.toolTip = spec.tooltip
            button.tag = index
            button.target = self
            button.action = #selector(handleButton(_:))

            let config = NSImage.SymbolConfiguration(pointSize: 11.5, weight: .medium)
            if let img = NSImage(systemSymbolName: spec.symbolName, accessibilityDescription: spec.tooltip)?
                .withSymbolConfiguration(config) {
                button.image = img
            }
            button.updateAppearance()
            button.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                button.widthAnchor.constraint(equalToConstant: 24),
                button.heightAnchor.constraint(equalToConstant: 22)
            ])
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

    @objc private func handleButton(_ sender: NSButton) {
        guard sender.tag >= 0 && sender.tag < actions.count else { return }
        actions[sender.tag]()
    }

    func setVisible(_ visible: Bool) {
        if visible {
            isHidden = false
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.14
                animator().alphaValue = 1.0
            }
        } else {
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.18
                animator().alphaValue = 0.0
            }, completionHandler: { [weak self] in
                if self?.alphaValue == 0.0 {
                    self?.isHidden = true
                }
            })
        }
    }
}

// MARK: - PinLockBadgeView

final class PinLockBadgeView: NSView {
    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 9
        layer?.backgroundColor = NSColor.black.withAlphaComponent(0.68).cgColor
        layer?.borderWidth = 0.75
        layer?.borderColor = NSColor.systemOrange.withAlphaComponent(0.75).cgColor
        isHidden = true

        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.spacing = 4
        stack.alignment = .centerY
        stack.edgeInsets = NSEdgeInsets(top: 2, left: 6, bottom: 2, right: 7)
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
}

// MARK: - PinHUDToastView

final class PinHUDToastView: NSView {
    private let label = NSTextField(labelWithString: "")
    private var dismissWorkItem: DispatchWorkItem?

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 11
        layer?.backgroundColor = NSColor.black.withAlphaComponent(0.74).cgColor
        layer?.borderWidth = 0.5
        layer?.borderColor = NSColor.white.withAlphaComponent(0.18).cgColor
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

    func show(message: String, duration: TimeInterval = 0.95) {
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
                ctx.duration = 0.25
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
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 340, height: 280))

        let mainStack = NSStackView()
        mainStack.orientation = .vertical
        mainStack.spacing = 10
        mainStack.alignment = .leading
        mainStack.edgeInsets = NSEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
        mainStack.translatesAutoresizingMaskIntoConstraints = false

        // Header
        let headerRow = NSStackView()
        headerRow.orientation = .horizontal
        headerRow.alignment = .centerY
        headerRow.translatesAutoresizingMaskIntoConstraints = false

        let titleLabel = NSTextField(labelWithString: "文字与二维码识别")
        titleLabel.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        let summaryLabel = NSTextField(
            labelWithString: "\(result.blocks.count) 段文字 · \(result.qrPayloads.count) 个二维码"
        )
        summaryLabel.font = NSFont.systemFont(ofSize: 11)
        summaryLabel.textColor = .secondaryLabelColor
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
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
            root.frame = NSRect(x: 0, y: 0, width: 300, height: 110)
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

        // Footer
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
    private var trackingAreaRef: NSTrackingArea?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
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
        onHoverChanged?(true)
    }

    override func mouseExited(with event: NSEvent) {
        onHoverChanged?(false)
    }
}
