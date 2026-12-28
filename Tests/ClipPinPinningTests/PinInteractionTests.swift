import AppKit
import Carbon.HIToolbox
import ClipPinCore
import Testing
@testable import ClipPinAnnotation
@testable import ClipPinPinning

@MainActor
@Suite(.serialized)
struct PinInteractionTests {
    @Test("The first drag moves an unfocused image, text header or collapsed pin")
    func firstDragMovesWindow() throws {
        _ = NSApplication.shared
        let screen = try #require(NSScreen.main)
        let frame = CGRect(
            x: screen.visibleFrame.midX.rounded() - 160, y: screen.visibleFrame.midY.rounded() - 80,
            width: 320, height: 160
        )
        let image = try #require(CGContext(
            data: nil, width: 320, height: 160, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )?.makeImage())
        let payloads: [PinContentPayload] = [
            .image(baseImage: image, dpiScale: 1, document: AnnotationDocument(), storedImageRelPath: nil),
            .text("Selectable text")
        ]
        for payload in payloads {
            for collapsed in [false, true] {
                let pin = PinPanelController(
                    payload: payload, initialFrame: frame, initialZoom: 1, initialOpacity: 1,
                    onClose: { _, _ in }, onStateChanged: {}, onToggleAllVisibility: {}
                )
                let panel = pin.panel
                panel.alphaValue = 0
                if collapsed { pin.toggleCollapse(animated: false) }
                pin.show()
                defer { pin.hideTemporarily() }
                let root = try #require(panel.contentView)
                root.layoutSubtreeIfNeeded()
                try #require(!panel.isKeyWindow)
                let point = !pin.isImagePin && !collapsed
                    ? CGPoint(x: 30, y: root.bounds.maxY - PinConstants.textHeaderHeight / 2)
                    : CGPoint(x: root.bounds.midX, y: root.bounds.midY)
                let hit = try #require(root.hitTest(point))
                let surface = String(describing: type(of: hit))
                #expect(hit.acceptsFirstMouse(for: nil), "Missed first press on \(surface)")
                let initial = panel.frame.origin
                let start = panel.convertPoint(toScreen: point)
                try send(.leftMouseDown, in: panel, at: point)
                // The second event is relative to the already moved window.
                for distance in [18.0, 36.0] {
                    let cursor = CGPoint(x: start.x + distance, y: start.y - distance)
                    try send(.leftMouseDragged, in: panel, at: panel.convertPoint(fromScreen: cursor))
                    let expected = CGPoint(x: initial.x + distance, y: initial.y - distance)
                    #expect(panel.frame.origin == expected, "Incorrect first drag on \(surface)")
                }
                try send(.leftMouseUp, in: panel, at: point)
                #expect(pin.isCollapsed == collapsed)
            }
        }
    }

    @Test("Default and customized drag modifiers export a background pin once without moving it",
          arguments: [NSEvent.ModifierFlags.command, .option])
    func dragOut(flags: NSEvent.ModifierFlags) throws {
        _ = NSApplication.shared
        let suite = "ClipPinDragTest.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(userDefaults: defaults)
        if flags != .command { settings.setLocalShortcut(.modifiersOnly(flags), for: .pinDragExport) }
        let image = PinImageDisplayView(frame: .zero)
        let text = PinTextCardView(text: "Selectable text", zoomScale: 1)
        var exports = 0
        image.onBeginCommandDragOut = { _, _ in exports += 1 }
        text.onBeginCommandDragOut = { _, _ in exports += 1 }
        for view in [image, text] as [NSView] {
            let panel = PinPanel(
                contentRect: CGRect(x: 100, y: 100, width: 320, height: 160),
                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
            )
            panel.shortcutSettings = settings
            panel.contentView = view
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            defer { panel.orderOut(nil) }
            view.layoutSubtreeIfNeeded()
            let start = CGPoint(x: 32, y: 108)
            if view === text { try #require(view.hitTest(start) is NSTextView) }
            try #require(!panel.isKeyWindow)
            let initial = panel.frame
            let before = exports
            try send(.leftMouseDown, in: panel, at: start, flags: flags)
            for dx in [1.0, 8.0, 16.0] {
                let point = CGPoint(x: start.x + dx, y: start.y)
                try send(.leftMouseDragged, in: panel, at: point, flags: flags)
                #expect(exports == before + (dx < 3 ? 0 : 1))
                #expect(panel.frame == initial)
            }
            try send(.leftMouseUp, in: panel, at: start, flags: flags)
            if view === image, flags != .command {
                try send(.leftMouseDown, in: panel, at: start, flags: .command)
                try send(.leftMouseDragged, in: panel, at: CGPoint(x: start.x + 10, y: start.y), flags: .command)
                try send(.leftMouseUp, in: panel, at: start, flags: .command)
                #expect(exports == before + 1)
                #expect(panel.frame.minX == initial.minX + 10)
            }
        }
    }

    @Test("An existing pin follows edited shortcuts in its keyboard handler, menu and tooltip")
    func customShortcuts() throws {
        _ = NSApplication.shared
        let suite = "ClipPinKeyTest.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(userDefaults: defaults)
        let image = try #require(CGContext(
            data: nil, width: 320, height: 160, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )?.makeImage())
        let pin = PinPanelController(
            payload: .image(baseImage: image, dpiScale: 1, document: AnnotationDocument(), storedImageRelPath: nil),
            initialFrame: CGRect(x: 100, y: 100, width: 480, height: 240), initialZoom: 1.5, initialOpacity: 1,
            onClose: { _, _ in }, onStateChanged: {}, onToggleAllVisibility: {}
        )
        pin.panel.shortcutSettings = settings
        defer { pin.hideTemporarily() }
        func keyEvent(_ combo: KeyCombo) throws -> NSEvent {
            try #require(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: combo.nsEventModifierFlags, timestamp: 0,
                windowNumber: pin.panel.windowNumber, context: nil, characters: combo.menuKeyEquivalent,
                charactersIgnoringModifiers: combo.menuKeyEquivalent, isARepeat: false, keyCode: UInt16(combo.keyCode)
            ))
        }
        func press(_ combo: KeyCombo) throws -> Bool {
            pin.panel.performKeyEquivalent(with: try keyEvent(combo))
        }
        let original = KeyCombo(keyCode: UInt32(kVK_ANSI_O), carbonModifiers: UInt32(optionKey))
        let rotate = KeyCombo(keyCode: UInt32(kVK_ANSI_K), carbonModifiers: UInt32(controlKey))
        let annotate = KeyCombo(keyCode: UInt32(kVK_ANSI_J), carbonModifiers: UInt32(optionKey))
        settings.setLocalShortcut(original, for: .pinOriginalSize)
        settings.setLocalShortcut(rotate, for: .pinRotate)
        settings.setLocalShortcut(annotate, for: .pinAnnotate)
        let menu = pin.buildContextMenu()
        let zoom = try #require(menu.items.first { $0.title.hasPrefix("缩放") }?.submenu)
        #expect(zoom.item(withTitle: "100%")?.keyEquivalent == "o")
        #expect(zoom.item(withTitle: "100%")?.keyEquivalentModifierMask == .option)
        #expect(menu.item(withTitle: "顺时针旋转 90°")?.keyEquivalent == "k")
        #expect(menu.item(withTitle: "顺时针旋转 90°")?.keyEquivalentModifierMask == .control)
        #expect(menu.item(withTitle: "二次标注")?.keyEquivalent == "j")
        pin.setShowcaseHoverAndAnnotating(hovered: true, activeAnnotatingAppearance: false)
        let root = try #require(pin.panel.contentView)
        let button = try #require(firstView(in: root) { $0.toolTip == "二次标注 (⌥J)" })
        for action in [LocalShortcutAction.pinOriginalSize, .pinRotate, .pinAnnotate] {
            #expect(try !press(action.defaultCombo))
        }
        #expect(pin.zoomScale == 1.5)
        #expect(try press(original))
        #expect(pin.zoomScale == 1)
        #expect(try press(rotate))
        #expect(pin.currentBaseImageForTesting?.width == 160)
        #expect(try press(KeyCombo(keyCode: UInt32(kVK_ANSI_R), carbonModifiers: UInt32(shiftKey | cmdKey))))
        #expect(pin.currentBaseImageForTesting?.width == 320)
        #expect(try press(annotate))
        #expect(pin.isAnnotating)
        // Exercise ordinary key dispatch with the annotation canvas as first responder.
        let plain = KeyCombo(keyCode: UInt32(kVK_ANSI_J), carbonModifiers: 0)
        settings.setLocalShortcut(plain, for: .pinAnnotate)
        pin.panel.sendEvent(try keyEvent(plain))
        #expect(!pin.isAnnotating)
        settings.setLocalShortcut(.disabled(), for: .pinAnnotate)
        #expect(try !press(plain))
        #expect(pin.buildContextMenu().item(withTitle: "二次标注")?.keyEquivalent == "")
        pin.setShowcaseHoverAndAnnotating(hovered: true, activeAnnotatingAppearance: false)
        #expect(button.toolTip == "二次标注")
    }

    @Test("A single click on a non-key pin invokes its button exactly once")
    func buttonsHandleFirstClick() throws {
        _ = NSApplication.shared
        var actions: [String] = []
        let strip = PinActionStripView(buttons: [
            PinActionButtonSpec(id: .close, symbolName: "xmark", tooltip: "关闭", isDestructive: true) {
                actions.append("close")
            }
        ])
        strip.setVisible(true, animated: false)
        try clickButton(in: strip, size: strip.fittingSize)

        let text = PinTextCardView(text: "ClipPin", zoomScale: 1)
        text.onCopyRequested = { actions.append("copy") }
        try clickButton(in: text, size: CGSize(width: 320, height: 160))

        let badge = PinMiniBadgeView(thumbnail: nil, title: "ClipPin")
        badge.onExpandRequested = { actions.append("expand") }
        try clickButton(in: badge, size: CGSize(width: badge.preferredCapsuleWidth, height: PinConstants.miniBadgeHeight))

        let image = PinImageDisplayView(frame: CGRect(x: 0, y: 0, width: 320, height: 160))
        image.setOCRBlocks([.init(text: "OCR", normalizedRect: CGRect(x: 0.1, y: 0.2, width: 0.5, height: 0.2))])
        image.onClickOCRBlock = { actions.append($0.text) }
        try clickButton(in: image, size: image.frame.size)
        #expect(actions == ["close", "copy", "expand", "OCR"])
    }

    @Test("The first click switches shape tools in the companion annotation panel")
    func annotationControlsHandleFirstClick() throws {
        _ = NSApplication.shared
        let image = try #require(CGContext(
            data: nil, width: 400, height: 240, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )?.makeImage())
        let session = AnnotationSessionController(baseImage: image, dpiScale: 1, showCaptureActions: false)
        session.activeTool = .rectangle
        let toolbar = PinToolbarPanel(toolbarView: session.toolbarView)
        toolbar.reposition(relativeTo: CGRect(x: 100, y: 200, width: 400, height: 240))
        let shape = try #require(firstView(in: session.toolbarView) { $0 is ToolbarPillSegmentedControl })
        try click(in: toolbar, on: shape, xFraction: 0.75)
        #expect(session.activeTool == .ellipse)
        #expect(session.canvasView.acceptsFirstMouse(for: nil))
    }

    private func firstView(in view: NSView, matching predicate: (NSView) -> Bool) -> NSView? {
        if predicate(view) { return view }
        for child in view.subviews {
            if let match = firstView(in: child, matching: predicate) { return match }
        }
        return nil
    }

    private func clickButton(in view: NSView, size: CGSize) throws {
        let panel = PinPanel(
            contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false
        )
        panel.contentView = view
        let button = try #require(firstView(in: view) { $0.accessibilityRole() == .button })
        try click(in: panel, on: button)
    }

    private func click(in panel: NSPanel, on control: NSView, xFraction: CGFloat = 0.5) throws {
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        defer { panel.orderOut(nil) }
        panel.contentView?.layoutSubtreeIfNeeded()
        try #require(!panel.isKeyWindow)
        let point = control.convert(CGPoint(x: control.bounds.width * xFraction, y: control.bounds.midY), to: nil)
        // AppKit checks acceptsFirstMouse only when dispatching to a non-key window.
        // Calling the view's mouseDown/mouseUp directly would bypass that check.
        try send(.leftMouseDown, in: panel, at: point)
        try send(.leftMouseUp, in: panel, at: point)
    }

    private func send(
        _ type: NSEvent.EventType, in panel: NSPanel, at point: CGPoint, flags: NSEvent.ModifierFlags = []
    ) throws {
        let event = try #require(NSEvent.mouseEvent(
            with: type, location: point, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: panel.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1
        ))
        NSApp.sendEvent(event)
    }
}
