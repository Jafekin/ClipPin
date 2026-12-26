import AppKit

final class ToastHUD {
    private static var activeWindows: [NSPanel] = []

    static func show(message: String, near screenPoint: CGPoint? = nil, duration: TimeInterval = 1.15) {
        DispatchQueue.main.async {
            let panel = NSPanel(
                contentRect: NSRect(x: 0, y: 0, width: 200, height: 34),
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = true
            panel.ignoresMouseEvents = true
            panel.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 10)
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]

            let effect = NSVisualEffectView()
            effect.material = .hudWindow
            effect.state = .active
            effect.blendingMode = .withinWindow
            effect.appearance = NSAppearance(named: .darkAqua)
            effect.wantsLayer = true
            effect.layer?.cornerRadius = 17
            effect.layer?.masksToBounds = true
            effect.layer?.borderWidth = 0.75
            effect.layer?.borderColor = NSColor(white: 1.0, alpha: 0.16).cgColor

            let label = NSTextField(labelWithString: message)
            label.font = NSFont.systemFont(ofSize: 12.5, weight: .medium)
            label.textColor = .white
            label.lineBreakMode = .byTruncatingMiddle
            label.translatesAutoresizingMaskIntoConstraints = false
            effect.addSubview(label)

            NSLayoutConstraint.activate([
                label.leadingAnchor.constraint(equalTo: effect.leadingAnchor, constant: 14),
                label.trailingAnchor.constraint(equalTo: effect.trailingAnchor, constant: -14),
                label.centerYAnchor.constraint(equalTo: effect.centerYAnchor)
            ])

            let textSize = label.intrinsicContentSize
            let width = min(max(textSize.width + 28, 100), 420)
            let height: CGFloat = 34
            effect.frame = NSRect(x: 0, y: 0, width: width, height: height)
            panel.contentView = effect

            let targetPoint = screenPoint ?? NSEvent.mouseLocation
            let screen = NSScreen.screens.first(where: { $0.frame.contains(targetPoint) }) ?? NSScreen.main
            let originX: CGFloat
            let originY: CGFloat
            if let point = screenPoint, let s = screen {
                originX = min(max(point.x - width / 2, s.frame.minX + 12), s.frame.maxX - width - 12)
                originY = min(max(point.y + 24, s.frame.minY + 24), s.frame.maxY - height - 24)
            } else if let s = screen {
                originX = s.frame.midX - width / 2
                originY = s.frame.minY + 96
            } else {
                originX = 400
                originY = 200
            }

            panel.setFrame(NSRect(x: originX, y: originY, width: width, height: height), display: true)
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            activeWindows.append(panel)

            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.12
                panel.animator().alphaValue = 1
            }

            DispatchQueue.main.asyncAfter(deadline: .now() + duration) {
                NSAnimationContext.runAnimationGroup({ ctx in
                    ctx.duration = 0.22
                    panel.animator().alphaValue = 0
                }, completionHandler: {
                    panel.orderOut(nil)
                    panel.contentView = nil
                    activeWindows.removeAll(where: { $0 === panel })
                })
            }
        }
    }
}
