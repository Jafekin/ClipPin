import AppKit
import CoreGraphics
import ClipPinCore
import ClipPinAnnotation

public final class PinWindowManager: ObservableObject {
    public static let shared = PinWindowManager()

    @Published public private(set) var activePinCount: Int = 0
    @Published public private(set) var arePinsHidden: Bool = false
    @Published public private(set) var lockedClickThroughCount: Int = 0

    private var controllers: [PinPanelController] = []
    private var cascadeIndex: Int = 0

    private init() {}

    // MARK: - Public Creation API

    public func pinImage(
        baseImage: CGImage,
        dpiScale: CGFloat,
        document: AnnotationDocument = AnnotationDocument(),
        initialScreenFrame: CGRect? = nil
    ) {
        runOnMain {
            self.createImagePin(
                baseImage: baseImage,
                dpiScale: dpiScale,
                document: document,
                storedImageRelPath: nil,
                initialScreenFrame: initialScreenFrame,
                initialOpacity: 1.0,
                explicitZoom: nil
            )
        }
    }

    public func pinText(_ text: String, initialScreenPoint: CGPoint? = nil) {
        runOnMain {
            let trimmed = text
            let frame = PinUtilities.initialTextPlacement(
                text: trimmed,
                near: initialScreenPoint,
                cascadeIndex: self.cascadeIndex
            )
            self.cascadeIndex += 1
            self.attachController(
                payload: .text(trimmed),
                frame: frame,
                zoom: 1.0,
                opacity: 1.0
            )
        }
    }

    public func pinClipboardRecord(_ record: ClipboardItemRecord) {
        runOnMain {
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
                        explicitZoom: nil
                    )
                }
            } else if let text = record.textContent, !text.isEmpty {
                self.pinText(text)
            }
        }
    }

    public func pinFromCurrentPasteboard() {
        runOnMain {
            let result = PasteboardService.shared.readCurrentPasteboardForPin()
            if let image = result.image {
                self.createImagePin(
                    baseImage: image,
                    dpiScale: result.dpiScale,
                    document: AnnotationDocument(),
                    storedImageRelPath: nil,
                    initialScreenFrame: nil,
                    initialOpacity: 1.0,
                    explicitZoom: nil
                )
            } else if let text = result.text, !text.isEmpty {
                self.pinText(text)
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
            let frame = CGRect(
                x: record.frameOriginX,
                y: record.frameOriginY,
                width: max(PinConstants.minPinDimension, record.frameWidth),
                height: max(PinConstants.minPinDimension, record.frameHeight)
            )
            let opacity = PinUtilities.clamp(CGFloat(record.opacity), min: PinConstants.minOpacity, max: PinConstants.maxOpacity)
            let zoom = PinUtilities.clamp(CGFloat(record.zoomScale), min: PinConstants.minZoom, max: PinConstants.maxZoom)

            if record.isTextPin {
                self.attachController(
                    payload: .text(record.textContent ?? ""),
                    frame: frame,
                    zoom: zoom,
                    opacity: opacity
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
                opacity: opacity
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

    private func createImagePin(
        baseImage: CGImage,
        dpiScale: CGFloat,
        document: AnnotationDocument,
        storedImageRelPath: String?,
        initialScreenFrame: CGRect?,
        initialOpacity: CGFloat,
        explicitZoom: CGFloat?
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
            opacity: initialOpacity
        )
    }

    private func attachController(
        payload: PinContentPayload,
        frame: CGRect,
        zoom: CGFloat,
        opacity: CGFloat
    ) {
        // Ensure pins become visible again if user actively adds a new pin while hidden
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
