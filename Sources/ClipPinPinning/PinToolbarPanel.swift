import AppKit

/// Companion floating panel hosting `AnnotationSessionController.toolbarView`
/// during in-place secondary vector editing of an image pin.
final class PinToolbarPanel: NSPanel {
    var onEscape: (() -> Bool)?
    var onShortcut: ((NSEvent) -> Bool)?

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

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        if onEscape?() == true { return }
        super.cancelOperation(sender)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53, onEscape?() == true { return }
        if onShortcut?(event) == true { return }
        super.keyDown(with: event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.keyCode == 53, onEscape?() == true {
            return true
        }
        if onShortcut?(event) == true {
            return true
        }
        return super.performKeyEquivalent(with: event)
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
            // Pin spans almost the full height of visibleFrame: dock inside bottom safe area
            // while strictly respecting Dock and Menu Bar / Notch bounds.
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
