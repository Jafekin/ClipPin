import AppKit
import CoreGraphics
import Foundation
import ClipPinCore
import ClipPinAnnotation

public final class ScreenCaptureCoordinator: NSObject, CaptureOverlayDelegate {
    public static let shared = ScreenCaptureCoordinator()

    public var onRequestCreatePin: ((CapturedPinPayload) -> Void)?
    public var pinWindowSourcesProvider: () -> [PinWindowSource] = { [] }

    public private(set) var isCapturing: Bool = false
    public var hasActiveSession: Bool { isCapturing || longShotController.isActive }

    internal var pasteboardService: PasteboardService = .shared
    internal var frontmostAppTracker: FrontmostAppTracker = .shared

    private var mode: CaptureMode = .edit
    private var panels: [CaptureOverlayPanel] = []
    private var activePanel: CaptureOverlayPanel?
    private var cachedWindows: [WindowSnapshot] = []
    private var cachedPinWindowSources: [PinWindowSource] = []
    private var preCaptureExternalApp: SourceAppInfo?
    private var focusBeforeCapture: FocusBeforeCapture?
    private var annotationController: AnnotationSessionController?
    private var ocrPopover = OCRResultPopoverController()
    private var longShotController = LongShotController()

    private var localKeyMonitor: Any?
    private var localMouseMonitor: Any?
    private var colorPanelObserver: NSObjectProtocol?
    private var screenParamsObserver: NSObjectProtocol?
    private var isShiftHeld = false
    private var otherKeyDuringShift = false
    private var didDragDuringShift = false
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
        // Snapshot external frontmost app & visible windows BEFORE activating ClipPin's overlay.
        preCaptureExternalApp = frontmostAppTracker.snapshotCurrentExternalApp()
        cachedPinWindowSources = pinWindowSourcesProvider()
        cachedWindows = ScreenSnapshotService.listOnScreenWindows()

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

    func startCaptureForTesting(
        snapshots: [DisplayCaptureSnapshot],
        windows: [WindowSnapshot] = [],
        pinWindowSources: [PinWindowSource] = [],
        preCaptureApp: SourceAppInfo? = nil,
        immediateCopy: Bool = false
    ) {
        if isCapturing {
            cancelCapture()
        }
        mode = immediateCopy ? .immediateCopy : .edit
        isCapturing = true
        preCaptureExternalApp = preCaptureApp
        cachedPinWindowSources = pinWindowSources
        cachedWindows = windows
        presentOverlays(for: snapshots)
    }

    var activeOverlayPanelForTesting: CaptureOverlayPanel? { activePanel }
    var activeAnnotationControllerForTesting: AnnotationSessionController? { annotationController }

    @discardableResult
    func processKeyEventForTesting(_ event: NSEvent, settings: AppSettings = .shared) -> NSEvent? {
        handleLocalEvent(event, settings: settings)
    }

    private func presentOverlays(for snapshots: [DisplayCaptureSnapshot]) {
        focusBeforeCapture = FocusBeforeCapture()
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
            let local = CGPoint(
                x: mouseLoc.x - active.snapshot.frame.origin.x,
                y: mouseLoc.y - active.snapshot.frame.origin.y
            )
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

        localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]) { [weak self] event in
            guard let self, self.isCapturing else { return event }
            if self.isShiftHeld && (event.type == .leftMouseDown || event.type == .leftMouseDragged) {
                self.didDragDuringShift = true
            }
            if event.type == .leftMouseUp {
                self.elevateColorPanelIfVisible()
                // Keep canvasView first responder after toolbar button clicks unless a text field is being edited.
                if let annot = self.annotationController,
                   let panel = self.activePanel,
                   !self.isSavePanelOpen,
                   !self.ocrPopover.isVisible {
                    DispatchQueue.main.async { [weak self, weak annot, weak panel] in
                        guard let self, let annot, let panel, self.isCapturing else { return }
                        if self.activeEditableTextView(in: panel) == nil,
                           panel.isKeyWindow,
                           panel.firstResponder !== annot.canvasView {
                            panel.makeFirstResponder(annot.canvasView)
                        }
                    }
                }
            }
            guard event.type == .leftMouseDown,
                  !self.isSavePanelOpen,
                  !self.ocrPopover.isVisible else {
                return event
            }
            if event.clickCount == 2,
               let annot = self.annotationController,
               let panel = self.activePanel,
               event.window === panel,
               !self.isEditingTextInAnnotation(),
               !panel.overlayView.isMoveKeyHeld,
               annot.activeTool == .select,
               !annot.hasSelectedItem,
               panel.overlayView.isPointInSelection(event.locationInWindow),
               !panel.overlayView.isPointInToolbar(event.locationInWindow) {
                self.finishCopyCurrentSelection()
                return nil
            }
            return event
        }

        // Ensure NSColorPanel.shared ALWAYS stays above `.screenSaver` capture overlays whenever opened!
        colorPanelObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let self, self.isCapturing else { return }
            if let win = note.object as? NSColorPanel {
                let minLevel = NSWindow.Level.screenSaver.rawValue + 6
                if win.level.rawValue < minLevel {
                    win.level = NSWindow.Level(rawValue: minLevel)
                }
            }
        }

        // Safely cancel `.screenSaver` overlays if displays are plugged/unplugged or resized mid-capture
        // (while smoothly re-clamping toolbars if only Dock/MenuBar visibleFrame changed!).
        screenParamsObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.handleScreenParametersChanged()
        }
    }

    private func handleScreenParametersChanged() {
        guard isCapturing, !panels.isEmpty else { return }
        let currentScreens = NSScreen.screens
        guard currentScreens.count == panels.count else {
            cancelCapture()
            ToastHUD.show(message: "显示器已变更，已退出截图")
            return
        }
        for panel in panels {
            let pid = panel.snapshot.displayID
            guard let match = currentScreens.first(where: { CaptureGeometry.screenDisplayID(for: $0) == pid }),
                  abs(match.frame.origin.x - panel.snapshot.frame.origin.x) < 1.0,
                  abs(match.frame.origin.y - panel.snapshot.frame.origin.y) < 1.0,
                  abs(match.frame.width - panel.snapshot.frame.width) < 1.0,
                  abs(match.frame.height - panel.snapshot.frame.height) < 1.0 else {
                cancelCapture()
                ToastHUD.show(message: "显示器分辨率已变更，已退出截图")
                return
            }
        }
        // Display topology & resolution unchanged (e.g. Dock auto-hide toggled): re-clamp safe layout!
        for panel in panels {
            panel.overlayView.positionToolbarSmartly()
            panel.overlayView.needsDisplay = true
        }
    }

    private func elevateColorPanelIfVisible() {
        guard isCapturing, NSColorPanel.sharedColorPanelExists else { return }
        let colorPanel = NSColorPanel.shared
        let minLevel = NSWindow.Level.screenSaver.rawValue + 6
        if colorPanel.level.rawValue < minLevel {
            colorPanel.level = NSWindow.Level(rawValue: minLevel)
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
        if let obs = colorPanelObserver {
            NotificationCenter.default.removeObserver(obs)
            colorPanelObserver = nil
        }
        if let obs = screenParamsObserver {
            NotificationCenter.default.removeObserver(obs)
            screenParamsObserver = nil
        }
    }

    private func activeEditableTextView(in eventWindow: NSWindow? = nil) -> NSTextView? {
        if let responder = activePanel?.firstResponder as? NSTextView, responder.isEditable {
            return responder
        }
        if let responder = eventWindow?.firstResponder as? NSTextView, responder.isEditable {
            return responder
        }
        if NSColorPanel.sharedColorPanelExists,
           NSColorPanel.shared.isKeyWindow,
           let responder = NSColorPanel.shared.firstResponder as? NSTextView,
           responder.isEditable {
            return responder
        }
        return nil
    }

    private func isEditingTextInAnnotation() -> Bool {
        if let responder = activePanel?.firstResponder as? NSTextView, responder.isEditable {
            return true
        }
        return false
    }

    private func handleLocalEvent(_ event: NSEvent, settings: AppSettings = .shared) -> NSEvent? {
        let moveKey = settings.localShortcut(for: .captureMoveSelection)
        if event.type == .keyUp || event.type == .flagsChanged {
            if activePanel?.overlayView.handleSelectionMoveKey(event, combo: moveKey) == true {
                return nil
            }
        }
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
            activePanel?.overlayView.handleModifierFlagsChanged(event.modifierFlags)

            let shiftNow = event.modifierFlags.contains(.shift)
            if shiftNow && !isShiftHeld {
                isShiftHeld = true
                otherKeyDuringShift = false
                didDragDuringShift = activePanel?.overlayView.isActivelyDraggingSelection ?? false
            } else if !shiftNow && isShiftHeld {
                let cleanShiftTap = !otherKeyDuringShift &&
                    !didDragDuringShift &&
                    !(activePanel?.overlayView.isActivelyDraggingSelection ?? false)
                isShiftHeld = false
                if cleanShiftTap && annotationController == nil {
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

        guard event.type == .keyDown else { return event }

        // CRITICAL Chinese Pinyin IME safety: when composing marked text, NEVER intercept ESC, Return, Space, or numbers!
        if let activeTV = activeEditableTextView(in: event.window), activeTV.hasMarkedText() {
            return event
        }

        // ESC: close floating NSColorPanel first if key, otherwise step back or cancel capture.
        if keyCode == 53 { // ESC
            stepBackOrCancel()
            return nil
        }

        // If user is typing inside an annotation text box, watermark field, or NSColorPanel hex input, pass keys through!
        if activeEditableTextView(in: event.window) != nil {
            return event
        }

        if settings.localShortcut(for: .captureFullScreen).matches(event) {
            selectFullScreenOnActivePanel()
            return nil
        }

        // Space in idle .hover phase: confirm currently snapped hoverLocalRect (or full screen if over desktop) directly into .editing mode!
        if keyCode == 49 && flags.isEmpty && annotationController == nil &&
            !(activePanel?.overlayView.isActivelyDraggingSelection ?? false) {
            if !event.isARepeat {
                confirmHoveredWindowOnActivePanel()
            }
            return nil
        }

        if annotationController != nil, settings.localShortcut(for: .capturePin).matches(event) {
            pinCurrentSelection()
            return nil
        }

        if activePanel?.overlayView.handleSelectionMoveKey(event, combo: moveKey) == true {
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

        // Cmd+C: Finish & copy composite @2x image when in annotation mode.
        if flags == .command && keyCode == 8 { // C
            if annotationController != nil {
                finishCopyCurrentSelection()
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

        // Arrow keys:
        // 1) In hover / color-picker mode (annotationController == nil, not actively dragging):
        //    warp cursor by 1px (Shift for 10px) and immediately update window snap + MagnifierHUDView!
        // 2) In editing mode when NO annotation item is selected:
        //    nudge selection rect by 1px (Shift for 10px).
        // 3) In editing mode when an annotation item IS selected (`annot.hasSelectedItem == true`):
        //    pass Arrow keys and Z-order shortcuts (`⌘[`/`⌘]`/`⌥⌘[`/`⌥⌘]`) straight through to `annot.canvasView`!
        if annotationController == nil {
            if !(activePanel?.overlayView.isActivelyDraggingSelection ?? false),
               !flags.contains(.command),
               !flags.contains(.control),
               !flags.contains(.option) {
                let stepPx = flags.contains(.shift) ? 10 : 1
                switch keyCode {
                case 123: nudgeHoverCursor(dPxX: -stepPx, dPxYTopDown: 0); return nil // Left
                case 124: nudgeHoverCursor(dPxX: stepPx, dPxYTopDown: 0); return nil  // Right
                case 125: nudgeHoverCursor(dPxX: 0, dPxYTopDown: stepPx); return nil  // Down
                case 126: nudgeHoverCursor(dPxX: 0, dPxYTopDown: -stepPx); return nil // Up
                default: break
                }
            }
        } else if let annot = annotationController {
            if !annot.hasSelectedItem && !flags.contains(.command) && !flags.contains(.option) && !flags.contains(.control) {
                let step: CGFloat = flags.contains(.shift) ? 10 : 1
                switch keyCode {
                case 123: activePanel?.overlayView.nudgeSelection(dxPixels: -step, dyPixels: 0); return nil // Left
                case 124: activePanel?.overlayView.nudgeSelection(dxPixels: step, dyPixels: 0); return nil  // Right
                case 125: activePanel?.overlayView.nudgeSelection(dxPixels: 0, dyPixels: -step); return nil // Down
                case 126: activePanel?.overlayView.nudgeSelection(dxPixels: 0, dyPixels: step); return nil  // Up
                default: break
                }
            }

            // Ensure `annot.canvasView` holds firstResponder whenever no editable text view is active so
            // single-key tools, `↑/↓/←/→` item nudging, and `⌘[`/`⌘]`/`⌥⌘[`/`⌥⌘]` z-order shortcuts fire reliably!
            if let panel = activePanel,
               panel.isKeyWindow,
               panel.firstResponder !== annot.canvasView {
                panel.makeFirstResponder(annot.canvasView)
            }
        }

        return event
    }

    private func nudgeHoverCursor(dPxX: Int, dPxYTopDown: Int) {
        guard let panel = activePanel else { return }
        let scale = max(1.0, panel.snapshot.scaleFactor)
        let curLocal = panel.overlayView.currentCursorLocalPoint
        let imgW = max(1, panel.snapshot.image.width)
        let imgH = max(1, panel.snapshot.image.height)
        let screenH = panel.snapshot.frame.height

        let curPxX = min(max(Int(floor(curLocal.x * scale)), 0), imgW - 1)
        let curPxY = min(max(Int(floor((screenH - curLocal.y) * scale)), 0), imgH - 1)

        let rawNextPxX = curPxX + dPxX
        let rawNextPxY = curPxY + dPxYTopDown

        let candidateLocalX = (CGFloat(rawNextPxX) + 0.5) / scale
        let candidateLocalY = screenH - (CGFloat(rawNextPxY) + 0.5) / scale
        let candidateGlobal = CGPoint(
            x: panel.snapshot.frame.origin.x + candidateLocalX,
            y: panel.snapshot.frame.origin.y + candidateLocalY
        )

        let targetPanel: CaptureOverlayPanel
        let finalLocal: CGPoint
        if !panel.snapshot.frame.contains(candidateGlobal),
           let other = panels.first(where: { $0 !== panel && $0.snapshot.frame.contains(candidateGlobal) }) {
            switchActivePanel(to: other)
            targetPanel = other
            let otherScale = max(1.0, other.snapshot.scaleFactor)
            let oLocalX = candidateGlobal.x - other.snapshot.frame.origin.x
            let oLocalY = candidateGlobal.y - other.snapshot.frame.origin.y
            let oImgW = max(1, other.snapshot.image.width)
            let oImgH = max(1, other.snapshot.image.height)
            let oPxX = min(max(Int(floor(oLocalX * otherScale)), 0), oImgW - 1)
            let oPxY = min(max(Int(floor((other.snapshot.frame.height - oLocalY) * otherScale)), 0), oImgH - 1)
            finalLocal = CGPoint(
                x: (CGFloat(oPxX) + 0.5) / otherScale,
                y: other.snapshot.frame.height - (CGFloat(oPxY) + 0.5) / otherScale
            )
        } else {
            targetPanel = panel
            let clampedPxX = min(max(rawNextPxX, 0), imgW - 1)
            let clampedPxY = min(max(rawNextPxY, 0), imgH - 1)
            finalLocal = CGPoint(
                x: (CGFloat(clampedPxX) + 0.5) / scale,
                y: screenH - (CGFloat(clampedPxY) + 0.5) / scale
            )
        }

        let finalGlobalAppKit = CGPoint(
            x: targetPanel.snapshot.frame.origin.x + finalLocal.x,
            y: targetPanel.snapshot.frame.origin.y + finalLocal.y
        )
        let primaryH = CaptureGeometry.primaryDisplayHeight()
        let quartzPoint = CGPoint(x: finalGlobalAppKit.x, y: primaryH - finalGlobalAppKit.y)

        CGWarpMouseCursorPosition(quartzPoint)
        CGAssociateMouseAndMouseCursorPosition(1)
        targetPanel.overlayView.seedHover(atLocalPoint: finalLocal)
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
        let globalPt = CGPoint(
            x: localPt.x + panel.snapshot.frame.origin.x,
            y: localPt.y + panel.snapshot.frame.origin.y
        )
        let resolvedSourceApp = CaptureSourceAppResolver.resolve(
            selection: .point(appKitPoint: globalPt),
            windows: cachedWindows.map(\.asSourceCandidate),
            pinWindows: cachedPinWindowSources,
            preCaptureApp: preCaptureExternalApp
        )

        pasteboardService.copyTextToClipboard(
            text,
            recordInHistory: true,
            sourceApp: resolvedSourceApp
        )
        teardownSession()
        ToastHUD.show(message: "已复制色值 \(text)", near: globalPt)
    }

    private func selectFullScreenOnActivePanel() {
        if annotationController == nil {
            let mouseLoc = NSEvent.mouseLocation
            if let hoveredPanel = panels.first(where: { $0.snapshot.frame.contains(mouseLoc) }),
               hoveredPanel !== activePanel {
                switchActivePanel(to: hoveredPanel)
            }
        }
        guard let panel = activePanel else { return }
        let fullRect = panel.overlayView.bounds
        guard fullRect.width >= 4, fullRect.height >= 4 else { return }

        if let annot = annotationController {
            _ = panel.overlayView.selectFullScreen()
            if let crop = CaptureImageHelper.crop(
                image: panel.snapshot.image,
                localRect: fullRect,
                screenFrame: panel.snapshot.frame
            ) {
                annot.updateBaseImage(crop, dpiScale: panel.snapshot.scaleFactor)
            }
            if activeEditableTextView(in: panel) == nil {
                panel.makeFirstResponder(annot.canvasView)
            }
        } else {
            _ = panel.overlayView.selectFullScreen()
            if mode == .immediateCopy {
                mode = .edit
            }
            guard let crop = CaptureImageHelper.crop(
                image: panel.snapshot.image,
                localRect: fullRect,
                screenFrame: panel.snapshot.frame
            ) else {
                panel.overlayView.clearSelectionBackToHover()
                return
            }
            mountAnnotationSession(on: panel, baseImage: crop, dpiScale: panel.snapshot.scaleFactor)
        }
    }

    private func confirmHoveredWindowOnActivePanel() {
        let mouseLoc = NSEvent.mouseLocation
        if let hoveredPanel = panels.first(where: { $0.snapshot.frame.contains(mouseLoc) }),
           hoveredPanel !== activePanel {
            switchActivePanel(to: hoveredPanel)
            let local = CGPoint(
                x: mouseLoc.x - hoveredPanel.snapshot.frame.origin.x,
                y: mouseLoc.y - hoveredPanel.snapshot.frame.origin.y
            )
            hoveredPanel.overlayView.seedHover(atLocalPoint: local)
        }
        guard let panel = activePanel, panel.overlayView.phase == .hover else { return }
        let chosenRect = panel.overlayView.confirmCurrentHoverSelection()
        guard chosenRect.width >= 4, chosenRect.height >= 4 else {
            panel.overlayView.clearSelectionBackToHover()
            return
        }
        if mode == .immediateCopy {
            mode = .edit
        }
        guard let crop = CaptureImageHelper.crop(
            image: panel.snapshot.image,
            localRect: chosenRect,
            screenFrame: panel.snapshot.frame
        ) else {
            panel.overlayView.clearSelectionBackToHover()
            return
        }
        mountAnnotationSession(on: panel, baseImage: crop, dpiScale: panel.snapshot.scaleFactor)
    }

    private func stepBackOrCancel(from clickedPanel: CaptureOverlayPanel? = nil, atLocalPoint localPoint: CGPoint? = nil) {
        guard isCapturing, !isSavePanelOpen else { return }

        if ocrPopover.isVisible {
            ocrPopover.close()
            return
        }

        if NSColorPanel.sharedColorPanelExists, NSColorPanel.shared.isVisible, NSColorPanel.shared.isKeyWindow {
            NSColorPanel.shared.orderOut(nil)
            activePanel?.makeKeyAndOrderFront(nil)
            return
        }

        if let annot = annotationController {
            if let panel = activePanel,
               activeEditableTextView(in: panel) != nil,
               annot.activeTool == .watermark {
                panel.makeFirstResponder(annot.canvasView)
            }

            if annot.deselectOrStepBack() {
                if let panel = activePanel {
                    if activeEditableTextView(in: panel) == nil {
                        panel.makeFirstResponder(annot.canvasView)
                    }
                    panel.overlayView.refreshCursorAtLastPoint()
                }
                return
            }

            // Clear selection back to .hover window-snap mode so user can re-pick another window without restarting capture.
            annotationController = nil
            let targetPanel = clickedPanel ?? activePanel
            if let prevActive = activePanel, let targetPanel, prevActive !== targetPanel {
                prevActive.overlayView.clearSelectionBackToHover()
                prevActive.overlayView.hideMagnifierAndHover()
                activePanel = targetPanel
                targetPanel.makeKeyAndOrderFront(nil)
            } else {
                activePanel?.overlayView.clearSelectionBackToHover()
            }
            if let targetPanel {
                let hoverPoint = localPoint ?? targetPanel.overlayView.currentCursorLocalPoint
                targetPanel.overlayView.seedHover(atLocalPoint: hoverPoint)
            }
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
            let resolvedSourceApp = resolveSourceApp(
                forLocalRect: localRect,
                on: panel,
                origin: panel.overlayView.selectionOrigin
            )
            pasteboardService.copyCGImageToClipboard(
                crop,
                dpiScale: scale,
                alsoAutoSaveIfEnabled: true,
                sourceApp: resolvedSourceApp
            )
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

    func overlayDidRightClick(atLocalPoint point: CGPoint, on panel: CaptureOverlayPanel) {
        stepBackOrCancel(from: panel, atLocalPoint: point)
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

    private func currentCroppedBaseImage() -> (
        image: CGImage,
        scale: CGFloat,
        appKitRect: CGRect,
        screen: NSScreen,
        sourceApp: SourceAppInfo?
    )? {
        guard let panel = activePanel,
              let localRect = panel.overlayView.selectionLocalRect,
              let crop = CaptureImageHelper.crop(image: panel.snapshot.image, localRect: localRect, screenFrame: panel.snapshot.frame) else {
            return nil
        }
        let appKitRect = localRect.offsetBy(dx: panel.snapshot.frame.origin.x, dy: panel.snapshot.frame.origin.y)
        let resolvedSourceApp = resolveSourceApp(
            forLocalRect: localRect,
            on: panel,
            origin: panel.overlayView.selectionOrigin
        )
        return (crop, panel.snapshot.scaleFactor, appKitRect, panel.snapshot.screen, resolvedSourceApp)
    }

    private func resolveSourceApp(
        forLocalRect localRect: CGRect,
        on panel: CaptureOverlayPanel,
        origin: CaptureSelectionOrigin?
    ) -> SourceAppInfo? {
        let appKitRect = localRect.offsetBy(
            dx: panel.snapshot.frame.origin.x,
            dy: panel.snapshot.frame.origin.y
        )
        let selectionKind: CaptureSelectionKind
        switch origin {
        case let .window(windowID, ownerPID, sourceApp):
            selectionKind = .window(windowID: windowID, ownerPID: ownerPID, sourceApp: sourceApp)
        case .fullScreen:
            selectionKind = .fullScreen
        case .region, .none:
            selectionKind = .region(appKitRect: appKitRect)
        }
        return CaptureSourceAppResolver.resolve(
            selection: selectionKind,
            windows: cachedWindows.map(\.asSourceCandidate),
            pinWindows: cachedPinWindowSources,
            preCaptureApp: preCaptureExternalApp
        )
    }

    private func finishCopyCurrentSelection() {
        guard let info = currentCroppedBaseImage() else {
            cancelCapture()
            return
        }
        let composite = annotationController?.renderCompositeCGImage() ?? info.image
        let center = CGPoint(x: info.appKitRect.midX, y: info.appKitRect.midY)
        pasteboardService.copyCGImageToClipboard(
            composite,
            dpiScale: info.scale,
            alsoAutoSaveIfEnabled: true,
            sourceApp: info.sourceApp
        )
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
            screenFrame: info.appKitRect,
            sourceApp: info.sourceApp
        )
        let callback = onRequestCreatePin
        teardownSession()
        callback?(payload)
    }

    private func saveCurrentSelection() {
        guard let info = currentCroppedBaseImage() else { return }
        let composite = annotationController?.renderCompositeCGImage() ?? info.image
        isSavePanelOpen = true
        var allOverlays: [NSWindow] = panels
        if let ocrWin = ocrPopover.window, ocrWin.isVisible {
            allOverlays.append(ocrWin)
        }
        if NSColorPanel.sharedColorPanelExists, NSColorPanel.shared.isVisible {
            allOverlays.append(NSColorPanel.shared)
        }
        CaptureSavePanel.saveWithPanel(
            image: composite,
            dpiScale: info.scale,
            parentWindow: activePanel,
            overlayWindows: allOverlays
        ) { [weak self] saved in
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
        ToastHUD.show(
            message: "正在识别文字与二维码...",
            near: CGPoint(x: info.appKitRect.midX, y: info.appKitRect.maxY),
            duration: 0.9
        )
        ocrPopover.onClose = { [weak self] in
            self?.activePanel?.makeKeyAndOrderFront(nil)
        }
        VisionService.analyzeImageAsync(composite) { [weak self] result in
            guard let self, self.isCapturing else { return }
            self.ocrPopover.show(result: result, anchorRect: info.appKitRect, onScreen: info.screen)
        }
    }

    private func startLongShotForCurrentSelection() {
        guard let info = currentCroppedBaseImage() else { return }
        let document = annotationController?.committedDocument() ?? AnnotationDocument()
        let targetRect = info.appKitRect
        let targetScreen = info.screen
        let scale = info.scale
        let resolvedSourceApp = info.sourceApp
        let pinCallback = onRequestCreatePin
        let pbService = pasteboardService

        // Tear down frozen capture overlays cleanly before starting live scrolling stitch.
        // ClipPin stays active until the long shot ends, to receive its Return and ESC keys.
        teardownSession(returningFocus: false)

        longShotController.onFinished = nil
        longShotController.pasteboardService = pbService
        longShotController.onRequestCreatePin = pinCallback
        longShotController.start(
            screenRect: targetRect,
            initialImage: info.image,
            screen: targetScreen,
            dpiScale: scale,
            document: document,
            sourceApp: resolvedSourceApp
        )
        if longShotController.isActive {
            longShotController.onFinished = { [weak self] in self?.returnFocus() }
        } else {
            returnFocus()
        }
    }

    private func returnFocus() {
        focusBeforeCapture?.returnToApp()
        focusBeforeCapture = nil
    }

    private func teardownSession(returningFocus: Bool = true) {
        guard isCapturing || !panels.isEmpty || annotationController != nil else { return }
        isCapturing = false
        isShiftHeld = false
        otherKeyDuringShift = false
        didDragDuringShift = false
        isSavePanelOpen = false
        preCaptureExternalApp = nil

        autoreleasepool {
            removeEventMonitors()
            ocrPopover.onClose = nil
            ocrPopover.close()
            if NSColorPanel.sharedColorPanelExists {
                let cp = NSColorPanel.shared
                if cp.level.rawValue >= NSWindow.Level.screenSaver.rawValue {
                    cp.level = .floating
                }
                cp.orderOut(nil)
            }
            annotationController = nil
            PanelFocusReturn.returning(to: focusBeforeCapture?.window) {
                for panel in panels {
                    panel.teardown()
                }
            }
            panels.removeAll()
            activePanel = nil
            cachedWindows.removeAll()
            cachedPinWindowSources.removeAll()
        }
        if returningFocus {
            returnFocus()
        }
    }
}
