import AppKit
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

    @Test("Command-drag on a background pin exports once without moving the window")
    func commandDragOut() throws {
        _ = NSApplication.shared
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
            try send(.leftMouseDown, in: panel, at: start, flags: .command)
            for dx in [1.0, 8.0, 16.0] {
                let point = CGPoint(x: start.x + dx, y: start.y)
                try send(.leftMouseDragged, in: panel, at: point, flags: .command)
                #expect(exports == before + (dx < 3 ? 0 : 1))
                #expect(panel.frame == initial)
            }
            try send(.leftMouseUp, in: panel, at: start, flags: .command)
        }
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
