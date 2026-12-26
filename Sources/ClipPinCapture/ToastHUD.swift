import AppKit
import QuartzCore

public final class ToastHUD {
    private static var activeWindows: [NSPanel] = []

    public static func show(
        message: String,
        near screenPoint: CGPoint? = nil,
        duration: TimeInterval = 1.25
    ) {
        show(message: message, symbolName: nil, near: screenPoint, duration: duration)
    }

    public static func show(
        message: String,
        symbolName: String?,
        near screenPoint: CGPoint? = nil,
        duration: TimeInterval = 1.25
    ) {
        DispatchQueue.main.async {
            dismissExistingToastsQuickly()

            let effect = makeToastView(message: message, symbolName: symbolName)
            let width = effect.frame.width
            let height = effect.frame.height
            let panel = NSPanel(
                contentRect: NSRect(x: 0, y: 0, width: width, height: height),
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = true
            panel.ignoresMouseEvents = true
            panel.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 12)
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
            panel.contentView = effect

            let targetPoint = screenPoint ?? NSEvent.mouseLocation
            let screen = NSScreen.screens.first(where: { $0.frame.contains(targetPoint) })
                ?? NSScreen.main
                ?? NSScreen.screens.first

            let targetOrigin: CGPoint
            if let s = screen {
                let safe = CaptureGeometry.safeScreenFrame(for: s)
                let centeredX = round(safe.midX - width * 0.5)
                let clampedX = min(max(centeredX, safe.minX + 16), safe.maxX - width - 16)
                // Clean lower-center macOS HUD capsule placement inside safe visibleFrame
                // (flips to upper-center if `screenPoint` is near the bottom HUD zone).
                let lowerY = round(safe.minY + max(56, min(88, safe.height * 0.09)))
                let upperY = round(safe.maxY - height - 48)
                if let pt = screenPoint, abs(pt.y - lowerY) < 72 {
                    targetOrigin = CGPoint(x: clampedX, y: min(max(upperY, safe.minY + 16), safe.maxY - height - 16))
                } else {
                    targetOrigin = CGPoint(x: clampedX, y: min(max(lowerY, safe.minY + 16), safe.maxY - height - 16))
                }
            } else {
                targetOrigin = CGPoint(x: 420, y: 140)
            }

            let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            let targetFrame = NSRect(x: targetOrigin.x, y: targetOrigin.y, width: width, height: height)
            let startFrame = reduceMotion ? targetFrame : targetFrame.offsetBy(dx: 0, dy: -6)

            panel.setFrame(startFrame, display: true)
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            panel.invalidateShadow()
            activeWindows.append(panel)

            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = reduceMotion ? 0.08 : 0.16
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().alphaValue = 1.0
                if !reduceMotion {
                    panel.animator().setFrame(targetFrame, display: true)
                }
            }

            DispatchQueue.main.asyncAfter(deadline: .now() + duration) {
                guard activeWindows.contains(where: { $0 === panel }) else { return }
                let reduceOut = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
                let exitFrame = reduceOut ? targetFrame : targetFrame.offsetBy(dx: 0, dy: -4)
                NSAnimationContext.runAnimationGroup({ ctx in
                    ctx.duration = reduceOut ? 0.08 : 0.18
                    ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
                    panel.animator().alphaValue = 0
                    if !reduceOut {
                        panel.animator().setFrame(exitFrame, display: true)
                    }
                }, completionHandler: {
                    panel.orderOut(nil)
                    panel.contentView = nil
                    activeWindows.removeAll(where: { $0 === panel })
                })
            }
        }
    }

    static func makeToastView(message: String, symbolName: String? = nil) -> NSVisualEffectView {
        let height: CGFloat = 36
        let effect = ContinuousVisualEffectView(cornerRadius: height * 0.5)
        effect.material = .hudWindow
        effect.state = .active
        effect.blendingMode = .behindWindow
        effect.appearance = NSAppearance(named: .darkAqua)
        effect.fixedDarkBorderAlpha = 0.20

        let veil = NSView()
        veil.wantsLayer = true
        veil.layer?.backgroundColor = NSColor(srgbRed: 0.08, green: 0.09, blue: 0.12, alpha: 0.56).cgColor
        veil.translatesAutoresizingMaskIntoConstraints = false
        effect.addSubview(veil)

        let resolved = resolveSymbolAndTint(for: message, overrideSymbol: symbolName)
        let iconView = NSImageView()
        let config = NSImage.SymbolConfiguration(pointSize: 15.0, weight: .semibold)
        iconView.image = NSImage(systemSymbolName: resolved.symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(config)
        iconView.contentTintColor = resolved.tint
        iconView.translatesAutoresizingMaskIntoConstraints = false
        effect.addSubview(iconView)

        let label = NSTextField(labelWithString: message)
        label.font = NSFont.systemFont(ofSize: 13.5, weight: .medium)
        label.textColor = NSColor(white: 0.98, alpha: 1.0)
        label.lineBreakMode = .byTruncatingMiddle
        label.translatesAutoresizingMaskIntoConstraints = false
        effect.addSubview(label)

        NSLayoutConstraint.activate([
            veil.topAnchor.constraint(equalTo: effect.topAnchor),
            veil.bottomAnchor.constraint(equalTo: effect.bottomAnchor),
            veil.leadingAnchor.constraint(equalTo: effect.leadingAnchor),
            veil.trailingAnchor.constraint(equalTo: effect.trailingAnchor),

            iconView.leadingAnchor.constraint(equalTo: effect.leadingAnchor, constant: 16),
            iconView.centerYAnchor.constraint(equalTo: effect.centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 18),
            iconView.heightAnchor.constraint(equalToConstant: 18),

            label.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 8.5),
            label.trailingAnchor.constraint(equalTo: effect.trailingAnchor, constant: -18),
            label.centerYAnchor.constraint(equalTo: effect.centerYAnchor)
        ])

        let textSize = label.intrinsicContentSize
        let width = ceil(min(max(16 + 18 + 8.5 + textSize.width + 18, 136), 460))
        effect.frame = NSRect(x: 0, y: 0, width: width, height: height)
        effect.layoutSubtreeIfNeeded()
        return effect
    }

    private static func dismissExistingToastsQuickly() {
        guard !activeWindows.isEmpty else { return }
        let stale = activeWindows
        activeWindows.removeAll()
        for win in stale {
            win.orderOut(nil)
            win.contentView = nil
        }
    }

    private static func resolveSymbolAndTint(
        for message: String,
        overrideSymbol: String?
    ) -> (symbol: String, tint: NSColor) {
        if let overrideSymbol, !overrideSymbol.isEmpty {
            return (overrideSymbol, NSColor(srgbRed: 0.28, green: 0.88, blue: 0.52, alpha: 1.0))
        }
        if message.contains("失败") || message.contains("无法") || message.contains("错误") {
            return ("exclamationmark.triangle.fill", NSColor.systemOrange)
        }
        if message.contains("正在") || message.contains("识别") {
            return ("text.viewfinder", NSColor(srgbRed: 0.42, green: 0.78, blue: 1.0, alpha: 1.0))
        }
        if message.contains("已保存") {
            return ("checkmark.circle.fill", NSColor(srgbRed: 0.28, green: 0.88, blue: 0.52, alpha: 1.0))
        }
        return ("checkmark.circle.fill", NSColor(srgbRed: 0.28, green: 0.88, blue: 0.52, alpha: 1.0))
    }
}
