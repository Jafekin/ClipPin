import AppKit
import ClipPinCore

final class OCRResultPopoverController: NSObject {
    private var panel: NSPanel?
    private var keyMonitor: Any?
    private var results: OCRResultsViewController?
    var onClose: (() -> Void)?

    var isVisible: Bool {
        panel?.isVisible ?? false
    }

    var window: NSWindow? {
        panel
    }

    func show(result: OCRAnalysisResult, anchorRect: CGRect, onScreen screen: NSScreen) {
        close()

        let controller = OCRResultsViewController(
            result: result,
            width: 460,
            onCopyText: { text in
                PasteboardService.shared.copyTextToClipboard(text, recordInHistory: false)
                ToastHUD.show(message: "已复制")
            },
            onOpenURL: { [weak self] url in
                NSWorkspace.shared.open(url)
                self?.close()
            },
            onClose: { [weak self] in self?.close() }
        )
        results = controller
        let size = controller.contentSize
        let width = size.width
        let height = size.height

        let panel = OCRPanel(
            contentRect: NSRect(x: 0, y: 0, width: width, height: height),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isMovableByWindowBackground = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        // Strictly above `.screenSaver` (1000) so OCR popover never hides behind capture overlay!
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 8)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false

        let effect = ContinuousVisualEffectView(frame: NSRect(x: 0, y: 0, width: width, height: height), cornerRadius: 14)
        effect.material = .popover
        effect.state = .active
        effect.blendingMode = .behindWindow
        panel.contentView = effect

        effect.addSubview(controller.view)

        // Smart Notch/MenuBar/Dock-safe placement beside anchor selection without clipping off-screen.
        let sFrame = CaptureGeometry.safeScreenFrame(for: screen)
        var originX = anchorRect.maxX + 12
        if originX + width > sFrame.maxX - 10 {
            originX = anchorRect.minX - width - 12
        }
        if originX < sFrame.minX + 10 {
            originX = max(sFrame.minX + 10, min(anchorRect.midX - width * 0.5, sFrame.maxX - width - 10))
        }
        var originY = anchorRect.maxY - height
        originY = min(max(originY, sFrame.minY + 12), sFrame.maxY - height - 12)

        panel.setFrame(NSRect(x: round(originX), y: round(originY), width: width, height: height), display: true)
        panel.orderFrontRegardless()
        panel.makeKeyAndOrderFront(nil)
        self.panel = panel

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.isVisible else { return event }
            if event.keyCode == 53 { // ESC
                self.close()
                return nil
            }
            if event.keyCode == 36 || event.keyCode == 76 {
                self.results?.copyPrimary()
                return nil
            }
            return event
        }
    }

    func close() {
        let wasOpen = (panel != nil)
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
        if let p = panel {
            p.orderOut(nil)
            p.contentView = nil
            panel = nil
            results = nil
        }
        if wasOpen {
            onClose?()
        }
    }
}

private final class OCRPanel: NSPanel {
    override var canBecomeKey: Bool { PanelFocusReturn.allowsKey(self) }
}
