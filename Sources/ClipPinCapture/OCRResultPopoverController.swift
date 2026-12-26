import AppKit
import ClipPinCore

final class OCRResultPopoverController: NSObject {
    private var panel: NSPanel?
    private var keyMonitor: Any?
    var onClose: (() -> Void)?

    var isVisible: Bool {
        panel?.isVisible ?? false
    }

    var window: NSWindow? {
        panel
    }

    func show(result: OCRAnalysisResult, anchorRect: CGRect, onScreen screen: NSScreen) {
        close()

        let hasQR = !result.qrPayloads.isEmpty
        let trimmedText = result.fullText.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasText = !trimmedText.isEmpty

        let width: CGFloat = 396
        let height: CGFloat = hasQR && hasText ? 372 : (hasQR ? 216 : (hasText ? 312 : 156))

        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: width, height: height),
            styleMask: [.titled, .closable, .fullSizeContentView, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        // Strictly above `.screenSaver` (1000) so OCR popover never hides behind capture overlay!
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 8)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.standardWindowButton(.closeButton)?.isHidden = true
        panel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        panel.standardWindowButton(.zoomButton)?.isHidden = true

        let effect = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        effect.material = .popover
        effect.state = .active
        effect.blendingMode = .behindWindow
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 14
        effect.layer?.cornerCurve = .continuous
        effect.layer?.masksToBounds = true
        effect.layer?.borderWidth = 0.75
        effect.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.45).cgColor
        panel.contentView = effect

        let iconSymbol = hasQR && !hasText ? "qrcode.viewfinder" : "text.viewfinder"
        let headerIcon = NSImageView()
        let symCfg = NSImage.SymbolConfiguration(pointSize: 14, weight: .semibold)
        headerIcon.image = NSImage(systemSymbolName: iconSymbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(symCfg)
        headerIcon.contentTintColor = .controlAccentColor
        headerIcon.translatesAutoresizingMaskIntoConstraints = false
        effect.addSubview(headerIcon)

        let titleStr = hasQR && hasText ? "文字与二维码识别" : (hasQR ? "识别到二维码" : "OCR 文字识别")
        let headerTitle = NSTextField(labelWithString: titleStr)
        headerTitle.font = NSFont.systemFont(ofSize: 13.5, weight: .semibold)
        headerTitle.textColor = .labelColor
        headerTitle.translatesAutoresizingMaskIntoConstraints = false
        effect.addSubview(headerTitle)

        if hasText {
            let countBadge = NSTextField(labelWithString: "\(trimmedText.count) 字")
            countBadge.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)
            countBadge.textColor = .secondaryLabelColor
            countBadge.translatesAutoresizingMaskIntoConstraints = false
            effect.addSubview(countBadge)
            NSLayoutConstraint.activate([
                countBadge.leadingAnchor.constraint(equalTo: headerTitle.trailingAnchor, constant: 8),
                countBadge.centerYAnchor.constraint(equalTo: headerTitle.centerYAnchor)
            ])
        }

        let closeButton = NSButton(
            image: NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "关闭") ?? NSImage(),
            target: self,
            action: #selector(handleClose)
        )
        closeButton.isBordered = false
        closeButton.contentTintColor = .secondaryLabelColor
        closeButton.translatesAutoresizingMaskIntoConstraints = false
        effect.addSubview(closeButton)

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        effect.addSubview(stack)

        if hasQR {
            let qrHeader = NSTextField(labelWithString: "二维码内容")
            qrHeader.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
            qrHeader.textColor = .secondaryLabelColor
            stack.addArrangedSubview(qrHeader)

            for payload in result.qrPayloads {
                let row = NSStackView()
                row.orientation = .horizontal
                row.alignment = .centerY
                row.spacing = 8
                row.translatesAutoresizingMaskIntoConstraints = false

                let field = NSTextField(string: payload)
                field.isEditable = false
                field.isSelectable = true
                field.isBordered = true
                field.isBezeled = true
                field.bezelStyle = .roundedBezel
                field.font = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular)
                field.lineBreakMode = .byTruncatingMiddle
                field.setContentHuggingPriority(.defaultLow, for: .horizontal)
                row.addArrangedSubview(field)

                let copyQRBtn = CopyPayloadButton(title: "复制", payload: payload, toastMessage: "已复制二维码内容")
                copyQRBtn.bezelStyle = .rounded
                copyQRBtn.controlSize = .small
                copyQRBtn.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
                copyQRBtn.setContentHuggingPriority(.required, for: .horizontal)
                row.addArrangedSubview(copyQRBtn)

                stack.addArrangedSubview(row)
                row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
            }
        }

        if hasText {
            let textHeader = NSTextField(labelWithString: "识别文字（可直接划词选中复制）")
            textHeader.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
            textHeader.textColor = .secondaryLabelColor
            stack.addArrangedSubview(textHeader)

            let textCard = AdaptiveOCRTextCardView()
            textCard.translatesAutoresizingMaskIntoConstraints = false

            let scroll = NSScrollView()
            scroll.hasVerticalScroller = true
            scroll.autohidesScrollers = true
            scroll.borderType = .noBorder
            scroll.drawsBackground = false
            scroll.translatesAutoresizingMaskIntoConstraints = false

            let textView = NSTextView()
            textView.isEditable = false
            textView.isSelectable = true
            textView.isRichText = false
            textView.drawsBackground = false
            textView.font = NSFont.systemFont(ofSize: 13)
            textView.textColor = .labelColor
            textView.textContainerInset = NSSize(width: 8, height: 8)
            textView.string = result.fullText
            textView.isVerticallyResizable = true
            textView.isHorizontallyResizable = false
            textView.autoresizingMask = [.width]
            scroll.documentView = textView

            textCard.addSubview(scroll)
            NSLayoutConstraint.activate([
                scroll.topAnchor.constraint(equalTo: textCard.topAnchor, constant: 1),
                scroll.bottomAnchor.constraint(equalTo: textCard.bottomAnchor, constant: -1),
                scroll.leadingAnchor.constraint(equalTo: textCard.leadingAnchor, constant: 1),
                scroll.trailingAnchor.constraint(equalTo: textCard.trailingAnchor, constant: -1)
            ])

            stack.addArrangedSubview(textCard)
            textCard.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
            textCard.heightAnchor.constraint(greaterThanOrEqualToConstant: 124).isActive = true
            textCard.setContentHuggingPriority(.defaultLow, for: .vertical)
        } else if !hasQR {
            let emptyLabel = NSTextField(labelWithString: "未识别到文字或二维码")
            emptyLabel.font = NSFont.systemFont(ofSize: 13, weight: .regular)
            emptyLabel.textColor = .secondaryLabelColor
            emptyLabel.alignment = .center
            emptyLabel.translatesAutoresizingMaskIntoConstraints = false
            stack.addArrangedSubview(emptyLabel)
            emptyLabel.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }

        let footer = NSStackView()
        footer.orientation = .horizontal
        footer.alignment = .centerY
        footer.spacing = 8
        footer.translatesAutoresizingMaskIntoConstraints = false
        effect.addSubview(footer)

        let doneBtn = NSButton(title: "关闭 (ESC)", target: self, action: #selector(handleClose))
        doneBtn.bezelStyle = .rounded
        footer.addArrangedSubview(doneBtn)

        if hasText {
            let copyAllBtn = CopyPayloadButton(title: "复制全部文字", payload: result.fullText, toastMessage: "已复制全部文字")
            copyAllBtn.bezelStyle = .rounded
            copyAllBtn.bezelColor = .controlAccentColor
            copyAllBtn.keyEquivalent = "\r"
            footer.addArrangedSubview(copyAllBtn)
        } else if let firstQR = result.qrPayloads.first {
            let copyQRBtn = CopyPayloadButton(title: "复制二维码", payload: firstQR, toastMessage: "已复制二维码内容")
            copyQRBtn.bezelStyle = .rounded
            copyQRBtn.bezelColor = .controlAccentColor
            copyQRBtn.keyEquivalent = "\r"
            footer.addArrangedSubview(copyQRBtn)
        }

        NSLayoutConstraint.activate([
            headerIcon.topAnchor.constraint(equalTo: effect.topAnchor, constant: 15),
            headerIcon.leadingAnchor.constraint(equalTo: effect.leadingAnchor, constant: 16),
            headerIcon.widthAnchor.constraint(equalToConstant: 16),
            headerIcon.heightAnchor.constraint(equalToConstant: 16),

            headerTitle.centerYAnchor.constraint(equalTo: headerIcon.centerYAnchor),
            headerTitle.leadingAnchor.constraint(equalTo: headerIcon.trailingAnchor, constant: 6),

            closeButton.centerYAnchor.constraint(equalTo: headerTitle.centerYAnchor),
            closeButton.trailingAnchor.constraint(equalTo: effect.trailingAnchor, constant: -14),
            closeButton.widthAnchor.constraint(equalToConstant: 20),
            closeButton.heightAnchor.constraint(equalToConstant: 20),

            stack.topAnchor.constraint(equalTo: headerTitle.bottomAnchor, constant: 12),
            stack.leadingAnchor.constraint(equalTo: effect.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: effect.trailingAnchor, constant: -16),
            stack.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -12),

            footer.trailingAnchor.constraint(equalTo: effect.trailingAnchor, constant: -16),
            footer.bottomAnchor.constraint(equalTo: effect.bottomAnchor, constant: -12)
        ])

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
            return event
        }
    }

    @objc private func handleClose() {
        close()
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
        }
        if wasOpen {
            onClose?()
        }
    }
}

private final class CopyPayloadButton: NSButton {
    private let payload: String
    private let toastMessage: String

    init(title: String, payload: String, toastMessage: String) {
        self.payload = payload
        self.toastMessage = toastMessage
        super.init(frame: .zero)
        self.title = title
        self.target = self
        self.action = #selector(copyAction)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc private func copyAction() {
        PasteboardService.shared.copyTextToClipboard(payload, recordInHistory: false)
        ToastHUD.show(message: toastMessage)
    }
}

private final class AdaptiveOCRTextCardView: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.cornerCurve = .continuous
        layer?.borderWidth = 0.75
        updateColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    private func updateColors() {
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        if isDark {
            layer?.backgroundColor = NSColor(srgbRed: 0.09, green: 0.10, blue: 0.12, alpha: 0.82).cgColor
            layer?.borderColor = NSColor.white.withAlphaComponent(0.16).cgColor
        } else {
            layer?.backgroundColor = NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.90).cgColor
            layer?.borderColor = NSColor.black.withAlphaComponent(0.12).cgColor
        }
    }
}
