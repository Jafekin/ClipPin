import AppKit
import ClipPinCore

/// Companion floating panel hosting `AnnotationSessionController.toolbarView`
/// during in-place secondary vector editing of an image pin.
final class PinToolbarPanel: NSPanel {
    var onEscape: (() -> Bool)?
    var onShortcut: ((NSEvent) -> Bool)?
    var onForwardKeyEquivalentToCanvas: ((NSEvent) -> Bool)?
    var onForwardKeyDownToCanvas: ((NSEvent) -> Bool)?
    var onForwardFlagsChangedToCanvas: ((NSEvent) -> Void)?
    var onRestoreCanvasFocus: (() -> Void)?

    private weak var observedToolbarView: NSView?
    private weak var currentAnchorParent: NSWindow?
    private var frameObserver: NSObjectProtocol?
    private var isRepositioning = false

    init(toolbarView: NSView) {
        super.init(
            contentRect: CGRect(x: 0, y: 0, width: 448, height: 112),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        // ToolbarCapsuleView draws its own calibrated drop shadow inside our padded content view;
        // keeping window-level shadow off avoids double-muddy shadows and clipping artifacts.
        hasShadow = false
        level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        hidesOnDeactivate = false
        isMovable = false
        isReleasedWhenClosed = false
        ignoresMouseEvents = false

        let container = NSView()
        container.wantsLayer = true
        container.layer?.masksToBounds = false
        toolbarView.translatesAutoresizingMaskIntoConstraints = true
        toolbarView.autoresizingMask = []
        toolbarView.postsFrameChangedNotifications = true
        container.addSubview(toolbarView)
        contentView = container
        observedToolbarView = toolbarView

        frameObserver = NotificationCenter.default.addObserver(
            forName: NSView.frameDidChangeNotification,
            object: toolbarView,
            queue: .main
        ) { [weak self] _ in
            guard let self, !self.isRepositioning, let anchor = self.currentAnchorParent else { return }
            self.reposition(relativeTo: anchor.frame)
        }
    }

    deinit {
        if let frameObserver {
            NotificationCenter.default.removeObserver(frameObserver)
        }
    }

    override var canBecomeKey: Bool { PanelFocusReturn.allowsKey(self) }
    override var canBecomeMain: Bool { false }

    private var hasActiveTextEditor: Bool {
        firstResponder is NSText
    }

    override func sendEvent(_ event: NSEvent) {
        super.sendEvent(event)
        // After clicking any non-text toolbar control (tool icon, color swatch, stroke dot, slider),
        // immediately restore first-responder focus to the parent Pin's annotation canvas so single-key
        // shortcuts and arrow nudges fire seamlessly without an extra canvas click.
        if event.type == .leftMouseUp && !hasActiveTextEditor {
            onRestoreCanvasFocus?()
        }
    }

    override func cancelOperation(_ sender: Any?) {
        if hasActiveTextEditor {
            if let tv = firstResponder as? NSTextView, tv.hasMarkedText() {
                super.cancelOperation(sender)
                return
            }
            makeFirstResponder(nil)
            onRestoreCanvasFocus?()
            return
        }
        if onEscape?() == true { return }
        super.cancelOperation(sender)
    }

    override func keyDown(with event: NSEvent) {
        if hasActiveTextEditor {
            if event.keyCode == 53 {
                if let tv = firstResponder as? NSTextView, tv.hasMarkedText() {
                    super.keyDown(with: event)
                    return
                }
                makeFirstResponder(nil)
                onRestoreCanvasFocus?()
                return
            }
            if event.keyCode == 36 || event.keyCode == 76 {
                if let tv = firstResponder as? NSTextView, tv.hasMarkedText() {
                    super.keyDown(with: event)
                    return
                }
                makeFirstResponder(nil)
                onRestoreCanvasFocus?()
                return
            }
            super.keyDown(with: event)
            return
        }

        if event.keyCode == 53, onEscape?() == true { return }
        if onShortcut?(event) == true { return }
        if onForwardKeyDownToCanvas?(event) == true { return }
        super.keyDown(with: event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if hasActiveTextEditor {
            return super.performKeyEquivalent(with: event)
        }
        if event.keyCode == 53, onEscape?() == true {
            return true
        }
        if onShortcut?(event) == true {
            return true
        }
        if onForwardKeyEquivalentToCanvas?(event) == true {
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func flagsChanged(with event: NSEvent) {
        super.flagsChanged(with: event)
        if !hasActiveTextEditor {
            onForwardFlagsChangedToCanvas?(event)
        }
    }

    func preferredToolbarSize() -> CGSize {
        guard let toolbar = observedToolbarView ?? contentView?.subviews.first else {
            return CGSize(width: 420, height: 84)
        }
        toolbar.layoutSubtreeIfNeeded()
        let intrinsic = toolbar.intrinsicContentSize
        let fitting = toolbar.fittingSize
        let width = max(
            intrinsic.width > 1 ? intrinsic.width : 0,
            fitting.width > 1 ? fitting.width : 0,
            toolbar.frame.width > 1 ? toolbar.frame.width : 0,
            260
        )
        let height = max(
            intrinsic.height > 1 ? intrinsic.height : 0,
            fitting.height > 1 ? fitting.height : 0,
            toolbar.frame.height > 1 ? toolbar.frame.height : 0,
            40
        )
        return CGSize(width: ceil(width), height: ceil(height))
    }

    /// Repositions the companion toolbar relative to `anchorFrame`, clamping the visual toolbar
    /// strictly inside `screen.visibleFrame` so it never hides under the macOS Menu Bar, Notch,
    /// Dock, or off-screen display edges.
    func reposition(relativeTo anchorFrame: CGRect?) {
        guard let anchorFrame, !isRepositioning else { return }
        isRepositioning = true
        defer { isRepositioning = false }

        let toolbarSize = preferredToolbarSize()
        let pad = PinConstants.toolbarShadowPadding
        let screen = PinUtilities.bestScreen(for: anchorFrame)
        let visible = screen.visibleFrame
        let safeMargin: CGFloat = 8.0
        let gap = PinConstants.toolbarGap

        let minVisualX = visible.minX + safeMargin
        let maxVisualX = max(minVisualX, visible.maxX - safeMargin - toolbarSize.width)
        let minVisualY = visible.minY + safeMargin
        let maxVisualY = max(minVisualY, visible.maxY - safeMargin - toolbarSize.height)

        let belowCandidateY = anchorFrame.minY - gap - toolbarSize.height
        let aboveCandidateY = anchorFrame.maxY + gap

        let visualY: CGFloat
        if belowCandidateY >= minVisualY {
            visualY = min(belowCandidateY, maxVisualY)
        } else if aboveCandidateY + toolbarSize.height <= visible.maxY - safeMargin {
            visualY = max(aboveCandidateY, minVisualY)
        } else {
            visualY = PinUtilities.clamp(
                visible.minY + 12,
                min: minVisualY,
                max: maxVisualY
            )
        }

        let idealVisualX = anchorFrame.midX - toolbarSize.width * 0.5
        let visualX = PinUtilities.clamp(idealVisualX, min: minVisualX, max: maxVisualX)

        let panelSize = CGSize(
            width: toolbarSize.width + pad * 2,
            height: toolbarSize.height + pad * 2
        )
        let panelOrigin = CGPoint(
            x: (visualX - pad).rounded(),
            y: (visualY - pad).rounded()
        )

        if let toolbar = observedToolbarView {
            let targetToolbarWidth = max(toolbar.frame.width, toolbarSize.width)
            let xOffset = pad + max(0, (toolbarSize.width - targetToolbarWidth) * 0.5)
            toolbar.frame = CGRect(
                x: xOffset.rounded(),
                y: pad,
                width: toolbarSize.width,
                height: toolbarSize.height
            )
        }

        setFrame(CGRect(origin: panelOrigin, size: panelSize), display: true)
    }

    func attach(to parent: NSWindow) {
        currentAnchorParent = parent
        appearance = parent.effectiveAppearance
        reposition(relativeTo: parent.frame)
        if parent.childWindows?.contains(self) != true {
            parent.addChildWindow(self, ordered: .above)
        }
        orderFrontRegardless()
    }

    func detach(from parent: NSWindow?) {
        currentAnchorParent = nil
        parent?.removeChildWindow(self)
        orderOut(nil)
    }
}
