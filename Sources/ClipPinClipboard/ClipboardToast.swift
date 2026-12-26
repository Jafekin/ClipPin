import AppKit
import Foundation

/// Lightweight non-blocking toast shown inside the panel for in-panel feedback.
final class ClipboardInlineToastView: NSView {
    private let label = NSTextField(labelWithString: "")
    private var dismissWorkItem: DispatchWorkItem?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.masksToBounds = true
        alphaValue = 0
        isHidden = true

        label.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        label.textColor = .white
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)

        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            label.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
        ])
        updateColors()
    }

    required init?(coder: NSCoder) {
        nil
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    private func updateColors() {
        layer?.backgroundColor = NSColor.black.withAlphaComponent(0.78).cgColor
        layer?.borderWidth = 0.5
        layer?.borderColor = NSColor.white.withAlphaComponent(0.18).cgColor
    }

    func show(message: String, duration: TimeInterval = 1.8) {
        dismissWorkItem?.cancel()
        label.stringValue = message
        isHidden = false
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.14
            animator().alphaValue = 1
        }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.2
                self.animator().alphaValue = 0
            }, completionHandler: {
                self.isHidden = true
            })
        }
        dismissWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
    }

    func hideImmediately() {
        dismissWorkItem?.cancel()
        dismissWorkItem = nil
        alphaValue = 0
        isHidden = true
    }
}

/// Floating non-activating HUD toast used when the clipboard panel closes after copying
/// without Accessibility permission so the user still sees the fallback hint.
final class ClipboardFloatingToastHUD {
    static let shared = ClipboardFloatingToastHUD()

    private var panel: NSPanel?
    private var dismissWorkItem: DispatchWorkItem?

    private init() {}

    func show(message: String, anchorScreen: NSScreen?, duration: TimeInterval = 2.4) {
        dismissWorkItem?.cancel()
        dismissWorkItem = nil

        let label = NSTextField(labelWithString: message)
        label.font = NSFont.systemFont(ofSize: 12.5, weight: .medium)
        label.textColor = .white
        label.alignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false

        let container = NSVisualEffectView()
        container.material = .hudWindow
        container.state = .active
        container.blendingMode = .behindWindow
        container.appearance = NSAppearance(named: .darkAqua)
        container.wantsLayer = true
        container.layer?.cornerRadius = 10
        container.layer?.masksToBounds = true
        container.layer?.borderWidth = 0.5
        container.layer?.borderColor = NSColor.white.withAlphaComponent(0.18).cgColor
        container.addSubview(label)

        let icon = NSImageView()
        let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
        icon.image = NSImage(systemSymbolName: "checkmark.circle.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(config)
        icon.contentTintColor = .systemGreen
        icon.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(icon)

        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 14),
            icon.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 16),
            icon.heightAnchor.constraint(equalToConstant: 16),

            label.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 8),
            label.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -14),
            label.topAnchor.constraint(equalTo: container.topAnchor, constant: 9),
            label.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -9),
        ])

        container.layoutSubtreeIfNeeded()
        let fitting = container.fittingSize
        let size = NSSize(width: ceil(fitting.width), height: ceil(fitting.height))

        let screen = anchorScreen ?? NSScreen.main ?? NSScreen.screens.first
        let frame: NSRect
        if let visible = screen?.visibleFrame {
            let x = visible.midX - size.width / 2
            let y = visible.minY + 84
            frame = NSRect(origin: NSPoint(x: x, y: y), size: size)
        } else {
            frame = NSRect(origin: NSPoint(x: 400, y: 120), size: size)
        }

        let hud: NSPanel
        if let existing = panel {
            hud = existing
            hud.contentView = container
            hud.setFrame(frame, display: true)
        } else {
            hud = NSPanel(
                contentRect: frame,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            hud.isFloatingPanel = true
            hud.level = .statusBar
            hud.backgroundColor = .clear
            hud.isOpaque = false
            hud.hasShadow = true
            hud.ignoresMouseEvents = true
            hud.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
            hud.contentView = container
            panel = hud
        }

        hud.alphaValue = 0
        hud.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.14
            hud.animator().alphaValue = 1
        }

        let work = DispatchWorkItem { [weak self] in
            guard let self, let hud = self.panel else { return }
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.25
                hud.animator().alphaValue = 0
            }, completionHandler: {
                hud.orderOut(nil)
                hud.contentView = nil
                self.panel = nil
            })
        }
        dismissWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
    }
}
