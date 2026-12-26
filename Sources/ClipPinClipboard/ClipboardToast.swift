import AppKit
import Foundation

/// Lightweight non-blocking toast shown inside the panel for in-panel feedback.
final class ClipboardInlineToastView: NSView {
    private let iconView = NSImageView()
    private let label = NSTextField(labelWithString: "")
    private var dismissWorkItem: DispatchWorkItem?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 9
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        alphaValue = 0
        isHidden = true

        let cfg = NSImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
        iconView.image = NSImage(systemSymbolName: "checkmark.circle.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(cfg)
        iconView.contentTintColor = .systemGreen
        iconView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(iconView)

        label.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        label.textColor = .white
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)

        NSLayoutConstraint.activate([
            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 11),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 14),
            iconView.heightAnchor.constraint(equalToConstant: 14),

            label.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 6),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            label.topAnchor.constraint(equalTo: topAnchor, constant: 6.5),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6.5),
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
        performWithEffectiveAppearance { _ in
            layer?.backgroundColor = NSColor(srgbRed: 0.11, green: 0.12, blue: 0.14, alpha: 0.88).cgColor
            layer?.borderWidth = 0.5
            layer?.borderColor = NSColor.white.withAlphaComponent(0.20).cgColor
        }
    }

    func show(message: String, symbolName: String = "checkmark.circle.fill", duration: TimeInterval = 1.6) {
        dismissWorkItem?.cancel()
        let cfg = NSImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
        iconView.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
            .withSymbolConfiguration(cfg)
        label.stringValue = message
        isHidden = false
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if reduceMotion {
            alphaValue = 1
        } else {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.13
                animator().alphaValue = 1
            }
        }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                self.alphaValue = 0
                self.isHidden = true
            } else {
                NSAnimationContext.runAnimationGroup({ ctx in
                    ctx.duration = 0.18
                    self.animator().alphaValue = 0
                }, completionHandler: {
                    self.isHidden = true
                })
            }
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
        container.layer?.cornerRadius = 11
        container.layer?.cornerCurve = .continuous
        container.layer?.masksToBounds = true
        container.layer?.borderWidth = 0.5
        container.layer?.borderColor = NSColor.white.withAlphaComponent(0.20).cgColor
        container.addSubview(label)

        let icon = NSImageView()
        let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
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
            let x = round(visible.midX - size.width / 2)
            let y = round(visible.minY + 84)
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

        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if reduceMotion {
            hud.alphaValue = 1
            hud.orderFrontRegardless()
        } else {
            hud.alphaValue = 0
            hud.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.14
                hud.animator().alphaValue = 1
            }
        }

        let work = DispatchWorkItem { [weak self] in
            guard let self, let hud = self.panel else { return }
            if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                hud.alphaValue = 0
                hud.orderOut(nil)
                hud.contentView = nil
                self.panel = nil
            } else {
                NSAnimationContext.runAnimationGroup({ ctx in
                    ctx.duration = 0.25
                    hud.animator().alphaValue = 0
                }, completionHandler: {
                    hud.orderOut(nil)
                    hud.contentView = nil
                    self.panel = nil
                })
            }
        }
        dismissWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
    }
}
