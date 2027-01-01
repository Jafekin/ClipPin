import AppKit
import Carbon.HIToolbox
import CoreGraphics
import UniformTypeIdentifiers
import ClipPinCore
import ClipPinAnnotation

enum PinContentPayload {
    case image(baseImage: CGImage, dpiScale: CGFloat, document: AnnotationDocument, storedImageRelPath: String?)
    case text(String)
}

final class PinPanelController: NSObject, NSPopoverDelegate, NSDraggingSource {
    let id = UUID()
    let panel: PinPanel

    private(set) var isImagePin: Bool
    private(set) var sourceApp: SourceAppInfo?
    private let makePasteboardService: () -> PasteboardService
    private lazy var pasteboardService = makePasteboardService()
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
    private var pinchNormalizedAnchor: CGPoint?
    private(set) var isAnimatingCollapse = false
    private var isRunningOCR = false
    private var isForwardingKeyToCanvas = false

    private let rootView = PinRootContainerView()
    private let rimOverlayView = PinRimOverlayView()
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

    private let siblingFramesProvider: (PinPanelController) -> [CGRect]
    private let onClose: (PinPanelController, Bool) -> Void
    private let onStateChanged: () -> Void
    private let onToggleAllVisibility: () -> Void

    init(
        payload: PinContentPayload,
        initialFrame: CGRect,
        initialZoom: CGFloat,
        initialOpacity: CGFloat,
        sourceApp: SourceAppInfo? = nil,
        pasteboardService: @escaping @autoclosure () -> PasteboardService = .shared,
        siblingFramesProvider: @escaping (PinPanelController) -> [CGRect] = { _ in [] },
        onClose: @escaping (PinPanelController, Bool) -> Void,
        onStateChanged: @escaping () -> Void,
        onToggleAllVisibility: @escaping () -> Void
    ) {
        // Pins saved by earlier versions can be too large to draw.
        let shrink = PinUtilities.drawableScale(for: initialFrame.size)
        var frame = initialFrame
        if shrink < 1 {
            frame.size = CGSize(
                width: (initialFrame.width * shrink).rounded(),
                height: (initialFrame.height * shrink).rounded()
            )
            frame.origin = CGPoint(
                x: (initialFrame.midX - frame.width / 2).rounded(),
                y: initialFrame.maxY - frame.height
            )
        }
        self.expandedFrame = frame
        self.zoomScale = PinUtilities.clamp(initialZoom * shrink, min: PinConstants.minZoom, max: PinConstants.maxZoom)
        self.opacity = PinUtilities.clamp(initialOpacity, min: PinConstants.minOpacity, max: PinConstants.maxOpacity)
        self.sourceApp = sourceApp?.excludingSelf()
        makePasteboardService = pasteboardService
        self.siblingFramesProvider = siblingFramesProvider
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
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        super.init()

        configurePanel()
        configureContent()
        updateBorderAndStripState()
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
        panel.onKeyDownEvent = { [weak self] event in
            self?.handleKeyDownMicroControl(event) ?? false
        }
        panel.onScrollEvent = { [weak self] event in
            self?.handleScroll(event) ?? false
        }
        panel.onMagnifyEvent = { [weak self] event in
            self?.handleMagnify(event) ?? false
        }
        panel.onSmartMagnifyEvent = { [weak self] event in
            self?.handleSmartMagnify(event) ?? false
        }
        panel.onFlagsChangedEvent = { [weak self] event in
            guard let self else { return }
            self.imageView?.handleDragModifiersChanged(event.modifierFlags)
            self.textCardView?.handleDragModifiersChanged(event.modifierFlags)
            if self.isAnnotating && !self.hasActiveTextResponder {
                self.annotationSession?.canvasView.flagsChanged(with: event)
            }
        }
        panel.onDidMoveFrame = { [weak self] in
            guard let self else { return }
            if self.isAnnotating, let toolbarPanel = self.toolbarPanel {
                toolbarPanel.reposition(relativeTo: self.panel.frame)
            }
            if !self.isCollapsed && !self.isAnimatingCollapse {
                self.expandedFrame = self.panel.frame
            }
        }

        rootView.onHoverChanged = { [weak self] inside in
            guard let self else { return }
            self.isPointerInside = inside
            self.refreshActionStripVisibility()
        }
        rootView.onAppearanceChanged = { [weak self] in
            self?.rimOverlayView.needsDisplay = true
            self?.toolbarPanel?.appearance = self?.panel.effectiveAppearance
        }
    }

    private func configureContent() {
        let baseRadius = isImagePin ? PinConstants.cornerRadius : PinConstants.textCornerRadius
        rootView.layer?.cornerRadius = baseRadius
        rootView.layer?.cornerCurve = .continuous
        rootView.layer?.masksToBounds = false

        if isImagePin {
            rebuildRenderedImage()
            let view = PinImageDisplayView(frame: rootView.bounds)
            view.autoresizingMask = [.width, .height]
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
            view.onMagnify = { [weak self] event in self?.handleMagnify(event) ?? false }
            view.onSmartMagnify = { [weak self] event in self?.handleSmartMagnify(event) ?? false }
            view.onResolveDragOrigin = { [weak self] raw, mods in
                self?.resolveDraggedOrigin(raw, modifiers: mods) ?? raw
            }
            view.onBeginCommandDragOut = { [weak self] sourceView, downEvent in
                self?.beginCommandDragOut(from: sourceView, event: downEvent)
            }
            rootView.addSubview(view)
            imageView = view
        } else {
            let view = PinTextCardView(text: textContent, zoomScale: zoomScale)
            view.frame = rootView.bounds
            view.autoresizingMask = [.width, .height]
            view.onDoubleClick = { [weak self] in self?.toggleCollapse() }
            view.onRequestContextMenu = { [weak self] event in self?.presentContextMenu(for: event) }
            view.onCopyRequested = { [weak self] in self?.copyPrimaryContent() }
            view.onDidWriteSelectionToGeneralPasteboard = { [weak self] changeCount in
                guard let self else { return }
                self.pasteboardService.registerPendingSourceApp(
                    self.sourceApp,
                    forChangeCount: changeCount
                )
            }
            view.onScroll = { [weak self] event in self?.handleScroll(event) ?? false }
            view.onMagnify = { [weak self] event in self?.handleMagnify(event) ?? false }
            view.onSmartMagnify = { [weak self] event in self?.handleSmartMagnify(event) ?? false }
            view.onKeyDown = { [weak self] event in
                if self?.handleKeyEquivalent(event) == true { return true }
                return self?.handleKeyDownMicroControl(event) ?? false
            }
            view.onEscape = { [weak self] in self?.handleEscape() ?? false }
            view.onResolveDragOrigin = { [weak self] raw, mods in
                self?.resolveDraggedOrigin(raw, modifiers: mods) ?? raw
            }
            view.onBeginCommandDragOut = { [weak self] sourceView, downEvent in
                self?.beginCommandDragOut(from: sourceView, event: downEvent)
            }
            rootView.addSubview(view)
            textCardView = view
        }

        // Dual-hairline rim + active mode accent border overlay
        rimOverlayView.cornerRadius = baseRadius
        rimOverlayView.frame = rootView.bounds
        rimOverlayView.autoresizingMask = [.width, .height]
        rootView.addSubview(rimOverlayView)

        // Hover action strip: top-right on Image Pins; bottom-right on Text Pins so the top metadata
        // strip's quick-copy button stays stationary and unoccluded at all times.
        let stripButtons = makeActionStripButtons()
        let strip = PinActionStripView(buttons: stripButtons)
        strip.translatesAutoresizingMaskIntoConstraints = false
        rootView.addSubview(strip)
        if isImagePin {
            NSLayoutConstraint.activate([
                strip.topAnchor.constraint(equalTo: rootView.topAnchor, constant: 7),
                strip.trailingAnchor.constraint(equalTo: rootView.trailingAnchor, constant: -7)
            ])
        } else {
            NSLayoutConstraint.activate([
                strip.bottomAnchor.constraint(equalTo: rootView.bottomAnchor, constant: -7),
                strip.trailingAnchor.constraint(equalTo: rootView.trailingAnchor, constant: -7)
            ])
        }
        actionStripView = strip

        // Click-through lock badge
        lockBadgeView.translatesAutoresizingMaskIntoConstraints = false
        rootView.addSubview(lockBadgeView)
        NSLayoutConstraint.activate([
            lockBadgeView.topAnchor.constraint(equalTo: rootView.topAnchor, constant: 7),
            lockBadgeView.leadingAnchor.constraint(equalTo: rootView.leadingAnchor, constant: 7)
        ])

        // HUD toast pill (use non-required priorities so collapsed 34pt pills never inherit minimum height,
        // while narrow pins clamp & truncate HUD text cleanly inside 8pt horizontal margins)
        hudView.translatesAutoresizingMaskIntoConstraints = false
        rootView.addSubview(hudView)
        let hudBottom = hudView.bottomAnchor.constraint(
            equalTo: rootView.bottomAnchor,
            constant: isImagePin ? -10 : -36
        )
        let hudLeading = hudView.leadingAnchor.constraint(
            greaterThanOrEqualTo: rootView.leadingAnchor,
            constant: 8
        )
        let hudTrailing = hudView.trailingAnchor.constraint(
            lessThanOrEqualTo: rootView.trailingAnchor,
            constant: -8
        )
        hudBottom.priority = .defaultHigh
        hudLeading.priority = .defaultHigh
        hudTrailing.priority = .defaultHigh
        NSLayoutConstraint.activate([
            hudView.centerXAnchor.constraint(equalTo: rootView.centerXAnchor),
            hudLeading,
            hudTrailing,
            hudBottom
        ])
    }

    private func makeActionStripButtons() -> [PinActionButtonSpec] {
        if isImagePin {
            return [
                PinActionButtonSpec(id: .copy, symbolName: "doc.on.doc", tooltip: "复制图片 (⌘C)", isDestructive: false) { [weak self] in
                    self?.copyPrimaryContent()
                },
                PinActionButtonSpec(id: .annotate, symbolName: "pencil.tip", tooltip: "二次标注", isDestructive: false) { [weak self] in
                    self?.toggleAnnotationMode()
                },
                PinActionButtonSpec(id: .ocr, symbolName: "text.viewfinder", tooltip: "提取文字/二维码 (OCR)", isDestructive: false) { [weak self] in
                    self?.toggleOrTriggerOCR()
                },
                PinActionButtonSpec(id: .save, symbolName: "square.and.arrow.down", tooltip: "另存为 PNG… (⌘S)", isDestructive: false) { [weak self] in
                    self?.saveImageAsPNG()
                },
                PinActionButtonSpec(id: .lock, symbolName: "lock", tooltip: "鼠标穿透锁定 (⌘L)", isDestructive: false) { [weak self] in
                    self?.setClickThroughLocked(true)
                },
                PinActionButtonSpec(id: .collapse, symbolName: "arrow.down.right.and.arrow.up.left", tooltip: "折叠为浮标 (Space / 双击)", isDestructive: false) { [weak self] in
                    self?.toggleCollapse()
                },
                PinActionButtonSpec(id: .close, symbolName: "xmark", tooltip: "关闭 (ESC)", isDestructive: true) { [weak self] in
                    self?.close(pushToClosedStack: true)
                }
            ]
        } else {
            return [
                PinActionButtonSpec(id: .lock, symbolName: "lock", tooltip: "鼠标穿透锁定 (⌘L)", isDestructive: false) { [weak self] in
                    self?.setClickThroughLocked(true)
                },
                PinActionButtonSpec(id: .collapse, symbolName: "arrow.down.right.and.arrow.up.left", tooltip: "折叠为浮标 (Space / 双击)", isDestructive: false) { [weak self] in
                    self?.toggleCollapse()
                },
                PinActionButtonSpec(id: .close, symbolName: "xmark", tooltip: "关闭 (ESC)", isDestructive: true) { [weak self] in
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
        PanelFocusReturn.returning(to: nil) {
            ocrPopover?.close()
            toolbarPanel?.orderOut(nil)
            panel.orderOut(nil)
        }
    }

    func revealFromHidden() {
        clampFramesToAvailableScreens()
        panel.orderFrontRegardless()
        panel.invalidateShadow()
        if isAnnotating {
            toolbarPanel?.attach(to: panel)
            focusAnnotationCanvasIfPossible()
        }
    }

    /// Clamps both the live `panel.frame` and saved `expandedFrame` (when collapsed into a mini pill)
    /// inside currently connected `NSScreen.screens` `visibleFrame`s so pins are never stranded off-screen
    /// after an external monitor unplugs or display resolution changes.
    func clampFramesToAvailableScreens() {
        guard !NSScreen.screens.isEmpty else { return }

        let expandedScreen = PinUtilities.bestScreen(for: expandedFrame)
        let clampedExpandedOrigin = PinUtilities.clampedOrigin(
            expandedFrame.origin,
            size: expandedFrame.size,
            within: expandedScreen.visibleFrame,
            margin: 6
        )
        expandedFrame.origin = clampedExpandedOrigin

        let currentFrame = panel.frame
        let currentScreen = PinUtilities.bestScreen(for: currentFrame)
        let clampedCurrentOrigin = PinUtilities.clampedOrigin(
            currentFrame.origin,
            size: currentFrame.size,
            within: currentScreen.visibleFrame,
            margin: 6
        )
        if clampedCurrentOrigin != currentFrame.origin {
            panel.setFrameOrigin(clampedCurrentOrigin)
        }

        if isAnnotating, let toolbarPanel {
            toolbarPanel.reposition(relativeTo: panel.frame)
        }
        panel.invalidateShadow()
    }

    func close(pushToClosedStack: Bool) {
        PanelFocusReturn.returning(to: nil) {
            if isAnnotating {
                commitAnnotationAndExit(copyResult: false, showFeedback: false)
            }
            tearDownOCR()
            tearDownAnnotationPanels()
            panel.orderOut(nil)
        }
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
                closedAt: Date(),
                sourceAppBundleID: sourceApp?.bundleID,
                sourceAppName: sourceApp?.name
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
                closedAt: Date(),
                sourceAppBundleID: sourceApp?.bundleID,
                sourceAppName: sourceApp?.name
            )
        }
    }

    private func ensureStoredImageRelPath(for cgImage: CGImage) -> String? {
        if let existing = storedImageRelPath, !existing.isEmpty {
            let url = pasteboardService.storage.baseDirectoryURL.appendingPathComponent(existing)
            if FileManager.default.fileExists(atPath: url.path) {
                return existing
            }
        }
        let relPath = pasteboardService.storage.storeImageFileForPin(
            cgImage: cgImage,
            dpiScale: dpiScale
        )
        storedImageRelPath = relPath
        return storedImageRelPath
    }

    // MARK: - Appearance & Overlays

    private func updateBorderAndStripState() {
        if isClickThroughLocked {
            rimOverlayView.rimStyle = .clickThroughLocked
        } else if isAnnotating || hasActiveOCRResults || isRunningOCR {
            rimOverlayView.rimStyle = .activeAccent
        } else {
            rimOverlayView.rimStyle = .standard
        }

        actionStripView?.setActive(isAnnotating, for: .annotate)
        actionStripView?.setActive(hasActiveOCRResults || isRunningOCR, for: .ocr)
        actionStripView?.setActive(isClickThroughLocked, for: .lock)
    }

    private func refreshActionStripVisibility(animated: Bool = true) {
        guard let strip = actionStripView else { return }
        let shouldShow = isPointerInside && !isCollapsed && !isAnimatingCollapse && !isClickThroughLocked
        if shouldShow && isImagePin {
            let shortcut = panel.shortcutSettings.localShortcut(for: .pinAnnotate)
            strip.setTooltip(shortcut.tooltip("二次标注"), for: .annotate)
        }
        let minWidth: CGFloat = isImagePin ? 182 : 102
        let minHeight: CGFloat = isImagePin ? 38 : 72
        strip.setVisible(shouldShow && panel.frame.width >= minWidth && panel.frame.height >= minHeight, animated: animated)
    }

    func setShowcaseHoverAndAnnotating(hovered: Bool, activeAnnotatingAppearance: Bool) {
        isPointerInside = hovered
        if activeAnnotatingAppearance {
            rimOverlayView.rimStyle = .activeAccent
            actionStripView?.setActive(true, for: .annotate)
        }
        refreshActionStripVisibility(animated: false)
        hudView.isHidden = true
    }

    func setShowcaseClickThroughLocked(_ locked: Bool) {
        isClickThroughLocked = locked
        lockBadgeView.isHidden = !locked
        updateBorderAndStripState()
        refreshActionStripVisibility(animated: false)
        hudView.isHidden = true
    }

    func setShowcaseOCRHighlights(
        blocks: [RecognizedTextBlock],
        hoveredBlockIndex: Int?,
        hudMessage: String
    ) {
        hasActiveOCRResults = !blocks.isEmpty
        isPointerInside = true
        imageView?.setOCRBlocks(blocks, hoveredIndex: hoveredBlockIndex)
        updateBorderAndStripState()
        refreshActionStripVisibility(animated: false)
        hudView.showImmediate(message: hudMessage)
        rootView.layoutSubtreeIfNeeded()
    }

    func setShowcaseHUDMessage(_ message: String) {
        hudView.showImmediate(message: message)
        rootView.layoutSubtreeIfNeeded()
    }

    private func showHUD(_ text: String) {
        guard !isCollapsed else { return }
        hudView.show(message: text)
    }

    // MARK: - Magnetic Snapping & Native Drag-Out

    func resolveDraggedOriginForTesting(_ proposedOrigin: CGPoint, modifiers: NSEvent.ModifierFlags) -> CGPoint {
        resolveDraggedOrigin(proposedOrigin, modifiers: modifiers)
    }

    private func resolveSiblingSnapFrames(on screen: NSScreen) -> [CGRect] {
        var frames = siblingFramesProvider(self)
        for siblingPanel in PinWindowManager.shared.activePinPanels {
            guard siblingPanel !== panel,
                  siblingPanel.isVisible,
                  siblingPanel.alphaValue > 0.01 else {
                continue
            }
            let f = siblingPanel.frame
            if screen.frame.intersects(f), !frames.contains(where: { $0.equalTo(f) }) {
                frames.append(f)
            }
        }
        return frames.filter { screen.frame.intersects($0) }
    }

    private func resolveDraggedOrigin(_ proposedOrigin: CGPoint, modifiers: NSEvent.ModifierFlags) -> CGPoint {
        // Magnetic snapping applies during expanded PinPanel window drag and is bypassed while holding Control (⌃) or Option (⌥).
        if isCollapsed || modifiers.contains(.control) || modifiers.contains(.option) {
            return CGPoint(x: proposedOrigin.x.rounded(), y: proposedOrigin.y.rounded())
        }
        let proposedRect = CGRect(origin: proposedOrigin, size: panel.frame.size)
        let screen = PinUtilities.bestScreen(for: proposedRect)
        let siblings = resolveSiblingSnapFrames(on: screen)
        return PinUtilities.snappedOrigin(
            proposedOrigin: proposedOrigin,
            movingSize: panel.frame.size,
            screenVisibleFrame: screen.visibleFrame,
            siblingFrames: siblings,
            threshold: PinConstants.snapThreshold
        )
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        .copy
    }

    private func beginCommandDragOut(from sourceView: NSView, event: NSEvent) {
        if isImagePin {
            guard let cgImage = currentCompositeImage(),
                  let exported = PinUtilities.writeDragOutTempPNG(cgImage: cgImage, dpiScale: dpiScale) else {
                return
            }

            let pasteboardItem = NSPasteboardItem()
            if let urlPlist = (exported.fileURL as NSURL).pasteboardPropertyList(forType: .fileURL) {
                pasteboardItem.setPropertyList(urlPlist, forType: .fileURL)
            } else {
                pasteboardItem.setData(exported.fileURL.dataRepresentation, forType: .fileURL)
            }
            pasteboardItem.setData(exported.pngData, forType: .png)

            let draggingItem = NSDraggingItem(pasteboardWriter: pasteboardItem)
            let previewImage = PinUtilities.makeDragPreviewImage(
                from: cgImage,
                fitting: CGSize(width: min(240, max(72, sourceView.bounds.width)), height: min(180, max(54, sourceView.bounds.height)))
            )
            let localPoint = sourceView.convert(event.locationInWindow, from: nil)
            let dragFrame = CGRect(
                x: localPoint.x - previewImage.size.width * 0.5,
                y: localPoint.y - previewImage.size.height * 0.5,
                width: previewImage.size.width,
                height: previewImage.size.height
            )
            draggingItem.setDraggingFrame(dragFrame, contents: previewImage)
            let session = sourceView.beginDraggingSession(with: [draggingItem], event: event, source: self)
            session.animatesToStartingPositionsOnCancelOrFail = true
        } else {
            let payloadText = textCardView?.selectedText ?? textContent
            guard !payloadText.isEmpty else { return }

            let draggingItem = NSDraggingItem(pasteboardWriter: payloadText as NSString)
            let previewImage = PinUtilities.makeTextDragPreviewImage(snippet: payloadText)
            let localPoint = sourceView.convert(event.locationInWindow, from: nil)
            let dragFrame = CGRect(
                x: localPoint.x - previewImage.size.width * 0.5,
                y: localPoint.y - previewImage.size.height * 0.5,
                width: previewImage.size.width,
                height: previewImage.size.height
            )
            draggingItem.setDraggingFrame(dragFrame, contents: previewImage)
            let session = sourceView.beginDraggingSession(with: [draggingItem], event: event, source: self)
            session.animatesToStartingPositionsOnCancelOrFail = true
        }
    }

    // MARK: - Trackpad Pinch-to-Zoom, Precise Scroll & Opacity

    private var basePointSize: CGSize {
        if isImagePin, let baseImage {
            return CGSize(
                width: CGFloat(baseImage.width) / max(dpiScale, 1.0),
                height: CGFloat(baseImage.height) / max(dpiScale, 1.0)
            )
        }
        let screen = PinUtilities.bestScreen(for: panel.frame)
        return PinUtilities.measureTextPinSize(for: textContent, zoomScale: 1.0, maxScreenWidth: screen.visibleFrame.width)
    }

    private func screenLocation(for event: NSEvent) -> CGPoint {
        if let eventWindow = event.window {
            return eventWindow.convertPoint(toScreen: event.locationInWindow)
        }
        return NSEvent.mouseLocation
    }

    private func handleMagnify(_ event: NSEvent) -> Bool {
        guard !isAnnotating, !isCollapsed, !isAnimatingCollapse else { return false }

        let anchorScreen = screenLocation(for: event)
        if event.phase == .began || pinchNormalizedAnchor == nil {
            let frame = panel.frame
            let relX = PinUtilities.clamp((anchorScreen.x - frame.minX) / max(frame.width, 1), min: 0, max: 1)
            let relY = PinUtilities.clamp((anchorScreen.y - frame.minY) / max(frame.height, 1), min: 0, max: 1)
            pinchNormalizedAnchor = CGPoint(x: relX, y: relY)
        }

        let factor = max(0.25, 1.0 + event.magnification)
        if abs(factor - 1.0) > 0.0005 {
            let targetZoom = PinUtilities.clamp(zoomScale * factor, min: PinConstants.minZoom, max: PinConstants.maxZoom)
            applyZoom(
                targetZoom,
                anchorScreenPoint: anchorScreen,
                fixedNormalizedAnchor: pinchNormalizedAnchor,
                showFeedback: true
            )
        }

        if event.phase == .ended || event.phase == .cancelled {
            pinchNormalizedAnchor = nil
        }
        return true
    }

    private func handleSmartMagnify(_ event: NSEvent) -> Bool {
        guard !isAnnotating, !isCollapsed, !isAnimatingCollapse else { return false }
        let target: CGFloat = abs(zoomScale - 1.0) < 0.04 ? 2.0 : 1.0
        applyZoom(target, anchorScreenPoint: screenLocation(for: event), showFeedback: true)
        return true
    }

    private func handleScroll(_ event: NSEvent) -> Bool {
        if isAnnotating || isAnimatingCollapse { return false }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

        if event.hasPreciseScrollingDeltas {
            // Magic Trackpad / Magic Mouse continuous scrolling:
            // Suppress tiny momentum tails so zoom/opacity never drifts after fingers lift.
            let rawY = event.scrollingDeltaY
            let effectiveY: CGFloat
            if !event.momentumPhase.isEmpty {
                if abs(rawY) < 1.25 { return true }
                effectiveY = rawY * 0.22
            } else {
                effectiveY = rawY
            }
            guard abs(effectiveY) >= 0.08 else { return false }

            if flags.contains(.option) {
                let opacityDelta = effectiveY * 0.0038
                setOpacity(opacity + opacityDelta, showFeedback: true)
                return true
            }

            if isCollapsed { return false }

            let factor = exp(effectiveY * 0.004)
            let targetZoom = PinUtilities.clamp(zoomScale * factor, min: PinConstants.minZoom, max: PinConstants.maxZoom)
            applyZoom(targetZoom, anchorScreenPoint: screenLocation(for: event), showFeedback: true)
            return true
        } else {
            // Discrete Mouse Wheel notched stepping:
            let wheelDelta = abs(event.scrollingDeltaY) > 0.001 ? event.scrollingDeltaY : event.deltaY
            guard abs(wheelDelta) > 0.001 else { return false }
            let direction: CGFloat = wheelDelta > 0 ? 1.0 : -1.0
            let notches = PinUtilities.clamp(abs(wheelDelta), min: 1.0, max: 3.0)

            if flags.contains(.option) {
                let step = 0.05 * direction * round(notches)
                setOpacity(opacity + step, showFeedback: true)
                return true
            }

            if isCollapsed { return false }

            let stepFactor = pow(1.08, direction * round(notches))
            let targetZoom = PinUtilities.clamp(zoomScale * stepFactor, min: PinConstants.minZoom, max: PinConstants.maxZoom)
            applyZoom(targetZoom, anchorScreenPoint: screenLocation(for: event), showFeedback: true)
            return true
        }
    }

    func applyZoom(
        _ newZoom: CGFloat,
        anchorScreenPoint: CGPoint?,
        fixedNormalizedAnchor: CGPoint? = nil,
        showFeedback: Bool
    ) {
        guard !isCollapsed, !isAnimatingCollapse else { return }
        if isAnnotating && hasActiveTextResponder { return }
        var clamped = PinUtilities.clamp(newZoom, min: PinConstants.minZoom, max: PinConstants.maxZoom)
        let oldFrame = panel.frame
        let newSize: CGSize

        if isImagePin {
            let base = basePointSize
            clamped *= PinUtilities.drawableScale(for: CGSize(width: base.width * clamped, height: base.height * clamped))
            newSize = CGSize(
                width: max(PinConstants.minPinDimension, (base.width * clamped).rounded()),
                height: max(PinConstants.minPinDimension, (base.height * clamped).rounded())
            )
        } else {
            let screen = PinUtilities.bestScreen(for: oldFrame)
            newSize = PinUtilities.measureTextPinSize(
                for: textContent,
                zoomScale: clamped,
                maxScreenWidth: screen.visibleFrame.width
            )
            textCardView?.updateFontScale(clamped)
        }

        let anchor = anchorScreenPoint ?? CGPoint(x: oldFrame.midX, y: oldFrame.midY)
        let relX = fixedNormalizedAnchor?.x ?? PinUtilities.clamp((anchor.x - oldFrame.minX) / max(oldFrame.width, 1), min: 0, max: 1)
        let relY = fixedNormalizedAnchor?.y ?? PinUtilities.clamp((anchor.y - oldFrame.minY) / max(oldFrame.height, 1), min: 0, max: 1)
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
        if isAnnotating {
            annotationSession?.canvasView.needsDisplay = true
            toolbarPanel?.reposition(relativeTo: nextFrame)
        }
        rimOverlayView.needsDisplay = true
        refreshActionStripVisibility()

        if showFeedback {
            showHUD(PinUtilities.formatPercentage(clamped))
        }
    }

    func applyZoomPreset(_ preset: CGFloat) {
        if isCollapsed {
            toggleCollapse(animated: false)
        }
        applyZoom(preset, anchorScreenPoint: CGPoint(x: panel.frame.midX, y: panel.frame.midY), showFeedback: true)
    }

    func stepKeyboardZoom(by delta: CGFloat) {
        guard !isClickThroughLocked, !isAnimatingCollapse else { return }
        if isAnnotating && hasActiveTextResponder { return }
        if isCollapsed {
            toggleCollapse(animated: false)
        }
        let stepped = ((zoomScale + delta) * 100.0).rounded() / 100.0
        let target = PinUtilities.clamp(stepped, min: PinConstants.minZoom, max: PinConstants.maxZoom)
        applyZoom(target, anchorScreenPoint: CGPoint(x: panel.frame.midX, y: panel.frame.midY), showFeedback: true)
    }

    func resetZoomToOneToOne() {
        guard !isClickThroughLocked, !isAnimatingCollapse else { return }
        if isAnnotating && hasActiveTextResponder { return }
        applyZoomPreset(1.0)
    }

    var currentBaseImageForTesting: CGImage? {
        baseImage
    }

    var currentDocumentForTesting: AnnotationDocument {
        document
    }

    /// Losslessly rotates an Image Pin by 90° CW or CCW, transforming vector
    /// `AnnotationDocument` items in place without flattening and swapping `expandedFrame` dimensions
    /// around the pin's current center (clamped to `screen.visibleFrame`).
    @discardableResult
    func rotateImage90(clockwise: Bool, showFeedback: Bool = true) -> Bool {
        guard isImagePin, !isAnnotating, !isClickThroughLocked, !isAnimatingCollapse,
              let currentBase = baseImage else {
            return false
        }
        if isCollapsed {
            toggleCollapse(animated: false)
        }
        if hasActiveOCRResults || ocrPopover?.isShown == true {
            tearDownOCR()
        }

        let oldImagePointSize = CGSize(
            width: CGFloat(currentBase.width) / max(dpiScale, 1.0),
            height: CGFloat(currentBase.height) / max(dpiScale, 1.0)
        )
        guard let rotatedBase = PinUtilities.rotateCGImage90(currentBase, clockwise: clockwise) else {
            return false
        }

        baseImage = rotatedBase
        document = PinUtilities.rotateAnnotationDocument90(
            document,
            clockwise: clockwise,
            oldImagePointSize: oldImagePointSize
        )
        // Clear cached pre-rotation disk path so archiving a rotated pin persists the rotated bitmap
        storedImageRelPath = nil
        rebuildRenderedImage()

        let currentFrame = panel.frame
        let swappedSize = CGSize(
            width: max(PinConstants.minPinDimension, currentFrame.height.rounded()),
            height: max(PinConstants.minPinDimension, currentFrame.width.rounded())
        )
        let rawOrigin = CGPoint(
            x: (currentFrame.midX - swappedSize.width * 0.5).rounded(),
            y: (currentFrame.midY - swappedSize.height * 0.5).rounded()
        )
        let screen = PinUtilities.bestScreen(for: CGRect(origin: rawOrigin, size: swappedSize))
        let clampedOrigin = PinUtilities.clampedOrigin(
            rawOrigin,
            size: swappedSize,
            within: screen.visibleFrame,
            margin: 6
        )
        let nextFrame = CGRect(origin: clampedOrigin, size: swappedSize)
        expandedFrame = nextFrame
        panel.setFrame(nextFrame, display: true)
        panel.invalidateShadow()

        if let img = renderedImage ?? baseImage {
            imageView?.updateImage(img, zoomScale: zoomScale)
        }
        rimOverlayView.needsDisplay = true
        refreshActionStripVisibility(animated: false)

        if showFeedback {
            showHUD(clockwise ? "已顺时针旋转 90°" : "已逆时针旋转 90°")
        }
        onStateChanged()
        return true
    }

    func setOpacity(_ value: CGFloat, showFeedback: Bool) {
        opacity = PinUtilities.clamp(value, min: PinConstants.minOpacity, max: PinConstants.maxOpacity)
        panel.alphaValue = opacity
        if showFeedback {
            showHUD("透明度 \(PinUtilities.formatPercentage(opacity))")
        }
    }

    // MARK: - Animated Collapse / Expand

    func toggleCollapse(animated: Bool = true) {
        if isClickThroughLocked || isAnimatingCollapse { return }
        if isAnnotating {
            commitAnnotationAndExit(copyResult: false, showFeedback: false)
        }
        tearDownOCR()

        if !isCollapsed {
            expandedFrame = panel.frame
            isCollapsed = true

            textCardView?.prepareForCollapse()
            actionStripView?.setVisible(false)
            hudView.isHidden = true

            let badge: PinMiniBadgeView
            if isImagePin {
                let thumb = renderedImage.map { PinUtilities.makeThumbnail(from: $0, maxPixelSize: 48) }
                let label = baseImage.map { "\($0.width) × \($0.height)" } ?? "图片贴图"
                badge = PinMiniBadgeView(thumbnail: thumb, title: label)
            } else {
                let snippet = PinUtilities.singleLineSnippet(from: textContent, maxLength: 14)
                let isCode = PinUtilities.looksLikeCodeSnippet(textContent)
                badge = PinMiniBadgeView(thumbnail: nil, title: snippet, isCodeText: isCode)
            }
            let badgeSize = CGSize(width: badge.preferredCapsuleWidth, height: PinConstants.miniBadgeHeight)
            badge.frame = rootView.bounds
            badge.autoresizingMask = [.width, .height]
            badge.onDoubleClick = { [weak self] in self?.toggleCollapse() }
            badge.onExpandRequested = { [weak self] in self?.toggleCollapse() }
            badge.onRequestContextMenu = { [weak self] event in self?.presentContextMenu(for: event) }
            badge.onResolveDragOrigin = { [weak self] raw, mods in
                self?.resolveDraggedOrigin(raw, modifiers: mods) ?? raw
            }
            badge.onBeginCommandDragOut = { [weak self] sourceView, downEvent in
                self?.beginCommandDragOut(from: sourceView, event: downEvent)
            }
            rootView.addSubview(badge, positioned: .below, relativeTo: rimOverlayView)
            miniBadgeView = badge

            let pillRadius = PinConstants.miniBadgeHeight / 2
            rootView.layer?.cornerCurve = .circular
            rootView.layer?.cornerRadius = pillRadius
            rimOverlayView.isCapsule = true
            rimOverlayView.cornerRadius = pillRadius

            let screen = PinUtilities.bestScreen(for: expandedFrame)
            let rawTopLeft = CGPoint(
                x: expandedFrame.minX,
                y: expandedFrame.maxY - badgeSize.height
            )
            let clampedOrigin = PinUtilities.clampedOrigin(
                rawTopLeft,
                size: badgeSize,
                within: screen.visibleFrame,
                margin: 4
            )
            let targetFrame = CGRect(origin: clampedOrigin, size: badgeSize)

            let shouldAnimate = animated && !PinUtilities.shouldReduceMotion && panel.isVisible
            if shouldAnimate {
                isAnimatingCollapse = true
                badge.alphaValue = 0.0
                NSAnimationContext.runAnimationGroup({ ctx in
                    ctx.duration = 0.16
                    ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                    panel.animator().setFrame(targetFrame, display: true)
                    badge.animator().alphaValue = 1.0
                    imageView?.animator().alphaValue = 0.0
                    textCardView?.animator().alphaValue = 0.0
                }, completionHandler: { [weak self] in
                    guard let self else { return }
                    self.imageView?.isHidden = true
                    self.imageView?.alphaValue = 1.0
                    self.textCardView?.removeFromSuperview()
                    self.textCardView?.alphaValue = 1.0
                    self.isAnimatingCollapse = false
                    self.panel.setFrame(targetFrame, display: true)
                    self.panel.invalidateShadow()
                })
            } else {
                imageView?.isHidden = true
                textCardView?.removeFromSuperview()
                panel.setFrame(targetFrame, display: true)
                panel.invalidateShadow()
            }
        } else {
            isCollapsed = false
            let currentBadgeFrame = panel.frame
            let screen = PinUtilities.bestScreen(for: currentBadgeFrame)
            let rawExpandedOrigin = CGPoint(
                x: currentBadgeFrame.minX,
                y: currentBadgeFrame.maxY - expandedFrame.height
            )
            let clampedOrigin = PinUtilities.clampedOrigin(
                rawExpandedOrigin,
                size: expandedFrame.size,
                within: screen.visibleFrame,
                margin: 4
            )
            let targetFrame = CGRect(origin: clampedOrigin, size: expandedFrame.size)
            expandedFrame = targetFrame

            let restoredRadius = isImagePin ? PinConstants.cornerRadius : PinConstants.textCornerRadius
            rootView.layer?.cornerCurve = .continuous
            rootView.layer?.cornerRadius = restoredRadius
            rimOverlayView.isCapsule = false
            rimOverlayView.cornerRadius = restoredRadius

            imageView?.isHidden = false
            if let textCardView, textCardView.superview == nil {
                textCardView.setFrameOrigin(CGPoint(x: 0, y: rootView.bounds.maxY - textCardView.frame.height))
                rootView.addSubview(textCardView, positioned: .below, relativeTo: miniBadgeView ?? rimOverlayView)
            }
            textCardView?.isHidden = false

            let shouldAnimate = animated && !PinUtilities.shouldReduceMotion && panel.isVisible
            if shouldAnimate, let badge = miniBadgeView {
                isAnimatingCollapse = true
                imageView?.alphaValue = 0.0
                textCardView?.alphaValue = 0.0
                NSAnimationContext.runAnimationGroup({ ctx in
                    ctx.duration = 0.16
                    ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                    panel.animator().setFrame(targetFrame, display: true)
                    badge.animator().alphaValue = 0.0
                    imageView?.animator().alphaValue = 1.0
                    textCardView?.animator().alphaValue = 1.0
                }, completionHandler: { [weak self] in
                    guard let self else { return }
                    self.miniBadgeView?.removeFromSuperview()
                    self.miniBadgeView = nil
                    self.textCardView?.finishExpansion()
                    self.isAnimatingCollapse = false
                    self.panel.invalidateShadow()
                    self.refreshActionStripVisibility()
                })
            } else {
                miniBadgeView?.removeFromSuperview()
                miniBadgeView = nil
                panel.setFrame(targetFrame, display: true)
                textCardView?.finishExpansion()
                panel.invalidateShadow()
                refreshActionStripVisibility()
            }
        }
    }

    // MARK: - Click-Through Lock

    func setClickThroughLocked(_ locked: Bool) {
        guard isClickThroughLocked != locked else { return }
        if locked && isAnnotating {
            commitAnnotationAndExit(copyResult: false, showFeedback: false)
        }
        if locked {
            tearDownOCR()
        }
        isClickThroughLocked = locked
        panel.ignoresMouseEvents = locked
        lockBadgeView.isHidden = !locked
        updateBorderAndStripState()
        refreshActionStripVisibility()
        showHUD(locked ? "已锁定鼠标穿透" : "已解除穿透锁定")
        onStateChanged()
    }

    // MARK: - Keyboard Handling & Micro-Controls

    private var hasActiveTextResponder: Bool {
        if panel.firstResponder is NSText { return true }
        if toolbarPanel?.firstResponder is NSText { return true }
        return false
    }

    private func focusAnnotationCanvasIfPossible() {
        guard isAnnotating, let canvas = annotationSession?.canvasView else { return }
        if hasActiveTextResponder { return }
        if !panel.isKeyWindow {
            panel.makeKey()
        }
        if panel.firstResponder !== canvas {
            panel.makeFirstResponder(canvas)
        }
    }

    private func forwardKeyEquivalentToAnnotationCanvas(_ event: NSEvent) -> Bool {
        guard isAnnotating, !hasActiveTextResponder, let canvas = annotationSession?.canvasView else {
            return false
        }
        return canvas.performKeyEquivalent(with: event)
    }

    private func forwardKeyDownToAnnotationCanvas(_ event: NSEvent) -> Bool {
        guard isAnnotating, !hasActiveTextResponder, !isForwardingKeyToCanvas,
              let session = annotationSession else {
            return false
        }
        let canvas = session.canvasView
        isForwardingKeyToCanvas = true
        defer { isForwardingKeyToCanvas = false }

        if !panel.isKeyWindow {
            panel.makeKey()
        }
        if panel.firstResponder !== canvas {
            panel.makeFirstResponder(canvas)
        }

        // Fallback for unmodified `W` -> Watermark tool if canvas doesn't consume it directly
        let nonShiftMods = event.modifierFlags.intersection([.command, .control, .option])
        let chars = event.charactersIgnoringModifiers?.lowercased() ?? ""
        if nonShiftMods.isEmpty && (Int(event.keyCode) == kVK_ANSI_W || chars == "w") {
            session.activeTool = .watermark
            return true
        }

        canvas.keyDown(with: event)
        return true
    }

    private func handleEscape() -> Bool {
        if isAnnotating {
            if annotationSession?.deselectOrStepBack() == true {
                focusAnnotationCanvasIfPossible()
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
        let settings = panel.shortcutSettings
        // Text pins use a selectable, read-only text view. Keep zoom available there
        // while leaving editing shortcuts to the annotation text responder.
        if !isClickThroughLocked, (!isImagePin || !hasActiveTextResponder),
           settings.localShortcut(for: .pinOriginalSize).matches(event) {
            resetZoomToOneToOne()
            return true
        }
        if hasActiveTextResponder { return false }

        if settings.localShortcut(for: .pinRotate).matches(event) {
            return rotateImage90(clockwise: true)
        }
        if isImagePin && !isClickThroughLocked && settings.localShortcut(for: .pinAnnotate).matches(event) {
            toggleAnnotationMode()
            return true
        }

        let flags = event.modifierFlags.intersection([.command, .option, .shift, .control])
        guard flags.contains(.command) else { return false }
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        let code = Int(event.keyCode)

        // ⌥⌘0 -> Reset Opacity to 100%
        if flags == [.command, .option] && (code == kVK_ANSI_0 || key == "0") {
            setOpacity(1.0, showFeedback: true)
            return true
        }

        // ⇧⌘R -> Rotate Image Pin 90° Counter-Clockwise; ⇧⌘= (⌘+) -> Zoom In +10%
        if flags == [.command, .shift] {
            if code == kVK_ANSI_R || key == "r" {
                return rotateImage90(clockwise: false)
            }
            if (code == kVK_ANSI_Equal || code == kVK_ANSI_KeypadPlus || key == "=" || key == "+") && !isClickThroughLocked {
                stepKeyboardZoom(by: 0.10)
                return true
            }
            return false
        }

        if flags == .command {
            if code == kVK_ANSI_C || key == "c" {
                if isAnnotating {
                    commitAnnotationAndExit(copyResult: true)
                    return true
                }
                copyPrimaryContent()
                return true
            }
            if code == kVK_ANSI_S || key == "s" {
                if isImagePin {
                    saveImageAsPNG()
                    return true
                }
            }
            if code == kVK_ANSI_L || key == "l" {
                setClickThroughLocked(!isClickThroughLocked)
                return true
            }
            if (code == kVK_ANSI_Equal || code == kVK_ANSI_KeypadPlus || key == "=" || key == "+") && !isClickThroughLocked {
                stepKeyboardZoom(by: 0.10)
                return true
            }
            if (code == kVK_ANSI_Minus || code == kVK_ANSI_KeypadMinus || key == "-") && !isClickThroughLocked {
                stepKeyboardZoom(by: -0.10)
                return true
            }
        }

        return false
    }

    private func handleKeyDownMicroControl(_ event: NSEvent) -> Bool {
        if isClickThroughLocked { return false }

        if isAnnotating {
            guard !hasActiveTextResponder, let session = annotationSession else { return false }
            let nonShiftMods = event.modifierFlags.intersection([.command, .control, .option])
            let chars = event.charactersIgnoringModifiers?.lowercased() ?? ""
            if nonShiftMods.isEmpty && (Int(event.keyCode) == kVK_ANSI_W || chars == "w") {
                session.activeTool = .watermark
                focusAnnotationCanvasIfPossible()
                return true
            }
            // If panel.firstResponder somehow drifted off canvasView, restore & forward once without loop.
            if panel.firstResponder !== session.canvasView {
                return forwardKeyDownToAnnotationCanvas(event)
            }
            return false
        }

        let flags = event.modifierFlags.intersection([.command, .option, .shift, .control])
        let code = Int(event.keyCode)

        // Space toggles collapse
        if code == kVK_Space && flags.isEmpty {
            toggleCollapse(animated: true)
            return true
        }

        // Arrow keys nudge by 1pt (Shift + Arrow by 10pt)
        if flags.isEmpty || flags == .shift {
            let step: CGFloat = flags.contains(.shift) ? 10.0 : 1.0
            var dx: CGFloat = 0
            var dy: CGFloat = 0
            switch code {
            case kVK_LeftArrow:  dx = -step
            case kVK_RightArrow: dx = step
            case kVK_UpArrow:    dy = step
            case kVK_DownArrow:  dy = -step
            default:
                return false
            }
            let nextOrigin = CGPoint(
                x: (panel.frame.origin.x + dx).rounded(),
                y: (panel.frame.origin.y + dy).rounded()
            )
            panel.setFrameOrigin(nextOrigin)
            return true
        }

        return false
    }

    // MARK: - Actions

    internal func copyPrimaryContentForTesting() {
        copyPrimaryContent()
    }

    private func copyPrimaryContent() {
        if isImagePin {
            guard let img = currentCompositeImage() else { return }
            pasteboardService.copyCGImageToClipboard(
                img,
                dpiScale: dpiScale,
                alsoAutoSaveIfEnabled: false,
                sourceApp: sourceApp
            )
            showHUD("已复制图片")
        } else {
            let textToCopy = textCardView?.selectedText ?? textContent
            pasteboardService.copyTextToClipboard(textToCopy, recordInHistory: false)
            textCardView?.flashCopiedConfirmation()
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
        savePanel.isExtensionHidden = false
        savePanel.nameFieldStringValue = PinUtilities.defaultPNGFileName()
        savePanel.title = "另存为 PNG"
        savePanel.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 2)
        NSApp.activate(ignoringOtherApps: true)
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
        panel.makeKeyAndOrderFront(nil)
        if isAnnotating {
            focusAnnotationCanvasIfPossible()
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
            toggleCollapse(animated: false)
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
                self.commitAnnotationAndExit(copyResult: false, showFeedback: false)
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
        canvas.layer?.cornerCurve = .continuous
        canvas.layer?.masksToBounds = true
        rootView.addSubview(canvas, positioned: .below, relativeTo: rimOverlayView)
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
        companion.onShortcut = { [weak self] event in
            self?.handleKeyEquivalent(event) ?? false
        }
        companion.onForwardKeyEquivalentToCanvas = { [weak self] event in
            self?.forwardKeyEquivalentToAnnotationCanvas(event) ?? false
        }
        companion.onForwardKeyDownToCanvas = { [weak self] event in
            self?.forwardKeyDownToAnnotationCanvas(event) ?? false
        }
        companion.onForwardFlagsChangedToCanvas = { [weak self] event in
            guard let self, !self.hasActiveTextResponder else { return }
            self.annotationSession?.canvasView.flagsChanged(with: event)
        }
        companion.onRestoreCanvasFocus = { [weak self] in
            self?.focusAnnotationCanvasIfPossible()
        }
        toolbarPanel = companion
        panel.makeKeyAndOrderFront(nil)
        companion.attach(to: panel)
        panel.makeKey()
        panel.makeFirstResponder(canvas)

        updateBorderAndStripState()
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
        panel.invalidateShadow()
        updateBorderAndStripState()
        refreshActionStripVisibility()

        if copyResult, let renderedImage {
            pasteboardService.copyCGImageToClipboard(
                renderedImage,
                dpiScale: dpiScale,
                alsoAutoSaveIfEnabled: false,
                sourceApp: sourceApp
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
        panel.invalidateShadow()
        updateBorderAndStripState()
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

    private func toggleOrTriggerOCR() {
        if hasActiveOCRResults || ocrPopover?.isShown == true {
            tearDownOCR()
            return
        }
        triggerOCR()
    }

    func triggerOCR() {
        guard isImagePin, !isClickThroughLocked, let cgImage = currentCompositeImage() else { return }
        if isCollapsed {
            toggleCollapse(animated: false)
        }
        if isAnnotating {
            commitAnnotationAndExit(copyResult: false, showFeedback: false)
        }
        tearDownOCR()

        let token = UUID()
        ocrRequestToken = token
        isRunningOCR = true
        updateBorderAndStripState()
        showHUD("正在识别文字与二维码…")

        VisionService.analyzeImageAsync(cgImage) { [weak self] result in
            DispatchQueue.main.async {
                guard let self, self.ocrRequestToken == token, self.panel.isVisible else { return }
                self.isRunningOCR = false
                self.presentOCRResult(result)
            }
        }
    }

    private func presentOCRResult(_ result: OCRAnalysisResult) {
        hasActiveOCRResults = !result.blocks.isEmpty || !result.qrPayloads.isEmpty
        imageView?.setOCRBlocks(result.blocks)
        updateBorderAndStripState()

        let vc = OCRResultsViewController(
            result: result,
            onCopyText: { [weak self] text in
                PasteboardService.shared.copyTextToClipboard(text, recordInHistory: false)
                self?.showHUD("已复制内容")
            },
            onOpenURL: { [weak self] url in
                NSWorkspace.shared.open(url)
                self?.ocrPopover?.performClose(nil)
            },
            onSetHighlights: { [weak self] visible in
                self?.imageView?.setOCRBlocks(visible ? result.blocks : [])
            },
            onClose: { [weak self] in
                self?.ocrPopover?.performClose(nil)
            }
        )
        let popSize = vc.contentSize
        let popover = NSPopover()
        popover.behavior = .applicationDefined
        popover.contentSize = popSize
        popover.delegate = self
        popover.contentViewController = vc
        ocrPopover = popover

        let screenFrame = PinUtilities.bestScreen(for: panel.frame).visibleFrame
        let preferredEdge: NSRectEdge
        if panel.frame.maxX + popSize.width + 20 <= screenFrame.maxX {
            preferredEdge = .maxX
        } else if panel.frame.minX - popSize.width - 20 >= screenFrame.minX {
            preferredEdge = .minX
        } else if panel.frame.minY - popSize.height - 20 >= screenFrame.minY {
            preferredEdge = .minY
        } else {
            preferredEdge = .maxY
        }
        popover.show(relativeTo: rootView.bounds, of: rootView, preferredEdge: preferredEdge)

        if !result.blocks.isEmpty {
            showHUD("点击高亮文字即可复制")
        }
    }

    func popoverDidClose(_ notification: Notification) {
        if let closed = notification.object as? NSPopover, closed === ocrPopover {
            ocrPopover = nil
            imageView?.clearOCRBlocks()
            hasActiveOCRResults = false
            isRunningOCR = false
            updateBorderAndStripState()
        }
    }

    private func tearDownOCR() {
        ocrRequestToken = UUID()
        isRunningOCR = false
        if let popover = ocrPopover {
            popover.delegate = nil
            popover.close()
            ocrPopover = nil
        }
        imageView?.clearOCRBlocks()
        hasActiveOCRResults = false
        updateBorderAndStripState()
    }

    // MARK: - Rich Context Menu

    func buildContextMenu() -> NSMenu {
        let menu = NSMenu(title: "贴图操作")
        menu.autoenablesItems = false
        let symbolConfig = NSImage.SymbolConfiguration(pointSize: 13.0, weight: .regular)

        addMenuItem(
            to: menu,
            title: "复制",
            key: "c",
            modifiers: [.command],
            symbol: "doc.on.doc",
            symbolConfig: symbolConfig
        ) { [weak self] in
            self?.copyPrimaryContent()
        }

        if isImagePin {
            let annotate = panel.shortcutSettings.localShortcut(for: .pinAnnotate)
            addMenuItem(
                to: menu,
                title: "二次标注",
                key: annotate.menuKeyEquivalent,
                modifiers: annotate.nsEventModifierFlags,
                symbol: "pencil.tip",
                symbolConfig: symbolConfig,
                state: isAnnotating ? .on : .off
            ) { [weak self] in
                self?.toggleAnnotationMode()
            }
            addMenuItem(
                to: menu,
                title: "提取文字/二维码 (OCR)",
                key: "",
                modifiers: [],
                symbol: "text.viewfinder",
                symbolConfig: symbolConfig,
                state: hasActiveOCRResults ? .on : .off
            ) { [weak self] in
                self?.toggleOrTriggerOCR()
            }
            let canRotate = !isAnnotating && !isClickThroughLocked
            let rotate = panel.shortcutSettings.localShortcut(for: .pinRotate)
            addMenuItem(
                to: menu,
                title: "顺时针旋转 90°",
                key: rotate.menuKeyEquivalent,
                modifiers: rotate.nsEventModifierFlags,
                symbol: "rotate.right",
                fallbackSymbol: "arrow.clockwise",
                symbolConfig: symbolConfig,
                isEnabled: canRotate
            ) { [weak self] in
                self?.rotateImage90(clockwise: true)
            }
            addMenuItem(
                to: menu,
                title: "逆时针旋转 90°",
                key: "r",
                modifiers: [.command, .shift],
                symbol: "rotate.left",
                fallbackSymbol: "arrow.counterclockwise",
                symbolConfig: symbolConfig,
                isEnabled: canRotate
            ) { [weak self] in
                self?.rotateImage90(clockwise: false)
            }
            addMenuItem(
                to: menu,
                title: "另存为 PNG…",
                key: "s",
                modifiers: [.command],
                symbol: "square.and.arrow.down",
                symbolConfig: symbolConfig
            ) { [weak self] in
                self?.saveImageAsPNG()
            }
        }

        menu.addItem(.separator())

        // Zoom submenu with presets: 50%, 100%, 150%, 200%
        let zoomParent = NSMenuItem(
            title: "缩放 (\(PinUtilities.formatPercentage(zoomScale)))",
            action: nil,
            keyEquivalent: ""
        )
        zoomParent.image = NSImage(systemSymbolName: "plus.magnifyingglass", accessibilityDescription: "缩放")?
            .withSymbolConfiguration(symbolConfig)
        let zoomSubmenu = NSMenu(title: "缩放")
        zoomSubmenu.autoenablesItems = false
        addMenuItem(
            to: zoomSubmenu,
            title: "放大 10%",
            key: "+",
            modifiers: [.command],
            symbol: "plus.magnifyingglass",
            symbolConfig: symbolConfig
        ) { [weak self] in
            self?.stepKeyboardZoom(by: 0.10)
        }
        addMenuItem(
            to: zoomSubmenu,
            title: "缩小 10%",
            key: "-",
            modifiers: [.command],
            symbol: "minus.magnifyingglass",
            symbolConfig: symbolConfig
        ) { [weak self] in
            self?.stepKeyboardZoom(by: -0.10)
        }
        zoomSubmenu.addItem(.separator())
        let originalSize = panel.shortcutSettings.localShortcut(for: .pinOriginalSize)
        for preset in [0.50, 1.00, 1.50, 200.0 / 100.0] as [CGFloat] {
            let isDefault = abs(preset - 1.0) < 0.001
            let item = NSMenuItem(
                title: "\(Int((preset * 100).rounded()))%",
                action: #selector(handleMenuAction(_:)),
                keyEquivalent: isDefault ? originalSize.menuKeyEquivalent : ""
            )
            item.keyEquivalentModifierMask = isDefault ? originalSize.nsEventModifierFlags : []
            item.target = self
            item.state = abs(zoomScale - preset) < 0.025 ? .on : .off
            item.representedObject = MenuClosureBox { [weak self] in
                self?.applyZoomPreset(preset)
            }
            zoomSubmenu.addItem(item)
        }
        zoomParent.submenu = zoomSubmenu
        menu.addItem(zoomParent)

        // Opacity submenu with presets: 100%, 75%, 50%, 30% + continuous slider
        let opacityParent = NSMenuItem(
            title: "透明度 (\(PinUtilities.formatPercentage(opacity)))",
            action: nil,
            keyEquivalent: ""
        )
        opacityParent.image = NSImage(systemSymbolName: "circle.lefthalf.filled", accessibilityDescription: "透明度")?
            .withSymbolConfiguration(symbolConfig)
        let opacitySubmenu = NSMenu(title: "透明度")
        opacitySubmenu.autoenablesItems = false
        for preset in [1.00, 0.75, 0.50, 0.30] as [CGFloat] {
            let isFull = abs(preset - 1.0) < 0.001
            let item = NSMenuItem(
                title: "\(Int((preset * 100).rounded()))%",
                action: #selector(handleMenuAction(_:)),
                keyEquivalent: isFull ? "0" : ""
            )
            item.keyEquivalentModifierMask = isFull ? [.command, .option] : []
            item.target = self
            item.state = abs(opacity - preset) < 0.025 ? .on : .off
            item.representedObject = MenuClosureBox { [weak self] in
                self?.setOpacity(preset, showFeedback: true)
            }
            opacitySubmenu.addItem(item)
        }
        opacitySubmenu.addItem(.separator())
        opacitySubmenu.addItem(makeOpacitySliderMenuItem())
        opacityParent.submenu = opacitySubmenu
        menu.addItem(opacityParent)

        menu.addItem(.separator())

        addMenuItem(
            to: menu,
            title: isClickThroughLocked ? "解除鼠标穿透锁定" : "鼠标穿透锁定",
            key: "l",
            modifiers: [.command],
            symbol: isClickThroughLocked ? "lock.open" : "lock",
            symbolConfig: symbolConfig,
            state: isClickThroughLocked ? .on : .off
        ) { [weak self] in
            guard let self else { return }
            self.setClickThroughLocked(!self.isClickThroughLocked)
        }

        addMenuItem(
            to: menu,
            title: isCollapsed ? "展开浮标" : "折叠为浮标",
            key: " ",
            modifiers: [],
            symbol: isCollapsed ? "arrow.up.left.and.arrow.down.right" : "arrow.down.right.and.arrow.up.left",
            symbolConfig: symbolConfig
        ) { [weak self] in
            self?.toggleCollapse(animated: true)
        }

        addMenuItem(
            to: menu,
            title: "隐藏全部贴图",
            key: "",
            modifiers: [],
            symbol: "eye.slash",
            symbolConfig: symbolConfig
        ) { [weak self] in
            self?.onToggleAllVisibility()
        }

        menu.addItem(.separator())

        addMenuItem(
            to: menu,
            title: "关闭 (ESC)",
            key: "",
            modifiers: [],
            symbol: "xmark.circle",
            symbolConfig: symbolConfig
        ) { [weak self] in
            self?.close(pushToClosedStack: true)
        }

        return menu
    }

    private func presentContextMenu(for event: NSEvent) {
        let menu = buildContextMenu()
        NSMenu.popUpContextMenu(menu, with: event, for: rootView)
    }

    private func makeOpacitySliderMenuItem() -> NSMenuItem {
        let item = NSMenuItem()
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 172, height: 28))
        let slider = NSSlider(
            value: Double(opacity),
            minValue: Double(PinConstants.minOpacity),
            maxValue: Double(PinConstants.maxOpacity),
            target: self,
            action: #selector(handleOpacitySliderChanged(_:))
        )
        slider.controlSize = .small
        slider.isContinuous = true
        slider.frame = NSRect(x: 14, y: 4, width: 144, height: 20)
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
        modifiers: NSEvent.ModifierFlags,
        symbol: String,
        fallbackSymbol: String? = nil,
        symbolConfig: NSImage.SymbolConfiguration,
        state: NSControl.StateValue = .off,
        isEnabled: Bool = true,
        action: @escaping () -> Void
    ) {
        let item = NSMenuItem(title: title, action: #selector(handleMenuAction(_:)), keyEquivalent: key)
        item.target = self
        item.keyEquivalentModifierMask = key.isEmpty ? [] : modifiers
        item.state = state
        item.isEnabled = isEnabled
        let resolvedImage = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
            ?? fallbackSymbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: title) }
        item.image = resolvedImage?.withSymbolConfiguration(symbolConfig)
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
