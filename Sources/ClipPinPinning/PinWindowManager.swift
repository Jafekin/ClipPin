import AppKit
import CoreGraphics
import ClipPinCore
import ClipPinAnnotation

public final class PinWindowManager: ObservableObject {
    public static let shared = PinWindowManager()

    @Published public private(set) var activePinCount: Int = 0
    @Published public private(set) var arePinsHidden: Bool = false
    @Published public private(set) var lockedClickThroughCount: Int = 0

    public var closedPinCount: Int {
        ClipPinStorage.shared.closedPinsCount()
    }

    public var activePinPanels: [NSPanel] {
        controllers.map(\.panel)
    }

    public func visiblePinWindowSources() -> [PinWindowSource] {
        let collect = { () -> [PinWindowSource] in
            guard !self.arePinsHidden else { return [] }
            return self.controllers.compactMap { controller in
                guard controller.panel.isVisible, controller.panel.windowNumber > 0 else {
                    return nil
                }
                return PinWindowSource(
                    windowID: CGWindowID(controller.panel.windowNumber),
                    appKitFrame: controller.panel.frame,
                    sourceApp: controller.sourceApp
                )
            }
        }
        if Thread.isMainThread {
            return collect()
        }
        return DispatchQueue.main.sync(execute: collect)
    }

    private var controllers: [PinPanelController] = []
    private var cascadeIndex: Int = 0
    private var screenParametersObserver: NSObjectProtocol?

    private init() {
        screenParametersObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.rescuePinsIntoAvailableScreens()
        }
    }

    deinit {
        if let screenParametersObserver {
            NotificationCenter.default.removeObserver(screenParametersObserver)
        }
    }

    /// Rescues all active pins (including collapsed mini-badges and their saved `expandedFrame`s)
    /// back inside connected `NSScreen.screens` `visibleFrame`s when displays disconnect or reconfigure.
    public func rescuePinsIntoAvailableScreens() {
        runOnMain {
            guard !NSScreen.screens.isEmpty else { return }
            for controller in self.controllers {
                controller.clampFramesToAvailableScreens()
            }
        }
    }

    // MARK: - Public Creation API

    public func pinImage(
        baseImage: CGImage,
        dpiScale: CGFloat,
        document: AnnotationDocument = AnnotationDocument(),
        initialScreenFrame: CGRect? = nil,
        sourceApp: SourceAppInfo? = nil
    ) {
        runOnMain {
            self.createImagePin(
                baseImage: baseImage,
                dpiScale: dpiScale,
                document: document,
                storedImageRelPath: nil,
                initialScreenFrame: initialScreenFrame,
                initialOpacity: 1.0,
                explicitZoom: nil,
                sourceApp: sourceApp?.excludingSelf()
            )
        }
    }

    public func pinText(
        _ text: String,
        initialScreenPoint: CGPoint? = nil,
        sourceApp: SourceAppInfo? = nil
    ) {
        runOnMain {
            let frame = PinUtilities.initialTextPlacement(
                text: text,
                near: initialScreenPoint,
                cascadeIndex: self.cascadeIndex
            )
            self.cascadeIndex += 1
            self.attachController(
                payload: .text(text),
                frame: frame,
                zoom: 1.0,
                opacity: 1.0,
                sourceApp: sourceApp?.excludingSelf()
            )
        }
    }

    public func pinText(
        _ text: String,
        initialScreenFrame: CGRect?,
        sourceApp: SourceAppInfo? = nil
    ) {
        runOnMain {
            let frame: CGRect
            if let initialScreenFrame {
                frame = CGRect(
                    x: initialScreenFrame.origin.x,
                    y: initialScreenFrame.origin.y,
                    width: max(PinConstants.minPinDimension, initialScreenFrame.width),
                    height: max(PinConstants.minPinDimension, initialScreenFrame.height)
                )
            } else {
                frame = PinUtilities.initialTextPlacement(
                    text: text,
                    near: nil,
                    cascadeIndex: self.cascadeIndex
                )
                self.cascadeIndex += 1
            }
            self.attachController(
                payload: .text(text),
                frame: frame,
                zoom: 1.0,
                opacity: 1.0,
                sourceApp: sourceApp?.excludingSelf()
            )
        }
    }

    public func pinClipboardRecord(_ record: ClipboardItemRecord) {
        runOnMain {
            let resolvedSourceApp = record.sourceApp?.excludingSelf()
            if record.contentType == .image {
                if let cgImage = ClipPinStorage.shared.loadCGImage(for: record) {
                    let scale = CGFloat(max(1.0, record.dpiScale))
                    self.createImagePin(
                        baseImage: cgImage,
                        dpiScale: scale,
                        document: AnnotationDocument(),
                        storedImageRelPath: record.imageRelPath,
                        initialScreenFrame: nil,
                        initialOpacity: 1.0,
                        explicitZoom: nil,
                        sourceApp: resolvedSourceApp
                    )
                }
            } else if let text = record.textContent, !text.isEmpty {
                self.pinText(text, sourceApp: resolvedSourceApp)
            }
        }
    }

    public func pinFromCurrentPasteboard() {
        runOnMain {
            let result = PasteboardService.shared.readCurrentPasteboardForPin()
            if let image = result.image {
                let resolvedSourceApp = ClipPinStorage.shared.fetchSourceAppForContent(
                    image: image,
                    dpiScale: result.dpiScale
                )?.excludingSelf() ?? FrontmostAppTracker.shared.snapshotCurrentExternalApp()
                self.createImagePin(
                    baseImage: image,
                    dpiScale: result.dpiScale,
                    document: AnnotationDocument(),
                    storedImageRelPath: nil,
                    initialScreenFrame: nil,
                    initialOpacity: 1.0,
                    explicitZoom: nil,
                    sourceApp: resolvedSourceApp
                )
            } else if let text = result.text, !text.isEmpty {
                let resolvedSourceApp = ClipPinStorage.shared.fetchSourceAppForContent(
                    text: text,
                    contentType: .text
                )?.excludingSelf() ?? FrontmostAppTracker.shared.snapshotCurrentExternalApp()
                self.pinText(text, sourceApp: resolvedSourceApp)
            }
        }
    }

    // MARK: - Multi-Pin Management

    public func toggleAllPinsVisibility() {
        runOnMain {
            guard !self.controllers.isEmpty else {
                self.arePinsHidden = false
                return
            }
            self.arePinsHidden.toggle()
            for controller in self.controllers {
                if self.arePinsHidden {
                    controller.hideTemporarily()
                } else {
                    controller.revealFromHidden()
                }
            }
        }
    }

    @discardableResult
    public func restoreLastClosedPin() -> Bool {
        var restored = false
        let perform = {
            guard let record = ClipPinStorage.shared.popLastClosedPin() else {
                restored = false
                return
            }
            let rawFrame = CGRect(
                x: record.frameOriginX,
                y: record.frameOriginY,
                width: max(PinConstants.minPinDimension, record.frameWidth),
                height: max(PinConstants.minPinDimension, record.frameHeight)
            )
            let screen = PinUtilities.bestScreen(for: rawFrame)
            let clampedOrigin = PinUtilities.clampedOrigin(
                rawFrame.origin,
                size: rawFrame.size,
                within: screen.visibleFrame,
                margin: 4
            )
            let frame = CGRect(origin: clampedOrigin, size: rawFrame.size)
            let opacity = PinUtilities.clamp(CGFloat(record.opacity), min: PinConstants.minOpacity, max: PinConstants.maxOpacity)
            let zoom = PinUtilities.clamp(CGFloat(record.zoomScale), min: PinConstants.minZoom, max: PinConstants.maxZoom)

            let restoredSourceApp = record.sourceApp?.excludingSelf()
            if record.isTextPin {
                self.attachController(
                    payload: .text(record.textContent ?? ""),
                    frame: frame,
                    zoom: zoom,
                    opacity: opacity,
                    sourceApp: restoredSourceApp
                )
                restored = true
                return
            }

            guard let relPath = record.imageRelPath, !relPath.isEmpty else {
                restored = false
                return
            }
            let url = ClipPinStorage.shared.baseDirectoryURL.appendingPathComponent(relPath)
            guard let loaded = PinUtilities.loadCGImageAndDPI(from: url) else {
                restored = false
                return
            }
            let document = record.annotationJSON.flatMap { AnnotationDocument.decode(from: $0) } ?? AnnotationDocument()
            self.attachController(
                payload: .image(
                    baseImage: loaded.image,
                    dpiScale: loaded.dpiScale,
                    document: document,
                    storedImageRelPath: relPath
                ),
                frame: frame,
                zoom: zoom,
                opacity: opacity,
                sourceApp: restoredSourceApp
            )
            restored = true
        }
        if Thread.isMainThread {
            perform()
        } else {
            DispatchQueue.main.sync(execute: perform)
        }
        return restored
    }

    public func unlockAllClickThroughPins() {
        runOnMain {
            for controller in self.controllers where controller.isClickThroughLocked {
                controller.setClickThroughLocked(false)
            }
            self.recomputePublishedState()
        }
    }

    public func closeAllPins() {
        runOnMain {
            let snapshot = self.controllers
            for controller in snapshot {
                controller.close(pushToClosedStack: true)
            }
            self.arePinsHidden = false
            self.recomputePublishedState()
        }
    }

    // MARK: - Internal Helpers

    private func siblingVisibleFrames(excluding target: PinPanelController) -> [CGRect] {
        guard !arePinsHidden else { return [] }
        return controllers.compactMap { candidate in
            guard candidate !== target, candidate.panel.isVisible else { return nil }
            return candidate.panel.frame
        }
    }

    private func createImagePin(
        baseImage: CGImage,
        dpiScale: CGFloat,
        document: AnnotationDocument,
        storedImageRelPath: String?,
        initialScreenFrame: CGRect?,
        initialOpacity: CGFloat,
        explicitZoom: CGFloat?,
        sourceApp: SourceAppInfo? = nil
    ) {
        let safeScale = max(1.0, dpiScale)
        let baseSize = CGSize(
            width: CGFloat(baseImage.width) / safeScale,
            height: CGFloat(baseImage.height) / safeScale
        )
        let frame: CGRect
        let zoom: CGFloat
        if let initialScreenFrame {
            frame = CGRect(
                x: initialScreenFrame.origin.x,
                y: initialScreenFrame.origin.y,
                width: max(PinConstants.minPinDimension, initialScreenFrame.width),
                height: max(PinConstants.minPinDimension, initialScreenFrame.height)
            )
            zoom = explicitZoom ?? PinUtilities.clamp(
                frame.width / max(baseSize.width, 1),
                min: PinConstants.minZoom,
                max: PinConstants.maxZoom
            )
        } else {
            let placement = PinUtilities.initialImagePlacement(
                basePointSize: baseSize,
                cascadeIndex: cascadeIndex
            )
            cascadeIndex += 1
            frame = placement.frame
            zoom = explicitZoom ?? placement.zoomScale
        }

        attachController(
            payload: .image(
                baseImage: baseImage,
                dpiScale: safeScale,
                document: document,
                storedImageRelPath: storedImageRelPath
            ),
            frame: frame,
            zoom: zoom,
            opacity: initialOpacity,
            sourceApp: sourceApp
        )
    }

    private func attachController(
        payload: PinContentPayload,
        frame: CGRect,
        zoom: CGFloat,
        opacity: CGFloat,
        sourceApp: SourceAppInfo? = nil
    ) {
        if arePinsHidden {
            arePinsHidden = false
            for existing in controllers {
                existing.revealFromHidden()
            }
        }

        let controller = PinPanelController(
            payload: payload,
            initialFrame: frame,
            initialZoom: zoom,
            initialOpacity: opacity,
            sourceApp: sourceApp,
            siblingFramesProvider: { [weak self] requester in
                self?.siblingVisibleFrames(excluding: requester) ?? []
            },
            onClose: { [weak self] closedController, pushToClosedStack in
                self?.handlePinClosed(closedController, pushToClosedStack: pushToClosedStack)
            },
            onStateChanged: { [weak self] in
                self?.recomputePublishedState()
            },
            onToggleAllVisibility: { [weak self] in
                self?.toggleAllPinsVisibility()
            }
        )
        controllers.append(controller)
        recomputePublishedState()
        controller.show()
    }

    private func handlePinClosed(_ controller: PinPanelController, pushToClosedStack: Bool) {
        if pushToClosedStack {
            let record = controller.buildClosedPinRecord()
            ClipPinStorage.shared.pushClosedPin(record)
        }
        controllers.removeAll { $0 === controller }
        if controllers.isEmpty {
            arePinsHidden = false
        }
        recomputePublishedState()
    }

    private func recomputePublishedState() {
        activePinCount = controllers.count
        lockedClickThroughCount = controllers.filter { $0.isClickThroughLocked }.count
    }

    private func runOnMain(_ work: @escaping () -> Void) {
        if Thread.isMainThread {
            work()
        } else {
            DispatchQueue.main.async(execute: work)
        }
    }
}
