import AppKit
import Carbon.HIToolbox
import ClipPinAnnotation
import ClipPinCore
import Testing
@testable import ClipPinCapture

@MainActor
@Suite(.serialized)
struct CaptureOverlayTests {
    private func makeOverlay() throws -> CaptureOverlayView {
        _ = NSApplication.shared
        let screen = try #require(NSScreen.main)
        let context = try #require(CGContext(
            data: nil, width: 1200, height: 800, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(NSColor.black.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: 600, height: 800))
        context.setFillColor(NSColor.white.cgColor)
        context.fill(CGRect(x: 600, y: 0, width: 600, height: 800))
        let image = try #require(context.makeImage())
        let frame = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let snapshot = DisplayCaptureSnapshot(
            screen: screen, displayID: CaptureGeometry.screenDisplayID(for: screen),
            frame: frame, scaleFactor: 1, image: image
        )
        let overlay = CaptureOverlayView(frame: frame, snapshot: snapshot, mode: .edit)
        overlay.safeVisibleBoundsOverride = frame
        return overlay
    }

    private func controls(in view: NSView) -> [NSControl] {
        guard !view.isHidden else { return [] }
        if let control = view as? NSControl, control.action != nil { return [control] }
        return view.subviews.flatMap { controls(in: $0) }
    }

    @Test("The selection stays colored on black and white backgrounds from hover through editing")
    func selectionOutline() throws {
        let overlay = try makeOverlay()
        defer { overlay.teardown() }
        let rect = CGRect(x: 200, y: 200, width: 800, height: 400)
        let bitmap = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 1200, pixelsHigh: 800, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .calibratedRGB,
            bytesPerRow: 0, bitsPerPixel: 0
        ))
        func checkBorder(_ selection: CGRect) throws {
            overlay.cacheDisplay(in: overlay.bounds, to: bitmap)
            for x in [Int(selection.minX), Int(selection.maxX) - 1] {
                let color = try #require(bitmap.colorAt(x: x, y: 300)?.usingColorSpace(.sRGB))
                #expect(color.greenComponent > 0.6)
                #expect(color.blueComponent - color.redComponent > 0.7)
            }
            // At the screen edge the outline moves one point inward.
            let rightEdge = min(Int(selection.maxX), bitmap.pixelsWide - 1)
            let rim = try #require(bitmap.colorAt(x: rightEdge - 2, y: 300))
            #expect(rim.brightnessComponent < 0.6)
        }

        overlay.setWindowSnapshots([WindowSnapshot(
            windowID: 1, ownerPID: 1, ownerName: "Test", title: "", appIcon: nil, appKitFrame: rect
        )])
        overlay.seedHover(atLocalPoint: CGPoint(x: rect.midX, y: rect.midY))
        try checkBorder(rect)
        overlay.applySelectionForShowcase(rect, asActiveDrag: true)
        try checkBorder(rect)
        overlay.applySelectionForShowcase(rect)
        try checkBorder(rect)
        try checkBorder(overlay.selectFullScreen())
    }

    @Test("A live panel refreshes the outline when snapping to a window and on every drag")
    func liveDragOutline() throws {
        let coordinator = ScreenCaptureCoordinator.shared
        let window = WindowSnapshot(
            windowID: 1, ownerPID: 1, ownerName: "Test", title: "", appIcon: nil,
            appKitFrame: CGRect(x: 100, y: 100, width: 1000, height: 600)
        )
        coordinator.startCaptureForTesting(snapshots: [try makeOverlay().snapshot], windows: [window])
        defer { coordinator.cancelCapture() }
        let panel = try #require(coordinator.activeOverlayPanelForTesting)
        let overlay = panel.overlayView
        let chrome = try #require(overlay.subviews.first { $0.frame == overlay.bounds }?.layer)

        func mouse(_ type: NSEvent.EventType, _ point: CGPoint) throws {
            let event = try #require(NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: 0, windowNumber: panel.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1
            ))
            panel.sendEvent(event)
        }
        // cacheDisplay forces a redraw, masking stale layers. Check each live
        // invalidation after AppKit has committed the previous frame.
        func commitFrame() {
            panel.displayIfNeeded()
            CATransaction.flush()
            #expect(!chrome.needsDisplay())
        }

        overlay.seedHover(atLocalPoint: .zero)
        commitFrame()
        let start = CGPoint(x: 200, y: 600)
        try mouse(.mouseMoved, start)
        #expect(overlay.hoverLocalRect == window.appKitFrame)
        #expect(chrome.needsDisplay())
        commitFrame()
        try mouse(.leftMouseDown, start)
        for x in [900, 1000] {
            try mouse(.leftMouseDragged, CGPoint(x: x, y: 200))
            #expect(overlay.phase == .draggingNew)
            #expect(overlay.selectionLocalRect?.maxX == CGFloat(x))
            #expect(chrome.needsDisplay())
            commitFrame()
        }
        try mouse(.leftMouseUp, CGPoint(x: 1000, y: 200))
        #expect(overlay.phase == .editing)
        #expect(chrome.needsDisplay())
    }

    @Test("Toolbar controls receive clicks below, above and inside a selection")
    func annotationToolbarHits() throws {
        let overlay = try makeOverlay()
        let host = NSView(frame: overlay.bounds)
        host.addSubview(overlay)
        var didFinish = false
        let session = AnnotationSessionController(
            baseImage: overlay.snapshot.image, dpiScale: 1,
            callbacks: .init(onFinishCopy: { didFinish = true }, onTriggerLongShot: {})
        )
        let toolbar = session.toolbarView
        overlay.applySelectionForShowcase(CGRect(x: 385, y: 290, width: 540, height: 320))
        overlay.mountAnnotation(canvasView: session.canvasView, toolbarView: toolbar)
        defer { overlay.teardown() }

        func hit(at control: NSControl) -> NSView? {
            let center = NSPoint(x: control.bounds.midX, y: control.bounds.midY)
            return overlay.hitTest(control.convert(center, to: host))
        }

        toolbar.layoutSubtreeIfNeeded()
        let buttons = controls(in: toolbar)
        let shape = try #require(buttons.first { $0.identifier?.rawValue == "shape" })
        let shapeButton = try #require(hit(at: shape) as? NSButton)
        shapeButton.performClick(nil)
        #expect(session.activeTool == .rectangle)

        for rect in [try #require(overlay.selectionLocalRect),
                     CGRect(x: 20, y: 35, width: 480, height: 320), overlay.bounds] {
            overlay.applySelectionRect(rect, notifyFinished: false)
            toolbar.layoutSubtreeIfNeeded()
            let allControls = controls(in: toolbar)
            #expect(allControls.count > buttons.count)
            for control in allControls {
                #expect(hit(at: control) === control, "Missed \(control.toolTip ?? control.description) in \(rect)")
            }
        }

        // The trailing actions must still be accessible on narrow displays.
        let safe = CGRect(x: 40, y: 30, width: 600, height: 720)
        overlay.safeVisibleBoundsOverride = safe
        overlay.positionToolbarSmartly()
        toolbar.layoutSubtreeIfNeeded()
        #expect(safe.contains(toolbar.frame))
        for control in controls(in: toolbar) {
            #expect(hit(at: control) === control, "Missed a control in the compact toolbar")
        }
        overlay.safeVisibleBoundsOverride = overlay.bounds
        overlay.positionToolbarSmartly()
        #expect(toolbar.bounds.size == toolbar.intrinsicContentSize)

        let finish = try #require(buttons.first { $0.identifier?.rawValue == "finish" })
        let finishButton = try #require(hit(at: finish) as? NSButton)
        finishButton.performClick(nil)
        #expect(didFinish)
    }

    @Test("Remapped capture keys select, pan and pin without also triggering the defaults")
    func remappedCaptureKeys() throws {
        let suite = "ClipPinCapture.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(userDefaults: defaults)
        settings.setLocalShortcut(KeyCombo(keyCode: UInt32(kVK_ANSI_G), carbonModifiers: UInt32(cmdKey)), for: .captureFullScreen)
        settings.setLocalShortcut(KeyCombo(keyCode: UInt32(kVK_ANSI_J), carbonModifiers: UInt32(cmdKey)), for: .captureMoveSelection)
        settings.setLocalShortcut(KeyCombo(keyCode: UInt32(kVK_ANSI_K), carbonModifiers: UInt32(optionKey)), for: .capturePin)
        let coordinator = ScreenCaptureCoordinator.shared
        var pinned = false
        let previous = coordinator.onRequestCreatePin
        coordinator.onRequestCreatePin = { _ in pinned = true }
        defer {
            coordinator.cancelCapture()
            coordinator.onRequestCreatePin = previous
        }
        coordinator.startCaptureForTesting(snapshots: [try makeOverlay().snapshot])
        let panel = try #require(coordinator.activeOverlayPanelForTesting)
        let overlay = panel.overlayView
        @discardableResult
        func dispatch(_ code: Int, _ flags: NSEvent.ModifierFlags, _ type: NSEvent.EventType = .keyDown) throws -> Bool {
            let event = try #require(NSEvent.keyEvent(
                with: type, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: panel.windowNumber,
                context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: UInt16(code)
            ))
            return coordinator.processKeyEventForTesting(event, settings: settings) == nil
        }
        #expect(try !dispatch(kVK_ANSI_A, .command))
        #expect(overlay.selectionLocalRect == nil)
        #expect(try dispatch(kVK_ANSI_G, .command))
        #expect(overlay.selectionLocalRect == overlay.bounds)
        #expect(try !dispatch(kVK_Space, []))
        #expect(!overlay.isMoveKeyHeld)
        #expect(try dispatch(kVK_ANSI_J, .command))
        #expect(overlay.isMoveKeyHeld)
        try dispatch(kVK_Command, [], .flagsChanged)
        #expect(!overlay.isMoveKeyHeld)
        try dispatch(kVK_ANSI_J, .command)
        try dispatch(kVK_ANSI_J, [], .keyUp)
        #expect(!overlay.isMoveKeyHeld)
        #expect(try !dispatch(kVK_ANSI_T, .command))
        #expect(!pinned)
        #expect(try dispatch(kVK_ANSI_K, .option))
        #expect(pinned)
        #expect(!coordinator.isCapturing)
    }

    @Test("Canvas children get clicks but resize handles and space-drag stay on the overlay")
    func canvasHits() throws {
        let overlay = try makeOverlay()
        let host = NSView(frame: overlay.bounds)
        host.addSubview(overlay)
        overlay.setFrameOrigin(NSPoint(x: 42, y: 21))
        let rect = CGRect(x: 440, y: 250, width: 520, height: 350)
        overlay.applySelectionForShowcase(rect)
        let canvas = NSView(frame: rect)
        let text = NSTextView(frame: CGRect(x: 25, y: 35, width: 150, height: 30))
        canvas.addSubview(text)
        overlay.mountAnnotation(canvasView: canvas, toolbarView: NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 50)))
        defer { overlay.teardown() }

        let point = text.convert(NSPoint(x: 50, y: 15), to: host)
        #expect(overlay.hitTest(point) === text)
        #expect(overlay.hitTest(overlay.convert(NSPoint(x: rect.midX, y: rect.maxY), to: host)) === overlay)
        #expect(overlay.hitTest(NSPoint(x: 5, y: 5)) == nil)
        let space = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
            context: nil, characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49
        ))
        #expect(overlay.handleSelectionMoveKey(space, combo: LocalShortcutAction.captureMoveSelection.defaultCombo))
        #expect(overlay.hitTest(point) === overlay)
    }
}
