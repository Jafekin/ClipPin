import AppKit
import ClipPinCore

final class OCRResultPopoverController: NSObject {
    private var panel: NSPanel?
    private var keyMonitor: Any?
    var onClose: (() -> Void)?

    var isVisible: Bool {
        panel?.isVisible ?? false
    }

    func show(result: OCRAnalysisResult, anchorRect: CGRect, onScreen screen: NSScreen) {
        close()

        let hasQR = !result.qrPayloads.isEmpty
        let hasText = !result.fullText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        let width: CGFloat = 380
        let height: CGFloat = hasQR && hasText ? 360 : (hasQR ? 210 : (hasText ? 300 : 150))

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
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 5)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        panel.standardWindowButton(.zoomButton)?.isHidden = true

        let effect = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        effect.material = .hudWindow
        effect.state = .active
        effect.blendingMode = .behindWindow
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 13
        effect.layer?.cornerCurve = .continuous
        effect.layer?.masksToBounds = true
        effect.layer?.borderWidth = 0.5
        effect.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.35).cgColor
        panel.contentView = effect

        let headerTitle = NSTextField(labelWithString: hasQR && hasText ? "识别结果（文字 & 二维码）" : (hasQR ? "识别到二维码" : "OCR 文字识别"))
        headerTitle.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        headerTitle.textColor = .labelColor
        headerTitle.translatesAutoresizingMaskIntoConstraints = false
        effect.addSubview(headerTitle)

        let closeButton = NSButton(image: NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "关闭") ?? NSImage(), target: self, action: #selector(handleClose))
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

                let copyQRBtn = CopyPayloadButton(title: "复制二维码", payload: payload, toastMessage: "已复制二维码内容")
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
            let textHeader = NSTextField(labelWithString: "识别文字（可直接选中复制）")
            textHeader.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
            textHeader.textColor = .secondaryLabelColor
            stack.addArrangedSubview(textHeader)

            let scroll = NSScrollView()
            scroll.hasVerticalScroller = true
            scroll.autohidesScrollers = true
            scroll.borderType = .noBorder
            scroll.drawsBackground = true
            scroll.backgroundColor = NSColor.textBackgroundColor.withAlphaComponent(0.75)
            scroll.wantsLayer = true
            scroll.layer?.cornerRadius = 8
            scroll.layer?.cornerCurve = .continuous
            scroll.layer?.borderWidth = 0.5
            scroll.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.45).cgColor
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

            stack.addArrangedSubview(scroll)
            scroll.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
            scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 120).isActive = true
            scroll.setContentHuggingPriority(.defaultLow, for: .vertical)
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

        if hasText {
            let copyAllBtn = CopyPayloadButton(title: "复制全部文字", payload: result.fullText, toastMessage: "已复制全部文字")
            copyAllBtn.bezelStyle = .rounded
            copyAllBtn.keyEquivalent = "\r"
            footer.addArrangedSubview(copyAllBtn)
        }

        if let firstQR = result.qrPayloads.first, !hasText {
            let copyQRBtn = CopyPayloadButton(title: "复制二维码", payload: firstQR, toastMessage: "已复制二维码内容")
            copyQRBtn.bezelStyle = .rounded
            copyQRBtn.keyEquivalent = "\r"
            footer.addArrangedSubview(copyQRBtn)
        }

        let doneBtn = NSButton(title: "关闭", target: self, action: #selector(handleClose))
        doneBtn.bezelStyle = .rounded
        footer.addArrangedSubview(doneBtn)

        NSLayoutConstraint.activate([
            headerTitle.topAnchor.constraint(equalTo: effect.topAnchor, constant: 14),
            headerTitle.leadingAnchor.constraint(equalTo: effect.leadingAnchor, constant: 16),

            closeButton.centerYAnchor.constraint(equalTo: headerTitle.centerYAnchor),
            closeButton.trailingAnchor.constraint(equalTo: effect.trailingAnchor, constant: -12),
            closeButton.widthAnchor.constraint(equalToConstant: 20),
            closeButton.heightAnchor.constraint(equalToConstant: 20),

            stack.topAnchor.constraint(equalTo: headerTitle.bottomAnchor, constant: 12),
            stack.leadingAnchor.constraint(equalTo: effect.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: effect.trailingAnchor, constant: -16),
            stack.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -12),

            footer.trailingAnchor.constraint(equalTo: effect.trailingAnchor, constant: -16),
            footer.bottomAnchor.constraint(equalTo: effect.bottomAnchor, constant: -12)
        ])

        // Smart placement beside anchor selection without clipping off-screen.
        let sFrame = screen.visibleFrame
        var originX = anchorRect.maxX + 12
        if originX + width > sFrame.maxX - 8 {
            originX = anchorRect.minX - width - 12
        }
        if originX < sFrame.minX + 8 {
            originX = max(sFrame.minX + 8, min(anchorRect.midX - width / 2, sFrame.maxX - width - 8))
        }
        var originY = anchorRect.maxY - height
        originY = min(max(originY, sFrame.minY + 12), sFrame.maxY - height - 12)

        panel.setFrame(NSRect(x: round(originX), y: round(originY), width: width, height: height), display: true)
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
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
        if let p = panel {
            p.orderOut(nil)
            p.contentView = nil
            panel = nil
        }
        onClose?()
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
