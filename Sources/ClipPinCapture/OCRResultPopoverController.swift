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

        let width: CGFloat = 484
        let height = Self.computeDynamicHeight(
            result: result,
            width: width,
            hasQR: hasQR,
            hasText: hasText
        )

        let panel = NSPanel(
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

        let iconSymbol = hasQR && !hasText ? "qrcode.viewfinder" : "text.viewfinder"
        let headerIcon = NSImageView()
        let symCfg = NSImage.SymbolConfiguration(pointSize: 14.5, weight: .semibold)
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
        stack.spacing = 9
        stack.translatesAutoresizingMaskIntoConstraints = false
        effect.addSubview(stack)

        if hasQR {
            let qrHeader = NSTextField(labelWithString: "二维码内容")
            qrHeader.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
            qrHeader.textColor = .secondaryLabelColor
            stack.addArrangedSubview(qrHeader)

            for payload in result.qrPayloads {
                let qrCard = AdaptiveOCRTextCardView(cornerRadius: 8)
                qrCard.translatesAutoresizingMaskIntoConstraints = false

                let qrIcon = NSImageView()
                qrIcon.image = NSImage(systemSymbolName: "qrcode", accessibilityDescription: nil)?
                    .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 12.0, weight: .medium))
                qrIcon.contentTintColor = .secondaryLabelColor
                qrIcon.translatesAutoresizingMaskIntoConstraints = false

                let field = NSTextField(string: payload)
                field.isEditable = false
                field.isSelectable = true
                field.isBordered = false
                field.isBezeled = false
                field.drawsBackground = false
                field.font = NSFont.monospacedSystemFont(ofSize: 11.0, weight: .regular)
                field.textColor = .labelColor
                field.lineBreakMode = .byTruncatingMiddle
                field.setContentHuggingPriority(.defaultLow, for: .horizontal)
                field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
                field.translatesAutoresizingMaskIntoConstraints = false

                let actionRow = NSStackView()
                actionRow.orientation = .horizontal
                actionRow.alignment = .centerY
                actionRow.spacing = 5
                actionRow.setContentHuggingPriority(.required, for: .horizontal)
                actionRow.setContentCompressionResistancePriority(.required, for: .horizontal)
                actionRow.translatesAutoresizingMaskIntoConstraints = false

                if let webURL = Self.parseOpenableWebURL(payload) {
                    let openQRBtn = OCRCapsuleButton(
                        title: "打开",
                        symbolName: "arrow.up.right.square",
                        isPrimaryAccent: false,
                        compact: true
                    ) { [weak self] in
                        NSWorkspace.shared.open(webURL)
                        self?.close()
                    }
                    openQRBtn.heightAnchor.constraint(equalToConstant: 24).isActive = true
                    openQRBtn.widthAnchor.constraint(equalToConstant: 56).isActive = true
                    actionRow.addArrangedSubview(openQRBtn)
                }

                let copyQRBtn = OCRCapsuleButton(
                    title: "复制",
                    symbolName: "doc.on.doc",
                    isPrimaryAccent: false,
                    compact: true
                ) {
                    PasteboardService.shared.copyTextToClipboard(payload, recordInHistory: false)
                    ToastHUD.show(message: "已复制二维码内容")
                }
                copyQRBtn.heightAnchor.constraint(equalToConstant: 24).isActive = true
                copyQRBtn.widthAnchor.constraint(equalToConstant: 56).isActive = true
                actionRow.addArrangedSubview(copyQRBtn)

                qrCard.addSubview(qrIcon)
                qrCard.addSubview(field)
                qrCard.addSubview(actionRow)

                NSLayoutConstraint.activate([
                    qrCard.heightAnchor.constraint(equalToConstant: 34),
                    qrIcon.leadingAnchor.constraint(equalTo: qrCard.leadingAnchor, constant: 10),
                    qrIcon.centerYAnchor.constraint(equalTo: qrCard.centerYAnchor),
                    qrIcon.widthAnchor.constraint(equalToConstant: 14),
                    qrIcon.heightAnchor.constraint(equalToConstant: 14),

                    field.leadingAnchor.constraint(equalTo: qrIcon.trailingAnchor, constant: 7),
                    field.centerYAnchor.constraint(equalTo: qrCard.centerYAnchor),
                    field.trailingAnchor.constraint(equalTo: actionRow.leadingAnchor, constant: -8),

                    actionRow.trailingAnchor.constraint(equalTo: qrCard.trailingAnchor, constant: -5),
                    actionRow.centerYAnchor.constraint(equalTo: qrCard.centerYAnchor)
                ])

                stack.addArrangedSubview(qrCard)
                qrCard.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
            }
        }

        if hasText {
            let textHeader = NSTextField(labelWithString: "识别文字（可直接划词选中复制）")
            textHeader.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
            textHeader.textColor = .secondaryLabelColor
            stack.addArrangedSubview(textHeader)

            let textCard = AdaptiveOCRTextCardView(cornerRadius: 9)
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
            textView.textContainerInset = NSSize(width: 9, height: 9)
            textView.textContainer?.lineFragmentPadding = 2
            let para = NSMutableParagraphStyle()
            para.lineSpacing = 2.5
            textView.defaultParagraphStyle = para
            textView.typingAttributes = [
                .font: NSFont.systemFont(ofSize: 13),
                .foregroundColor: NSColor.labelColor,
                .paragraphStyle: para
            ]
            textView.string = result.fullText
            textView.font = NSFont.systemFont(ofSize: 13)
            textView.textColor = .labelColor
            if let storage = textView.textStorage, storage.length > 0 {
                storage.addAttribute(.paragraphStyle, value: para, range: NSRange(location: 0, length: storage.length))
            }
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
            textCard.heightAnchor.constraint(greaterThanOrEqualToConstant: 58).isActive = true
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

        let doneBtn = OCRCapsuleButton(
            title: "关闭 (ESC)",
            symbolName: nil,
            isPrimaryAccent: false,
            compact: false
        ) { [weak self] in
            self?.close()
        }
        doneBtn.widthAnchor.constraint(equalToConstant: 92).isActive = true
        doneBtn.heightAnchor.constraint(equalToConstant: 28).isActive = true
        footer.addArrangedSubview(doneBtn)

        let primaryCopyAction: (() -> Void)?
        if hasText {
            let fullText = result.fullText
            let copyAllBtn = OCRCapsuleButton(
                title: "复制全部文字",
                symbolName: "doc.on.doc",
                isPrimaryAccent: true,
                compact: false
            ) {
                PasteboardService.shared.copyTextToClipboard(fullText, recordInHistory: false)
                ToastHUD.show(message: "已复制全部文字")
            }
            copyAllBtn.widthAnchor.constraint(equalToConstant: 122).isActive = true
            copyAllBtn.heightAnchor.constraint(equalToConstant: 28).isActive = true
            footer.addArrangedSubview(copyAllBtn)
            primaryCopyAction = {
                PasteboardService.shared.copyTextToClipboard(fullText, recordInHistory: false)
                ToastHUD.show(message: "已复制全部文字")
            }
        } else if let firstQR = result.qrPayloads.first {
            let copyQRBtn = OCRCapsuleButton(
                title: "复制二维码",
                symbolName: "doc.on.doc",
                isPrimaryAccent: true,
                compact: false
            ) {
                PasteboardService.shared.copyTextToClipboard(firstQR, recordInHistory: false)
                ToastHUD.show(message: "已复制二维码内容")
            }
            copyQRBtn.widthAnchor.constraint(equalToConstant: 112).isActive = true
            copyQRBtn.heightAnchor.constraint(equalToConstant: 28).isActive = true
            footer.addArrangedSubview(copyQRBtn)
            primaryCopyAction = {
                PasteboardService.shared.copyTextToClipboard(firstQR, recordInHistory: false)
                ToastHUD.show(message: "已复制二维码内容")
            }
        } else {
            primaryCopyAction = nil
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
            footer.bottomAnchor.constraint(equalTo: effect.bottomAnchor, constant: -13)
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
            if (event.keyCode == 36 || event.keyCode == 76), let primaryCopyAction {
                primaryCopyAction()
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

    private static func parseOpenableWebURL(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              (scheme == "http" || scheme == "https"),
              let host = url.host,
              !host.isEmpty else {
            return nil
        }
        return url
    }

    private static func computeDynamicHeight(
        result: OCRAnalysisResult,
        width: CGFloat,
        hasQR: Bool,
        hasText: Bool
    ) -> CGFloat {
        // Fixed outer vertical chrome: top header (15 + 17 + 12 = 44) + bottom footer (12 + 28 + 13 = 53) = 97pt
        let outerChrome: CGFloat = 97

        if !hasQR && !hasText {
            return 152
        }

        var contentH: CGFloat = 0
        if hasQR {
            let qrCount = CGFloat(max(1, result.qrPayloads.count))
            // "二维码内容" label (~15pt) + 9pt gap + N * 34pt cards + (N-1) * 9pt gaps
            contentH += 15 + 9 + qrCount * 34 + max(0, qrCount - 1) * 9
            if hasText {
                contentH += 9
            }
        }

        if hasText {
            let availTextW = max(180, width - 32 - 26)
            let para = NSMutableParagraphStyle()
            para.lineSpacing = 2.5
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 13),
                .paragraphStyle: para
            ]
            let bounding = (result.fullText as NSString).boundingRect(
                with: NSSize(width: availTextW, height: 2400),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: attrs
            )
            // 9pt top + 9pt bottom container inset + 2pt card border + 6pt optical breathing room
            let textCardH = min(max(ceil(bounding.height) + 26, 62), 236)
            // "识别文字" label (~15pt) + 9pt gap + textCardH
            contentH += 15 + 9 + textCardH
        }

        let rawTotal = outerChrome + contentH
        if hasQR && hasText {
            return min(max(rawTotal, 248), 384)
        } else if hasText {
            return min(max(rawTotal, 196), 384)
        } else {
            return min(max(rawTotal, 162), 320)
        }
    }
}

private final class AdaptiveOCRTextCardView: NSView {
    private let radius: CGFloat

    init(frame frameRect: NSRect = .zero, cornerRadius: CGFloat = 8) {
        self.radius = cornerRadius
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = cornerRadius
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
            layer?.backgroundColor = NSColor(srgbRed: 0.09, green: 0.10, blue: 0.12, alpha: 0.84).cgColor
            layer?.borderColor = NSColor.white.withAlphaComponent(0.16).cgColor
        } else {
            layer?.backgroundColor = NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.92).cgColor
            layer?.borderColor = NSColor.black.withAlphaComponent(0.11).cgColor
        }
    }
}

private final class OCRCapsuleButton: NSControl {
    private let isPrimaryAccent: Bool
    private let compact: Bool
    private let onClick: () -> Void
    private let iconView = NSImageView()
    private let titleField = NSTextField(labelWithString: "")
    private var trackingRef: NSTrackingArea?
    private var isHovered = false
    private var isPressed = false

    init(
        title: String,
        symbolName: String?,
        isPrimaryAccent: Bool,
        compact: Bool,
        onClick: @escaping () -> Void
    ) {
        self.isPrimaryAccent = isPrimaryAccent
        self.compact = compact
        self.onClick = onClick
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = compact ? 6 : 7
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true

        let row = NSStackView()
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = compact ? 3.5 : 5
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)

        if let symbolName {
            let cfg = NSImage.SymbolConfiguration(pointSize: compact ? 10.5 : 11.5, weight: .semibold)
            iconView.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
                .withSymbolConfiguration(cfg)
            iconView.translatesAutoresizingMaskIntoConstraints = false
            row.addArrangedSubview(iconView)
        }

        titleField.stringValue = title
        titleField.font = NSFont.systemFont(
            ofSize: compact ? 11.0 : 12.0,
            weight: isPrimaryAccent ? .semibold : .medium
        )
        titleField.translatesAutoresizingMaskIntoConstraints = false
        row.addArrangedSubview(titleField)

        NSLayoutConstraint.activate([
            row.centerXAnchor.constraint(equalTo: centerXAnchor),
            row.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])

        updateAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingRef = area
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateAppearance()
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        updateAppearance()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        isPressed = false
        updateAppearance()
    }

    override func mouseDown(with event: NSEvent) {
        isPressed = true
        updateAppearance()
    }

    override func mouseUp(with event: NSEvent) {
        let inside = bounds.contains(convert(event.locationInWindow, from: nil))
        isPressed = false
        updateAppearance()
        if inside {
            onClick()
        }
    }

    override func isAccessibilityElement() -> Bool {
        true
    }

    override func accessibilityRole() -> NSAccessibility.Role? {
        .button
    }

    override func accessibilityLabel() -> String? {
        titleField.stringValue
    }

    override func accessibilityPerformPress() -> Bool {
        guard isEnabled else { return false }
        onClick()
        return true
    }

    private func updateAppearance() {
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        if isPrimaryAccent {
            let alpha: CGFloat = isPressed ? 0.80 : (isHovered ? 0.90 : 1.0)
            let accent = NSColor.controlAccentColor.usingColorSpace(.sRGB)
                ?? NSColor(srgbRed: 0.04, green: 0.52, blue: 1.0, alpha: 1.0)
            layer?.backgroundColor = accent.withAlphaComponent(alpha).cgColor
            layer?.borderWidth = 0
            titleField.textColor = .white
            iconView.contentTintColor = .white
        } else if isDark {
            let alpha: CGFloat = isPressed ? 0.22 : (isHovered ? 0.16 : 0.10)
            layer?.backgroundColor = NSColor.white.withAlphaComponent(alpha).cgColor
            layer?.borderWidth = 0.5
            layer?.borderColor = NSColor.white.withAlphaComponent(0.15).cgColor
            let fg = NSColor(white: 0.92, alpha: 1.0)
            titleField.textColor = fg
            iconView.contentTintColor = fg
        } else if compact {
            // Compact inline pill button inside bright white QR card
            let fill: NSColor = isPressed
                ? NSColor(srgbRed: 0.86, green: 0.88, blue: 0.92, alpha: 1.0)
                : (isHovered
                    ? NSColor(srgbRed: 0.90, green: 0.92, blue: 0.95, alpha: 1.0)
                    : NSColor(srgbRed: 0.94, green: 0.95, blue: 0.97, alpha: 1.0))
            layer?.backgroundColor = fill.cgColor
            layer?.borderWidth = 0.5
            layer?.borderColor = NSColor.black.withAlphaComponent(0.12).cgColor
            let fg = NSColor(white: 0.16, alpha: 1.0)
            titleField.textColor = fg
            iconView.contentTintColor = fg
        } else {
            // Footer secondary pill button over `.popover` vibrancy glass: crisp elevated white surface
            let alpha: CGFloat = isPressed ? 0.64 : (isHovered ? 0.96 : 0.88)
            layer?.backgroundColor = NSColor.white.withAlphaComponent(alpha).cgColor
            layer?.borderWidth = 0.5
            layer?.borderColor = NSColor.black.withAlphaComponent(0.14).cgColor
            let fg = NSColor(white: 0.14, alpha: 1.0)
            titleField.textColor = fg
            iconView.contentTintColor = fg
        }
    }
}
