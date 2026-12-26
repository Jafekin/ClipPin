import AppKit

/// Companion floating panel hosting `AnnotationSessionController.toolbarView`
/// during in-place secondary vector editing of an image pin.
final class PinToolbarPanel: NSPanel {
    var onEscape: (() -> Bool)?
    private weak var observedToolbarView: NSView?
    private weak var currentAnchorParent: NSWindow?
    private var frameObserver: NSObjectProtocol?
    private var isRepositioning = false

    init(toolbarView: NSView) {
        super.init(
            contentRect: CGRect(x: 0, y: 0, width: 420, height: 84),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        hidesOnDeactivate = false
        isMovable = false
        isReleasedWhenClosed = false
        ignoresMouseEvents = false

        let container = NSView()
        container.wantsLayer = true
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
        super.keyDown(with: event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.keyCode == 53, onEscape?() == true {
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    func preferredToolbarSize() -> CGSize {
        guard let toolbar = observedToolbarView ?? contentView?.subviews.first else {
            return CGSize(width: 420, height: 84)
        }
        let intrinsic = toolbar.intrinsicContentSize
        let width = max(
            intrinsic.width > 1 ? intrinsic.width : 0,
            toolbar.frame.width > 1 ? toolbar.frame.width : 0,
            260
        )
        let height = max(
            intrinsic.height > 1 ? intrinsic.height : 0,
            toolbar.frame.height > 1 ? toolbar.frame.height : 0,
            40
        )
        return CGSize(width: ceil(width), height: ceil(height))
    }

    func reposition(relativeTo anchorFrame: CGRect?) {
        guard let anchorFrame, !isRepositioning else { return }
        isRepositioning = true
        defer { isRepositioning = false }

        let toolbarSize = preferredToolbarSize()
        let screen = PinUtilities.activeScreen(containing: CGPoint(x: anchorFrame.midX, y: anchorFrame.midY))
        let visible = screen.visibleFrame
        let gap = PinConstants.toolbarGap

        let spaceBelow = anchorFrame.minY - visible.minY
        let spaceAbove = visible.maxY - anchorFrame.maxY

        let originY: CGFloat
        if spaceBelow >= toolbarSize.height + gap {
            originY = anchorFrame.minY - gap - toolbarSize.height
        } else if spaceAbove >= toolbarSize.height + gap {
            originY = anchorFrame.maxY + gap
        } else {
            originY = visible.minY + 12
        }

        let idealX = anchorFrame.midX - toolbarSize.width / 2
        let clampedX = PinUtilities.clamp(
            idealX,
            min: visible.minX + 8,
            max: max(visible.minX + 8, visible.maxX - toolbarSize.width - 8)
        )
        let clampedY = PinUtilities.clamp(
            originY,
            min: visible.minY + 6,
            max: max(visible.minY + 6, visible.maxY - toolbarSize.height - 6)
        )

        setFrame(
            CGRect(origin: CGPoint(x: clampedX.rounded(), y: clampedY.rounded()), size: toolbarSize),
            display: true
        )
        if let toolbar = observedToolbarView {
            let xOffset = max(0, (toolbarSize.width - toolbar.frame.width) * 0.5)
            toolbar.setFrameOrigin(CGPoint(x: xOffset.rounded(), y: 0))
        }
    }

    func attach(to parent: NSWindow) {
        currentAnchorParent = parent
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
