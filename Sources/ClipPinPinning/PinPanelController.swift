import AppKit
import CoreGraphics
import UniformTypeIdentifiers
import ClipPinCore
import ClipPinAnnotation

enum PinContentPayload {
    case image(baseImage: CGImage, dpiScale: CGFloat, document: AnnotationDocument, storedImageRelPath: String?)
    case text(String)
}

final class PinPanelController: NSObject, NSPopoverDelegate {
    let id = UUID()
    let panel: PinPanel

    private(set) var isImagePin: Bool
    private var baseImage: CGImage?
    private var dpiScale: CGFloat = 2.0
    private var renderedImage: CGImage?
    private var document: AnnotationDocument = AnnotationDocument()
    private var storedImageRelPath: String?
    private var textContent: String = ""

    private(set) var zoomScale: CGFloat = 1.0
    private(set) var opacity: CGFloat = 1.0
    private(set) var isCollapsed: Bool = false
    private(set) var isClickThroughLocked: Bool = false
    private(set) var isAnnotating: Bool = false

    private var expandedFrame: CGRect
    private var preAnnotationDocument: AnnotationDocument?

    private let rootView = PinRootContainerView()
    private var imageView: PinImageDisplayView?
    private var textCardView: PinTextCardView?
    private var miniBadgeView: PinMiniBadgeView?
    private var actionStripView: PinActionStripView?
    private let lockBadgeView = PinLockBadgeView()
    private let hudView = PinHUDToastView()

    private var annotationSession: AnnotationSessionController?
    private var toolbarPanel: PinToolbarPanel?
    private var ocrPopover: NSPopover?
    private var ocrRequestToken = UUID()
    private var hasActiveOCRResults = false
    private var isPointerInside = false

    private let onClose: (PinPanelController, Bool) -> Void
    private let onStateChanged: () -> Void
    private let onToggleAllVisibility: () -> Void

    init(
        payload: PinContentPayload,
        initialFrame: CGRect,
        initialZoom: CGFloat,
        initialOpacity: CGFloat,
        onClose: @escaping (PinPanelController, Bool) -> Void,
        onStateChanged: @escaping () -> Void,
        onToggleAllVisibility: @escaping () -> Void
    ) {
        self.expandedFrame = initialFrame
        self.zoomScale = PinUtilities.clamp(initialZoom, min: PinConstants.minZoom, max: PinConstants.maxZoom)
        self.opacity = PinUtilities.clamp(initialOpacity, min: PinConstants.minOpacity, max: PinConstants.maxOpacity)
        self.onClose = onClose
        self.onStateChanged = onStateChanged
        self.onToggleAllVisibility = onToggleAllVisibility

        switch payload {
        case let .image(baseImage, dpiScale, document, relPath):
            self.isImagePin = true
            self.baseImage = baseImage
            self.dpiScale = max(1.0, dpiScale)
            self.document = document
            self.storedImageRelPath = relPath
        case let .text(text):
            self.isImagePin = false
            self.textContent = text
        }

        self.panel = PinPanel(
            contentRect: initialFrame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        super.init()

        configurePanel()
        configureContent()
        updateBorderStyle()
        panel.alphaValue = opacity
    }

    deinit {
        tearDownOCR()
        tearDownAnnotationPanels()
    }

    // MARK: - Setup

    private func configurePanel() {
        panel.contentView = rootView
        panel.onEscape = { [weak self] in
            self?.handleEscape() ?? false
        }
        panel.onShortcut = { [weak self] event in
            self?.handleKeyEquivalent(event) ?? false
        }
        panel.onScrollEvent = { [weak self] event in
            self?.handleScroll(event) ?? false
        }
        panel.onDidMoveFrame = { [weak self] in
            guard let self else { return }
            if self.isAnnotating, let toolbarPanel = self.toolbarPanel {
                toolbarPanel.reposition(relativeTo: self.panel.frame)
            }
            if !self.isCollapsed {
                self.expandedFrame = self.panel.frame
            }
        }

        rootView.onHoverChanged = { [weak self] inside in
            guard let self else { return }
            self.isPointerInside = inside
            self.refreshActionStripVisibility()
        }
    }

    private func configureContent() {
        rootView.layer?.cornerRadius = isImagePin ? PinConstants.cornerRadius : PinConstants.textCornerRadius
        rootView.layer?.masksToBounds = false

        if isImagePin {
            rebuildRenderedImage()
            let view = PinImageDisplayView(frame: rootView.bounds)
            view.translatesAutoresizingMaskIntoConstraints = false
            if let renderedImage {
                view.updateImage(renderedImage, zoomScale: zoomScale)
            }
            view.onDoubleClick = { [weak self] in self?.toggleCollapse() }
            view.onRequestContextMenu = { [weak self] event in self?.presentContextMenu(for: event) }
            view.onClickOCRBlock = { [weak self] block in
                PasteboardService.shared.copyTextToClipboard(block.text, recordInHistory: false)
                self?.showHUD("已复制文字")
            }
            view.onScroll = { [weak self] event in self?.handleScroll(event) ?? false }
            rootView.addSubview(view)
            NSLayoutConstraint.activate([
                view.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
                view.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
                view.topAnchor.constraint(equalTo: rootView.topAnchor),
                view.bottomAnchor.constraint(equalTo: rootView.bottomAnchor)
            ])
            imageView = view
        } else {
            let view = PinTextCardView(text: textContent, zoomScale: zoomScale)
            view.translatesAutoresizingMaskIntoConstraints = false
            view.onDoubleClick = { [weak self] in self?.toggleCollapse() }
            view.onRequestContextMenu = { [weak self] event in self?.presentContextMenu(for: event) }
            view.onScroll = { [weak self] event in self?.handleScroll(event) ?? false }
            rootView.addSubview(view)
            NSLayoutConstraint.activate([
                view.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
                view.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
                view.topAnchor.constraint(equalTo: rootView.topAnchor),
                view.bottomAnchor.constraint(equalTo: rootView.bottomAnchor)
            ])
            textCardView = view
        }

        // Hover action strip
        let stripButtons = makeActionStripButtons()
        let strip = PinActionStripView(buttons: stripButtons)
        strip.translatesAutoresizingMaskIntoConstraints = false
        rootView.addSubview(strip)
        NSLayoutConstraint.activate([
            strip.topAnchor.constraint(equalTo: rootView.topAnchor, constant: 6),
            strip.trailingAnchor.constraint(equalTo: rootView.trailingAnchor, constant: -6)
        ])
        actionStripView = strip

        // Click-through lock badge
        lockBadgeView.translatesAutoresizingMaskIntoConstraints = false
        rootView.addSubview(lockBadgeView)
        NSLayoutConstraint.activate([
            lockBadgeView.topAnchor.constraint(equalTo: rootView.topAnchor, constant: 6),
            lockBadgeView.leadingAnchor.constraint(equalTo: rootView.leadingAnchor, constant: 6)
        ])

        // HUD toast pill
        hudView.translatesAutoresizingMaskIntoConstraints = false
        rootView.addSubview(hudView)
        NSLayoutConstraint.activate([
            hudView.centerXAnchor.constraint(equalTo: rootView.centerXAnchor),
            hudView.bottomAnchor.constraint(equalTo: rootView.bottomAnchor, constant: -10)
        ])
    }

    private func makeActionStripButtons() -> [PinActionButtonSpec] {
        if isImagePin {
            return [
                PinActionButtonSpec(symbolName: "doc.on.doc", tooltip: "复制图片 (⌘C)", isDestructive: false) { [weak self] in
                    self?.copyPrimaryContent()
                },
                PinActionButtonSpec(symbolName: "pencil.tip.crop.circle", tooltip: "标注/二次编辑 (⌘E)", isDestructive: false) { [weak self] in
                    self?.toggleAnnotationMode()
                },
                PinActionButtonSpec(symbolName: "text.viewfinder", tooltip: "识别文字/二维码 (OCR)", isDestructive: false) { [weak self] in
                    self?.triggerOCR()
                },
                PinActionButtonSpec(symbolName: "square.and.arrow.down", tooltip: "另存为 PNG (⌘S)", isDestructive: false) { [weak self] in
                    self?.saveImageAsPNG()
                },
                PinActionButtonSpec(symbolName: "lock", tooltip: "鼠标穿透锁定 (⌘L)", isDestructive: false) { [weak self] in
                    self?.setClickThroughLocked(true)
                },
                PinActionButtonSpec(symbolName: "arrow.down.right.and.arrow.up.left", tooltip: "折叠 (双击)", isDestructive: false) { [weak self] in
                    self?.toggleCollapse()
                },
                PinActionButtonSpec(symbolName: "xmark", tooltip: "关闭 (ESC)", isDestructive: true) { [weak self] in
                    self?.close(pushToClosedStack: true)
                }
            ]
        } else {
            return [
                PinActionButtonSpec(symbolName: "doc.on.doc", tooltip: "复制文字 (⌘C)", isDestructive: false) { [weak self] in
                    self?.copyPrimaryContent()
                },
                PinActionButtonSpec(symbolName: "lock", tooltip: "鼠标穿透锁定 (⌘L)", isDestructive: false) { [weak self] in
                    self?.setClickThroughLocked(true)
                },
                PinActionButtonSpec(symbolName: "arrow.down.right.and.arrow.up.left", tooltip: "折叠 (双击)", isDestructive: false) { [weak self] in
                    self?.toggleCollapse()
                },
                PinActionButtonSpec(symbolName: "xmark", tooltip: "关闭 (ESC)", isDestructive: true) { [weak self] in
                    self?.close(pushToClosedStack: true)
                }
            ]
        }
    }

    // MARK: - Window Lifecycle

    func show() {
        panel.orderFrontRegardless()
        panel.invalidateShadow()
    }

    func hideTemporarily() {
        ocrPopover?.close()
        toolbarPanel?.orderOut(nil)
        panel.orderOut(nil)
    }

    func revealFromHidden() {
        panel.orderFrontRegardless()
        if isAnnotating {
            toolbarPanel?.attach(to: panel)
        }
    }

    func close(pushToClosedStack: Bool) {
        if isAnnotating {
            commitAnnotationAndExit(copyResult: false, showFeedback: false)
        }
        tearDownOCR()
        tearDownAnnotationPanels()
        panel.orderOut(nil)
        onClose(self, pushToClosedStack)
    }

    func buildClosedPinRecord() -> ClosedPinRecord {
        let saveFrame = isCollapsed ? expandedFrame : panel.frame
        if isImagePin, let baseImage {
            let relPath = ensureStoredImageRelPath(for: baseImage)
            return ClosedPinRecord(
                isTextPin: false,
                textContent: nil,
                imageRelPath: relPath,
                annotationJSON: document.isEmpty ? nil : document.encodedJSON(),
                frameOriginX: Double(saveFrame.origin.x),
                frameOriginY: Double(saveFrame.origin.y),
                frameWidth: Double(saveFrame.size.width),
                frameHeight: Double(saveFrame.size.height),
                zoomScale: Double(zoomScale),
                opacity: Double(opacity),
                closedAt: Date()
            )
        } else {
            return ClosedPinRecord(
                isTextPin: true,
                textContent: textContent,
                imageRelPath: nil,
                annotationJSON: nil,
                frameOriginX: Double(saveFrame.origin.x),
                frameOriginY: Double(saveFrame.origin.y),
                frameWidth: Double(saveFrame.size.width),
                frameHeight: Double(saveFrame.size.height),
                zoomScale: Double(zoomScale),
                opacity: Double(opacity),
                closedAt: Date()
            )
        }
    }

    private func ensureStoredImageRelPath(for cgImage: CGImage) -> String? {
        if let existing = storedImageRelPath, !existing.isEmpty {
            let url = ClipPinStorage.shared.baseDirectoryURL.appendingPathComponent(existing)
            if FileManager.default.fileExists(atPath: url.path) {
                return existing
            }
        }
        let relPath = ClipPinStorage.shared.storeImageFileForPin(
            cgImage: cgImage,
            dpiScale: dpiScale
        )
        storedImageRelPath = relPath
        return storedImageRelPath
    }

    // MARK: - Appearance & Overlays

    private func updateBorderStyle() {
        rootView.layer?.borderWidth = isClickThroughLocked ? 1.5 : 0.75
        if isClickThroughLocked {
            rootView.layer?.borderColor = NSColor.systemOrange.withAlphaComponent(0.65).cgColor
        } else if isAnnotating {
            rootView.layer?.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.85).cgColor
        } else {
            rootView.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.45).cgColor
        }
    }

    private func refreshActionStripVisibility() {
        guard let strip = actionStripView else { return }
        let shouldShow = isPointerInside && !isCollapsed && !isClickThroughLocked && !isAnnotating
        let minWidth: CGFloat = isImagePin ? 168 : 102
        strip.setVisible(shouldShow && panel.frame.width >= minWidth && panel.frame.height >= 36)
    }

    private func showHUD(_ text: String) {
        guard !isCollapsed else { return }
        hudView.show(message: text)
    }

    // MARK: - Zoom & Opacity

    private var basePointSize: CGSize {
        if isImagePin, let baseImage {
            return CGSize(
                width: CGFloat(baseImage.width) / max(dpiScale, 1.0),
                height: CGFloat(baseImage.height) / max(dpiScale, 1.0)
            )
        }
        let screen = PinUtilities.activeScreen(containing: CGPoint(x: panel.frame.midX, y: panel.frame.midY))
        return PinUtilities.measureTextPinSize(for: textContent, zoomScale: 1.0, maxScreenWidth: screen.visibleFrame.width)
    }

    private func handleScroll(_ event: NSEvent) -> Bool {
        if isAnnotating { return false }
        let rawDelta = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY : event.scrollingDeltaY * 10.0
        guard abs(rawDelta) > 0.01 else { return false }

        if event.modifierFlags.contains(.option) {
            let delta = rawDelta * 0.006
            setOpacity(opacity + delta, showFeedback: true)
            return true
        }

        if isCollapsed { return false }

        let factor = exp(rawDelta * 0.0045)
        let targetZoom = PinUtilities.clamp(zoomScale * factor, min: PinConstants.minZoom, max: PinConstants.maxZoom)
        applyZoom(targetZoom, anchorScreenPoint: NSEvent.mouseLocation, showFeedback: true)
        return true
    }

    func applyZoom(_ newZoom: CGFloat, anchorScreenPoint: CGPoint?, showFeedback: Bool) {
        guard !isCollapsed, !isAnnotating else { return }
        let clamped = PinUtilities.clamp(newZoom, min: PinConstants.minZoom, max: PinConstants.maxZoom)
        let oldFrame = panel.frame
        let newSize: CGSize

        if isImagePin {
            let base = basePointSize
            newSize = CGSize(
                width: max(PinConstants.minPinDimension, (base.width * clamped).rounded()),
                height: max(PinConstants.minPinDimension, (base.height * clamped).rounded())
            )
        } else {
            let screen = PinUtilities.activeScreen(containing: CGPoint(x: oldFrame.midX, y: oldFrame.midY))
            newSize = PinUtilities.measureTextPinSize(
                for: textContent,
                zoomScale: clamped,
                maxScreenWidth: screen.visibleFrame.width
            )
            textCardView?.updateFontScale(clamped)
        }

        let anchor = anchorScreenPoint ?? CGPoint(x: oldFrame.midX, y: oldFrame.midY)
        let relX = (anchor.x - oldFrame.minX) / max(oldFrame.width, 1)
        let relY = (anchor.y - oldFrame.minY) / max(oldFrame.height, 1)
        let newOrigin = CGPoint(
            x: (anchor.x - newSize.width * relX).rounded(),
            y: (anchor.y - newSize.height * relY).rounded()
        )

        zoomScale = clamped
        let nextFrame = CGRect(origin: newOrigin, size: newSize)
        expandedFrame = nextFrame
        panel.setFrame(nextFrame, display: true)
        panel.invalidateShadow()
        imageView?.updateZoomScale(clamped)
        refreshActionStripVisibility()

        if showFeedback {
            showHUD(PinUtilities.formatPercentage(clamped))
        }
    }

    func resetZoomToOneToOne() {
        if isCollapsed {
            toggleCollapse()
        }
        applyZoom(1.0, anchorScreenPoint: CGPoint(x: panel.frame.midX, y: panel.frame.midY), showFeedback: true)
    }

    func setOpacity(_ value: CGFloat, showFeedback: Bool) {
        opacity = PinUtilities.clamp(value, min: PinConstants.minOpacity, max: PinConstants.maxOpacity)
        panel.alphaValue = opacity
        if showFeedback {
            showHUD("透明度 \(PinUtilities.formatPercentage(opacity))")
        }
    }

    // MARK: - Collapse / Expand

    func toggleCollapse() {
        if isClickThroughLocked { return }
        if isAnnotating {
            commitAnnotationAndExit()
        }
        tearDownOCR()

        if !isCollapsed {
            expandedFrame = panel.frame
            isCollapsed = true

            imageView?.isHidden = true
            textCardView?.isHidden = true
            actionStripView?.isHidden = true
            hudView.isHidden = true

            let badgeSize: CGSize
            let badge: PinMiniBadgeView
            if isImagePin {
                let thumb = renderedImage.map { PinUtilities.makeThumbnail(from: $0, maxPixelSize: 44) }
                let label = baseImage.map { "\($0.width)×\($0.height)" } ?? "贴图"
                badge = PinMiniBadgeView(thumbnail: thumb, title: label)
                badgeSize = CGSize(width: PinConstants.imageMiniBadgeWidth, height: PinConstants.miniBadgeHeight)
            } else {
                let snippet = PinUtilities.singleLineSnippet(from: textContent, maxLength: 12)
                badge = PinMiniBadgeView(thumbnail: nil, title: snippet)
                badgeSize = CGSize(width: PinConstants.textMiniBadgeWidth, height: PinConstants.miniBadgeHeight)
            }
            badge.translatesAutoresizingMaskIntoConstraints = false
            badge.onDoubleClick = { [weak self] in self?.toggleCollapse() }
            badge.onRequestContextMenu = { [weak self] event in self?.presentContextMenu(for: event) }
            rootView.addSubview(badge)
            NSLayoutConstraint.activate([
                badge.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
                badge.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
                badge.topAnchor.constraint(equalTo: rootView.topAnchor),
                badge.bottomAnchor.constraint(equalTo: rootView.bottomAnchor)
            ])
            miniBadgeView = badge
            rootView.layer?.cornerRadius = PinConstants.miniBadgeHeight / 2

            let topLeftOrigin = CGPoint(
                x: expandedFrame.minX,
                y: expandedFrame.maxY - badgeSize.height
            )
            panel.setFrame(CGRect(origin: topLeftOrigin, size: badgeSize), display: true)
            panel.invalidateShadow()
        } else {
            isCollapsed = false
            miniBadgeView?.removeFromSuperview()
            miniBadgeView = nil

            rootView.layer?.cornerRadius = isImagePin ? PinConstants.cornerRadius : PinConstants.textCornerRadius
            imageView?.isHidden = false
            textCardView?.isHidden = false

            panel.setFrame(expandedFrame, display: true)
            panel.invalidateShadow()
            refreshActionStripVisibility()
        }
    }

    // MARK: - Click-Through Lock

    func setClickThroughLocked(_ locked: Bool) {
        guard isClickThroughLocked != locked else { return }
        if locked && isAnnotating {
            commitAnnotationAndExit()
        }
        if locked {
            tearDownOCR()
        }
        isClickThroughLocked = locked
        panel.ignoresMouseEvents = locked
        lockBadgeView.isHidden = !locked
        updateBorderStyle()
        refreshActionStripVisibility()
        showHUD(locked ? "已锁定鼠标穿透" : "已解除穿透锁定")
        onStateChanged()
    }

    // MARK: - Keyboard Handling

    private func handleEscape() -> Bool {
        if isAnnotating {
            if annotationSession?.deselectOrStepBack() == true {
                return true
            }
            commitAnnotationAndExit()
            return true
        }
        if ocrPopover?.isShown == true || hasActiveOCRResults {
            tearDownOCR()
            return true
        }
        close(pushToClosedStack: true)
        return true
    }

    private func handleKeyEquivalent(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard flags.contains(.command) else { return false }
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""

        if flags == .command {
            switch key {
            case "c":
                if isAnnotating { return false }
                copyPrimaryContent()
                return true
            case "e":
                if isImagePin && !isClickThroughLocked {
                    toggleAnnotationMode()
                    return true
                }
            case "s":
                if isImagePin {
                    saveImageAsPNG()
                    return true
                }
            case "l":
                setClickThroughLocked(!isClickThroughLocked)
                return true
            case "0":
                resetZoomToOneToOne()
                return true
            default:
                break
            }
        }
        return false
    }

    // MARK: - Actions

    private func copyPrimaryContent() {
        if isImagePin {
            guard let img = currentCompositeImage() else { return }
            PasteboardService.shared.copyCGImageToClipboard(
                img,
                dpiScale: dpiScale,
                alsoAutoSaveIfEnabled: false
            )
            showHUD("已复制图片")
        } else {
            let textToCopy = textCardView?.selectedText ?? textContent
            PasteboardService.shared.copyTextToClipboard(textToCopy, recordInHistory: false)
            showHUD(textCardView?.selectedText != nil ? "已复制选中文字" : "已复制文字")
        }
    }

    private func saveImageAsPNG() {
        guard isImagePin, let cgImage = currentCompositeImage() else { return }
        if isAnnotating, let session = annotationSession {
            document = session.document
        }
        let savePanel = NSSavePanel()
        savePanel.allowedContentTypes = [.png]
        savePanel.canCreateDirectories = true
        savePanel.nameFieldStringValue = PinUtilities.defaultPNGFileName()
        savePanel.title = "另存为 PNG"
        savePanel.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 2)
        if savePanel.runModal() == .OK, let url = savePanel.url {
            if let data = PinUtilities.pngData(from: cgImage, dpiScale: dpiScale) {
                do {
                    try data.write(to: url, options: .atomic)
                    showHUD("已保存 PNG")
                } catch {
                    showHUD("保存失败")
                }
            } else {
                showHUD("导出失败")
            }
        }
    }

    // MARK: - Secondary Vector Annotation

    private func rebuildRenderedImage() {
        guard let baseImage else { return }
        if document.isEmpty {
            renderedImage = baseImage
            return
        }
        let tempSession = AnnotationSessionController(
            baseImage: baseImage,
            dpiScale: dpiScale,
            document: document,
            showCaptureActions: false
        )
        renderedImage = tempSession.renderCompositeCGImage()
    }

    private func currentCompositeImage() -> CGImage? {
        if isAnnotating, let session = annotationSession {
            return session.renderCompositeCGImage()
        }
        return renderedImage ?? baseImage
    }

    func toggleAnnotationMode() {
        guard isImagePin, !isClickThroughLocked else { return }
        if isAnnotating {
            commitAnnotationAndExit()
        } else {
            enterAnnotationMode()
        }
    }

    private func enterAnnotationMode() {
        guard isImagePin, let baseImage, !isAnnotating else { return }
        if isCollapsed {
            toggleCollapse()
        }
        tearDownOCR()

        isAnnotating = true
        preAnnotationDocument = document

        let callbacks = AnnotationToolbarActionCallbacks(
            onFinishCopy: { [weak self] in
                self?.commitAnnotationAndExit(copyResult: false)
            },
            onPinToScreen: nil,
            onSaveToFile: { [weak self] in
                self?.saveImageAsPNG()
            },
            onTriggerOCR: { [weak self] in
                guard let self else { return }
                self.commitAnnotationAndExit()
                self.triggerOCR()
            },
            onTriggerLongShot: nil,
            onCancel: { [weak self] in
                self?.cancelAnnotationAndExit()
            }
        )

        let session = AnnotationSessionController(
            baseImage: baseImage,
            dpiScale: dpiScale,
            document: document,
            showCaptureActions: false,
            callbacks: callbacks
        )
        annotationSession = session

        imageView?.isHidden = true
        let canvas = session.canvasView
        canvas.translatesAutoresizingMaskIntoConstraints = false
        canvas.wantsLayer = true
        canvas.layer?.cornerRadius = PinConstants.cornerRadius
        canvas.layer?.masksToBounds = true
        rootView.addSubview(canvas, positioned: .below, relativeTo: lockBadgeView)
        NSLayoutConstraint.activate([
            canvas.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            canvas.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
            canvas.topAnchor.constraint(equalTo: rootView.topAnchor),
            canvas.bottomAnchor.constraint(equalTo: rootView.bottomAnchor)
        ])

        let companion = PinToolbarPanel(toolbarView: session.toolbarView)
        companion.onEscape = { [weak self] in
            self?.handleEscape() ?? false
        }
        toolbarPanel = companion
        panel.makeKeyAndOrderFront(nil)
        companion.attach(to: panel)

        updateBorderStyle()
        refreshActionStripVisibility()
    }

    private func commitAnnotationAndExit(copyResult: Bool = false, showFeedback: Bool = true) {
        guard isAnnotating else { return }
        if let session = annotationSession {
            document = session.document
            renderedImage = session.renderCompositeCGImage()
        }
        preAnnotationDocument = nil
        tearDownAnnotationPanels()
        isAnnotating = false

        if let renderedImage {
            imageView?.updateImage(renderedImage, zoomScale: zoomScale)
        }
        imageView?.isHidden = false
        updateBorderStyle()
        refreshActionStripVisibility()

        if copyResult, let renderedImage {
            PasteboardService.shared.copyCGImageToClipboard(
                renderedImage,
                dpiScale: dpiScale,
                alsoAutoSaveIfEnabled: false
            )
            if showFeedback { showHUD("已保存标注并复制") }
        } else if showFeedback {
            showHUD("已保存标注")
        }
    }

    private func cancelAnnotationAndExit() {
        guard isAnnotating else { return }
        if let preAnnotationDocument {
            document = preAnnotationDocument
        }
        preAnnotationDocument = nil
        tearDownAnnotationPanels()
        isAnnotating = false
        rebuildRenderedImage()
        if let renderedImage {
            imageView?.updateImage(renderedImage, zoomScale: zoomScale)
        }
        imageView?.isHidden = false
        updateBorderStyle()
        refreshActionStripVisibility()
    }

    private func tearDownAnnotationPanels() {
        if let toolbarPanel {
            toolbarPanel.detach(from: panel)
            toolbarPanel.close()
            self.toolbarPanel = nil
        }
        if let session = annotationSession {
            session.canvasView.removeFromSuperview()
            annotationSession = nil
        }
    }

    // MARK: - Live OCR & QR

    func triggerOCR() {
        guard isImagePin, !isClickThroughLocked, let cgImage = currentCompositeImage() else { return }
        if isCollapsed {
            toggleCollapse()
        }
        if isAnnotating {
            commitAnnotationAndExit()
        }
        tearDownOCR()

        let token = UUID()
        ocrRequestToken = token
        showHUD("正在识别文字与二维码…")

        VisionService.analyzeImageAsync(cgImage) { [weak self] result in
            DispatchQueue.main.async {
                guard let self, self.ocrRequestToken == token, self.panel.isVisible else { return }
                self.presentOCRResult(result)
            }
        }
    }

    private func presentOCRResult(_ result: OCRAnalysisResult) {
        hasActiveOCRResults = !result.blocks.isEmpty || !result.qrPayloads.isEmpty
        imageView?.setOCRBlocks(result.blocks)

        let vc = PinOCRPopoverViewController(
            result: result,
            onCopyText: { [weak self] text in
                PasteboardService.shared.copyTextToClipboard(text, recordInHistory: false)
                self?.showHUD("已复制内容")
            },
            onClearHighlights: { [weak self] in
                self?.tearDownOCR()
            },
            onClose: { [weak self] in
                self?.ocrPopover?.performClose(nil)
            }
        )
        let popover = NSPopover()
        popover.behavior = .applicationDefined
        popover.delegate = self
        popover.contentViewController = vc
        ocrPopover = popover
        popover.show(relativeTo: rootView.bounds, of: rootView, preferredEdge: .maxX)

        if result.blocks.isEmpty && result.qrPayloads.isEmpty {
            showHUD("未检测到文字或二维码")
        } else {
            showHUD("识别完成：点击高亮框可复制")
        }
    }

    func popoverDidClose(_ notification: Notification) {
        if let closed = notification.object as? NSPopover, closed === ocrPopover {
            ocrPopover = nil
            // Keep highlights visible until user clicks "清除高亮", presses ESC, or starts annotation?
            // Spec says "zero ML objects linger after closing the popover", so clear lightweight result overlay too.
            imageView?.clearOCRBlocks()
            hasActiveOCRResults = false
        }
    }

    private func tearDownOCR() {
        ocrRequestToken = UUID()
        if let popover = ocrPopover {
            popover.delegate = nil
            popover.close()
            ocrPopover = nil
        }
        imageView?.clearOCRBlocks()
        hasActiveOCRResults = false
    }

    // MARK: - Context Menu

    private func presentContextMenu(for event: NSEvent) {
        let menu = NSMenu(title: "贴图操作")
        menu.autoenablesItems = false

        if isImagePin {
            addMenuItem(to: menu, title: "复制图片", key: "c", symbol: "doc.on.doc") { [weak self] in
                self?.copyPrimaryContent()
            }
            addMenuItem(to: menu, title: "标注 / 二次编辑", key: "e", symbol: "pencil.tip.crop.circle") { [weak self] in
                self?.toggleAnnotationMode()
            }
            addMenuItem(to: menu, title: "识别文字 / 二维码", key: "", symbol: "text.viewfinder") { [weak self] in
                self?.triggerOCR()
            }
            addMenuItem(to: menu, title: "另存为 PNG…", key: "s", symbol: "square.and.arrow.down") { [weak self] in
                self?.saveImageAsPNG()
            }
            menu.addItem(.separator())
        } else {
            addMenuItem(to: menu, title: "复制文字", key: "c", symbol: "doc.on.doc") { [weak self] in
                self?.copyPrimaryContent()
            }
            menu.addItem(.separator())
        }

        // Opacity submenu with presets + slider
        let opacityParent = NSMenuItem(title: "透明度 (\(PinUtilities.formatPercentage(opacity)))", action: nil, keyEquivalent: "")
        opacityParent.image = NSImage(systemSymbolName: "circle.lefthalf.filled", accessibilityDescription: nil)
        let opacitySubmenu = NSMenu(title: "透明度")
        for preset in [1.0, 0.75, 0.50, 0.25] as [CGFloat] {
            let item = NSMenuItem(
                title: "\(Int(preset * 100))%",
                action: #selector(handleMenuAction(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = MenuClosureBox { [weak self] in
                self?.setOpacity(preset, showFeedback: true)
            }
            item.state = abs(opacity - preset) < 0.03 ? .on : .off
            opacitySubmenu.addItem(item)
        }
        opacitySubmenu.addItem(.separator())
        opacitySubmenu.addItem(makeOpacitySliderMenuItem())
        opacityParent.submenu = opacitySubmenu
        menu.addItem(opacityParent)

        addMenuItem(to: menu, title: "恢复 1:1 (100%)", key: "0", symbol: "arrow.up.left.and.arrow.down.right") { [weak self] in
            self?.resetZoomToOneToOne()
        }
        addMenuItem(
            to: menu,
            title: isClickThroughLocked ? "解除鼠标穿透锁定" : "鼠标穿透锁定",
            key: "l",
            symbol: isClickThroughLocked ? "lock.open" : "lock"
        ) { [weak self] in
            guard let self else { return }
            self.setClickThroughLocked(!self.isClickThroughLocked)
        }
        addMenuItem(
            to: menu,
            title: isCollapsed ? "展开贴图" : "折叠贴图",
            key: "",
            symbol: isCollapsed ? "arrow.up.left.and.arrow.down.right" : "arrow.down.right.and.arrow.up.left"
        ) { [weak self] in
            self?.toggleCollapse()
        }
        addMenuItem(to: menu, title: "隐藏全部贴图", key: "", symbol: "eye.slash") { [weak self] in
            self?.onToggleAllVisibility()
        }
        menu.addItem(.separator())
        addMenuItem(to: menu, title: "关闭贴图 (ESC)", key: "", symbol: "xmark") { [weak self] in
            self?.close(pushToClosedStack: true)
        }

        NSMenu.popUpContextMenu(menu, with: event, for: rootView)
    }

    private func makeOpacitySliderMenuItem() -> NSMenuItem {
        let item = NSMenuItem()
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 164, height: 28))
        let slider = NSSlider(
            value: Double(opacity),
            minValue: Double(PinConstants.minOpacity),
            maxValue: Double(PinConstants.maxOpacity),
            target: self,
            action: #selector(handleOpacitySliderChanged(_:))
        )
        slider.isContinuous = true
        slider.frame = NSRect(x: 12, y: 4, width: 140, height: 20)
        container.addSubview(slider)
        item.view = container
        return item
    }

    @objc private func handleOpacitySliderChanged(_ sender: NSSlider) {
        setOpacity(CGFloat(sender.doubleValue), showFeedback: true)
    }

    private func addMenuItem(
        to menu: NSMenu,
        title: String,
        key: String,
        symbol: String,
        action: @escaping () -> Void
    ) {
        let item = NSMenuItem(title: title, action: #selector(handleMenuAction(_:)), keyEquivalent: key)
        item.target = self
        item.keyEquivalentModifierMask = key.isEmpty ? [] : [.command]
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
        item.representedObject = MenuClosureBox(action)
        menu.addItem(item)
    }

    @objc private func handleMenuAction(_ sender: NSMenuItem) {
        (sender.representedObject as? MenuClosureBox)?.action()
    }
}

private final class MenuClosureBox: NSObject {
    let action: () -> Void
    init(_ action: @escaping () -> Void) {
        self.action = action
    }
}
