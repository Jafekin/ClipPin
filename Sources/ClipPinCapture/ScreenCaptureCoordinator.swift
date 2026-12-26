import AppKit
import CoreGraphics
import Foundation
import ClipPinCore
import ClipPinAnnotation

public final class ScreenCaptureCoordinator: NSObject, CaptureOverlayDelegate {
    public static let shared = ScreenCaptureCoordinator()

    public var onRequestCreatePin: ((CapturedPinPayload) -> Void)?

    public private(set) var isCapturing: Bool = false

    private var mode: CaptureMode = .edit
    private var panels: [CaptureOverlayPanel] = []
    private var activePanel: CaptureOverlayPanel?
    private var cachedWindows: [WindowSnapshot] = []
    private var annotationController: AnnotationSessionController?
    private var ocrPopover = OCRResultPopoverController()
    private var longShotController = LongShotController()

    private var localKeyMonitor: Any?
    private var localMouseMonitor: Any?
    private var isShiftHeld = false
    private var otherKeyDuringShift = false
    private var isSpaceHeld = false
    private var isSavePanelOpen = false

    private override init() {
        super.init()
    }

    public func startCapture(immediateCopy: Bool) {
        if longShotController.isActive {
            longShotController.stopAndCleanup()
        }
        if isCapturing {
            cancelCapture()
            return
        }
        guard ScreenSnapshotService.checkOrRequestPermission() else {
            return
        }

        mode = immediateCopy ? .immediateCopy : .edit
        isCapturing = true
        cachedWindows = ScreenSnapshotService.captureVisibleWindows()

        ScreenSnapshotService.captureAllDisplays { [weak self] snapshots in
            guard let self else { return }
            guard self.isCapturing else { return }
            guard !snapshots.isEmpty else {
                ToastHUD.show(message: "无法获取屏幕画面")
                self.cancelCapture()
                return
            }
            self.presentOverlays(for: snapshots)
        }
    }

    public func cancelCapture() {
        teardownSession()
    }

    private func presentOverlays(for snapshots: [DisplayCaptureSnapshot]) {
        NSApp.activate(ignoringOtherApps: true)
        panels.removeAll()

        let mouseLoc = NSEvent.mouseLocation
        for snap in snapshots {
            let panel = CaptureOverlayPanel(snapshot: snap, mode: mode, delegate: self)
            panel.overlayView.setWindowSnapshots(cachedWindows)
            panel.orderFrontRegardless()
            panels.append(panel)
            if snap.frame.contains(mouseLoc) {
                activePanel = panel
            }
        }
        if activePanel == nil {
            activePanel = panels.first
        }
        activePanel?.makeKeyAndOrderFront(nil)

        // Seed initial hover highlight + magnifier at current mouse position.
        if let active = activePanel {
            let local = CGPoint(x: mouseLoc.x - active.snapshot.frame.origin.x, y: mouseLoc.y - active.snapshot.frame.origin.y)
            active.overlayView.seedHover(atLocalPoint: local)
        }

        installEventMonitors()
    }

    private func installEventMonitors() {
        removeEventMonitors()
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged]) { [weak self] event in
            guard let self, self.isCapturing else { return event }
            return self.handleLocalEvent(event)
        }
        localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown]) { [weak self] event in
            guard let self, self.isCapturing, !self.isSavePanelOpen, !self.ocrPopover.isVisible else { return event }
            if event.clickCount == 2,
               let annot = self.annotationController,
               let panel = self.activePanel,
               event.window === panel,
               !self.isEditingTextInAnnotation(),
               !self.isSpaceHeld,
               annot.activeTool == .select,
               !annot.hasSelectedItem,
               panel.overlayView.isPointInSelection(event.locationInWindow),
               !panel.overlayView.isPointInToolbar(event.locationInWindow) {
                self.finishCopyCurrentSelection()
                return nil
            }
            return event
        }
    }

    private func removeEventMonitors() {
        if let monitor = localKeyMonitor {
            NSEvent.removeMonitor(monitor)
            localKeyMonitor = nil
        }
        if let monitor = localMouseMonitor {
            NSEvent.removeMonitor(monitor)
            localMouseMonitor = nil
        }
    }

    private func isEditingTextInAnnotation() -> Bool {
        if let responder = activePanel?.firstResponder as? NSTextView, responder.isEditable {
            return true
        }
        return false
    }

    private func handleLocalEvent(_ event: NSEvent) -> NSEvent? {
        if isSavePanelOpen {
            return event
        }
        if ocrPopover.isVisible {
            if event.type == .keyDown && event.keyCode == 53 {
                ocrPopover.close()
                return nil
            }
            return event
        }

        if event.type == .flagsChanged {
            let shiftNow = event.modifierFlags.contains(.shift)
            if shiftNow && !isShiftHeld {
                isShiftHeld = true
                otherKeyDuringShift = false
                if annotationController == nil {
                    toggleColorFormatLive()
                }
            } else if !shiftNow && isShiftHeld {
                isShiftHeld = false
                if annotationController != nil && !otherKeyDuringShift {
                    toggleColorFormatLive()
                }
            }
            return event
        }

        if isShiftHeld && event.type == .keyDown {
            otherKeyDuringShift = true
        }

        let keyCode = event.keyCode
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

        if event.type == .keyUp {
            if keyCode == 49 { // Space
                isSpaceHeld = false
                activePanel?.overlayView.isSpaceHeld = false
                return isEditingTextInAnnotation() ? event : nil
            }
            return event
        }

        guard event.type == .keyDown else { return event }

        // Always let ESC step back gracefully even during text editing.
        if keyCode == 53 { // ESC
            handleEscape()
            return nil
        }

        // If user is typing inside an annotation text box, let normal text keys pass through.
        if isEditingTextInAnnotation() {
            return event
        }

        // Space hold to pan selection rect cleanly.
        if keyCode == 49 && annotationController != nil {
            if !event.isARepeat {
                isSpaceHeld = true
                activePanel?.overlayView.isSpaceHeld = true
            }
            return nil
        }

        // Undo / Redo shortcuts forwarding to annotation controller.
        if flags.contains(.command), keyCode == 6 { // Z
            if flags.contains(.shift) {
                annotationController?.redo()
            } else {
                annotationController?.undo()
            }
            return nil
        }

        // Cmd+T: Convert selection (with vector AnnotationDocument!) into a floating Pin.
        if flags == .command && keyCode == 17 { // T
            if annotationController != nil {
                pinCurrentSelection()
                return nil
            }
        }

        // Cmd+S: Save composite PNG via NSSavePanel.
        if flags == .command && keyCode == 1 { // S
            if annotationController != nil {
                saveCurrentSelection()
                return nil
            }
        }

        // C (no command): copy hovered color string and exit capture!
        if flags.isEmpty && keyCode == 8 && annotationController == nil {
            copyCursorColorAndExit()
            return nil
        }

        // Enter / Return / Numpad Enter: finish & copy composite @2x image.
        if (keyCode == 36 || keyCode == 76) && annotationController != nil {
            finishCopyCurrentSelection()
            return nil
        }

        // Arrow keys: nudge selection rect by 1px (Shift for 10px).
        if annotationController != nil {
            let step: CGFloat = flags.contains(.shift) ? 10 : 1
            switch keyCode {
            case 123: activePanel?.overlayView.nudgeSelection(dxPixels: -step, dyPixels: 0); return nil // Left
            case 124: activePanel?.overlayView.nudgeSelection(dxPixels: step, dyPixels: 0); return nil  // Right
            case 125: activePanel?.overlayView.nudgeSelection(dxPixels: 0, dyPixels: -step); return nil // Down
            case 126: activePanel?.overlayView.nudgeSelection(dxPixels: 0, dyPixels: step); return nil  // Up
            default: break
            }
        }

        return event
    }

    private func toggleColorFormatLive() {
        let newValue = !AppSettings.shared.colorFormatIsRGB
        AppSettings.shared.colorFormatIsRGB = newValue
        activePanel?.overlayView.refreshMagnifier(useRGBFormat: newValue)
    }

    private func copyCursorColorAndExit() {
        guard let panel = activePanel else {
            cancelCapture()
            return
        }
        let color = panel.overlayView.currentSampledColor
        let text = color.formatted(asRGB: AppSettings.shared.colorFormatIsRGB)
        let localPt = panel.overlayView.currentCursorLocalPoint
        let globalPt = CGPoint(x: localPt.x + panel.snapshot.frame.origin.x, y: localPt.y + panel.snapshot.frame.origin.y)

        PasteboardService.shared.copyTextToClipboard(text, recordInHistory: true)
        teardownSession()
        ToastHUD.show(message: "已复制 \(text)", near: globalPt)
    }

    private func handleEscape() {
        if ocrPopover.isVisible {
            ocrPopover.close()
            return
        }
        if let annot = annotationController {
            if annot.deselectOrStepBack() {
                return
            }
            // Clear selection back to hover-select stage.
            annotationController = nil
            activePanel?.overlayView.clearSelectionBackToHover()
            return
        }
        cancelCapture()
    }

    // MARK: - CaptureOverlayDelegate

    func overlayDidHoverWindow(_ windowRect: CGRect?, on panel: CaptureOverlayPanel, atLocalPoint point: CGPoint) {
        switchActivePanel(to: panel)
    }

    func overlayDidMoveCursor(toLocalPoint point: CGPoint, on panel: CaptureOverlayPanel) {
        if activePanel !== panel && annotationController == nil {
            switchActivePanel(to: panel)
        }
    }

    func overlayDidStartNewSelection(on panel: CaptureOverlayPanel) {
        switchActivePanel(to: panel)
    }

    func overlayDidCompleteSelection(_ localRect: CGRect, on panel: CaptureOverlayPanel) {
        switchActivePanel(to: panel)
        guard let crop = CaptureImageHelper.crop(image: panel.snapshot.image, localRect: localRect, screenFrame: panel.snapshot.frame) else {
            panel.overlayView.clearSelectionBackToHover()
            return
        }

        if mode == .immediateCopy {
            let scale = panel.snapshot.scaleFactor
            let globalCenter = CGPoint(
                x: localRect.midX + panel.snapshot.frame.origin.x,
                y: localRect.midY + panel.snapshot.frame.origin.y
            )
            PasteboardService.shared.copyCGImageToClipboard(crop, dpiScale: scale, alsoAutoSaveIfEnabled: true)
            teardownSession()
            ToastHUD.show(message: "已复制截图 (\(crop.width)×\(crop.height))", near: globalCenter)
            return
        }

        mountAnnotationSession(on: panel, baseImage: crop, dpiScale: panel.snapshot.scaleFactor)
    }

    func overlayDidUpdateSelectionGeometry(_ localRect: CGRect, on panel: CaptureOverlayPanel, finished: Bool) {
        guard finished, let annot = annotationController else { return }
        if let crop = CaptureImageHelper.crop(image: panel.snapshot.image, localRect: localRect, screenFrame: panel.snapshot.frame) {
            annot.updateBaseImage(crop, dpiScale: panel.snapshot.scaleFactor)
        }
    }

    func overlayDidRequestDoubleClickCopy(on panel: CaptureOverlayPanel) {
        guard annotationController != nil else { return }
        finishCopyCurrentSelection()
    }

    private func switchActivePanel(to panel: CaptureOverlayPanel) {
        guard activePanel !== panel else { return }
        activePanel?.overlayView.hideMagnifierAndHover()
        activePanel = panel
        panel.makeKeyAndOrderFront(nil)
    }

    private func mountAnnotationSession(on panel: CaptureOverlayPanel, baseImage: CGImage, dpiScale: CGFloat) {
        let callbacks = AnnotationToolbarActionCallbacks(
            onFinishCopy: { [weak self] in self?.finishCopyCurrentSelection() },
            onPinToScreen: { [weak self] in self?.pinCurrentSelection() },
            onSaveToFile: { [weak self] in self?.saveCurrentSelection() },
            onTriggerOCR: { [weak self] in self?.runOCRForCurrentSelection() },
            onTriggerLongShot: { [weak self] in self?.startLongShotForCurrentSelection() },
            onCancel: { [weak self] in self?.cancelCapture() }
        )

        let controller = AnnotationSessionController(
            baseImage: baseImage,
            dpiScale: dpiScale,
            document: AnnotationDocument(),
            showCaptureActions: true,
            callbacks: callbacks
        )
        annotationController = controller
        panel.overlayView.mountAnnotation(canvasView: controller.canvasView, toolbarView: controller.toolbarView)
        panel.makeKeyAndOrderFront(nil)
    }

    private func currentCroppedBaseImage() -> (image: CGImage, scale: CGFloat, appKitRect: CGRect, screen: NSScreen)? {
        guard let panel = activePanel,
              let localRect = panel.overlayView.selectionLocalRect,
              let crop = CaptureImageHelper.crop(image: panel.snapshot.image, localRect: localRect, screenFrame: panel.snapshot.frame) else {
            return nil
        }
        let appKitRect = localRect.offsetBy(dx: panel.snapshot.frame.origin.x, dy: panel.snapshot.frame.origin.y)
        return (crop, panel.snapshot.scaleFactor, appKitRect, panel.snapshot.screen)
    }

    private func finishCopyCurrentSelection() {
        guard let info = currentCroppedBaseImage() else {
            cancelCapture()
            return
        }
        let composite = annotationController?.renderCompositeCGImage() ?? info.image
        let center = CGPoint(x: info.appKitRect.midX, y: info.appKitRect.midY)
        PasteboardService.shared.copyCGImageToClipboard(composite, dpiScale: info.scale, alsoAutoSaveIfEnabled: true)
        teardownSession()
        ToastHUD.show(message: "已复制截图 (\(composite.width)×\(composite.height))", near: center)
    }

    private func pinCurrentSelection() {
        guard let info = currentCroppedBaseImage() else {
            cancelCapture()
            return
        }
        let document = annotationController?.document ?? AnnotationDocument()
        let composite = annotationController?.renderCompositeCGImage() ?? info.image
        let payload = CapturedPinPayload(
            baseImage: info.image,
            compositeImage: composite,
            dpiScale: info.scale,
            document: document,
            screenFrame: info.appKitRect
        )
        let callback = onRequestCreatePin
        teardownSession()
        callback?(payload)
    }

    private func saveCurrentSelection() {
        guard let info = currentCroppedBaseImage() else { return }
        let composite = annotationController?.renderCompositeCGImage() ?? info.image
        isSavePanelOpen = true
        CaptureSavePanel.saveWithPanel(image: composite, dpiScale: info.scale, parentWindow: activePanel) { [weak self] saved in
            guard let self else { return }
            self.isSavePanelOpen = false
            if saved {
                self.teardownSession()
            }
        }
    }

    private func runOCRForCurrentSelection() {
        guard let info = currentCroppedBaseImage() else { return }
        let composite = annotationController?.renderCompositeCGImage() ?? info.image
        ToastHUD.show(message: "正在识别文字与二维码...", near: CGPoint(x: info.appKitRect.midX, y: info.appKitRect.maxY), duration: 0.9)
        VisionService.analyzeImageAsync(composite) { [weak self] result in
            guard let self, self.isCapturing else { return }
            self.ocrPopover.show(result: result, anchorRect: info.appKitRect, onScreen: info.screen)
        }
    }

    private func startLongShotForCurrentSelection() {
        guard let info = currentCroppedBaseImage() else { return }
        let composite = annotationController?.renderCompositeCGImage() ?? info.image
        let targetRect = info.appKitRect
        let targetScreen = info.screen
        let scale = info.scale
        let pinCallback = onRequestCreatePin

        // Tear down frozen capture overlays cleanly before starting live scrolling stitch.
        teardownSession()

        longShotController.onRequestCreatePin = pinCallback
        longShotController.start(
            screenRect: targetRect,
            initialImage: composite,
            screen: targetScreen,
            dpiScale: scale
        )
    }

    private func teardownSession() {
        guard isCapturing || !panels.isEmpty || annotationController != nil else { return }
        isCapturing = false
        isShiftHeld = false
        otherKeyDuringShift = false
        isSpaceHeld = false
        isSavePanelOpen = false

        autoreleasepool {
            removeEventMonitors()
            ocrPopover.close()
            annotationController = nil
            for panel in panels {
                panel.teardown()
            }
            panels.removeAll()
            activePanel = nil
            cachedWindows.removeAll()
        }
    }
}
