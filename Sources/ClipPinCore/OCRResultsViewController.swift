import AppKit

/// The pin popover and capture panel use the same content. Each host owns its
/// window, keyboard focus and the lifetime of any highlights on the source image.
package final class OCRResultsViewController: NSViewController {
    private let result: OCRAnalysisResult
    private let width: CGFloat
    private let copyText: (String) -> Void
    private let openURL: (URL) -> Void
    private let setHighlights: ((Bool) -> Void)?
    private let close: () -> Void

    private let margin: CGFloat = 16
    private let headerHeight: CGFloat = 40
    private let rowHeight: CGFloat = 34
    private let maxHeight: CGFloat = 360
    private weak var textView: NSTextView?

    private var text: String {
        result.fullText.trimmingCharacters(in: .newlines)
    }

    private var hasText: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    package var contentSize: NSSize { view.frame.size }

    package init(
        result: OCRAnalysisResult,
        width: CGFloat = 400,
        onCopyText: @escaping (String) -> Void,
        onOpenURL: @escaping (URL) -> Void,
        onSetHighlights: ((Bool) -> Void)? = nil,
        onClose: @escaping () -> Void
    ) {
        self.result = result
        self.width = width
        copyText = onCopyText
        openURL = onOpenURL
        setHighlights = onSetHighlights
        close = onClose
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override package func loadView() {
        let root = OCRContentView()
        root.onEscape = close
        root.onCopy = { [weak self] in self?.copyPrimary() }
        let hasQR = !result.qrPayloads.isEmpty
        let codesHeight = rowHeight * CGFloat(min(result.qrPayloads.count, hasText ? 3 : 7))
        var y = headerHeight
        addHeader(to: root)
        addSeparator(to: root, at: y)
        if hasText {
            let bodyWidth = width - 2 * margin
            let body = makeTextView(width: bodyWidth)
            textView = body
            let available = maxHeight - headerHeight - codesHeight - (hasQR ? 8 : 0) - 26
            let frame = NSRect(x: margin, y: y + 11, width: bodyWidth, height: min(available, body.frame.height))
            root.addSubview(scrollView(for: body, frame: frame))
            y = frame.maxY + 15
        }
        if hasQR {
            if hasText { addSeparator(to: root, at: y) }
            let list = FlippedView(frame: NSRect(
                x: 0, y: 0, width: width - 2 * margin, height: rowHeight * CGFloat(result.qrPayloads.count)
            ))
            for (index, payload) in result.qrPayloads.enumerated() {
                addCode(payload, to: list, at: CGFloat(index) * rowHeight)
            }
            let frame = NSRect(x: margin, y: y + 4, width: list.frame.width, height: codesHeight)
            root.addSubview(scrollView(for: list, frame: frame))
            y = frame.maxY + 4
        } else if !hasText {
            let label = NSTextField(labelWithString: "未识别到文字或二维码")
            label.textColor = .secondaryLabelColor
            label.font = .systemFont(ofSize: 13)
            label.alignment = .center
            label.frame = NSRect(x: margin, y: y + 19, width: width - 2 * margin, height: 20)
            root.addSubview(label)
            y += 60
        }
        preferredContentSize = NSSize(width: width, height: ceil(y))
        root.setFrameSize(preferredContentSize)
        view = root
    }

    override package func viewDidAppear() {
        super.viewDidAppear()
        view.window?.makeFirstResponder(textView ?? view)
    }

    package func copyPrimary() {
        if hasText {
            copyText(text)
        } else if let payload = result.qrPayloads.first {
            copyText(payload)
        }
    }

    private func addHeader(to root: NSView) {
        let codes = result.qrPayloads.count
        let title = hasText ? "文字识别" : (codes > 0 ? "二维码" : "识别结果")
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 13, weight: .semibold)
        label.sizeToFit()
        label.setFrameOrigin(NSPoint(x: margin - 2, y: floor((headerHeight - label.frame.height) / 2)))
        root.addSubview(label)

        let count = hasText ? "\(text.count) 字" : (codes > 1 ? "\(codes) 个" : "")
        let counter = NSTextField(labelWithString: count)
        counter.font = .systemFont(ofSize: 11.5)
        counter.textColor = .secondaryLabelColor
        counter.sizeToFit()
        counter.setFrameOrigin(NSPoint(x: label.frame.maxX + 6, y: floor((headerHeight - counter.frame.height) / 2)))
        root.addSubview(counter)

        var right = width - 9
        func place(_ button: OCRButton, width: CGFloat) {
            button.frame = NSRect(x: right - width, y: 7, width: width, height: 26)
            root.addSubview(button)
            right -= width + 4
        }

        place(OCRButton(symbol: "xmark", help: "关闭 (Esc)") { [close] _ in close() }, width: 26)
        if hasText {
            let copy = OCRButton(title: "复制全文", help: "复制全部文字 (↩)") { [weak self] _ in
                self?.copyPrimary()
            }
            copy.contentTintColor = .controlAccentColor
            place(copy, width: 64)
        }
        if let setHighlights, !result.blocks.isEmpty {
            let toggle = OCRButton(title: "隐藏高亮", help: "隐藏贴图上的文字高亮") { button in
                let visible = button.state == .on
                setHighlights(visible)
                button.title = visible ? "隐藏高亮" : "显示高亮"
                button.toolTip = visible ? "隐藏贴图上的文字高亮" : "显示高亮，点按高亮文字可分段复制"
            }
            toggle.setButtonType(.toggle)
            toggle.state = .on
            place(toggle, width: 64)
        }
        counter.isHidden = counter.frame.maxX + 8 > right
    }

    private func addSeparator(to root: NSView, at y: CGFloat) {
        let line = NSBox(frame: NSRect(x: margin, y: y, width: width - 2 * margin, height: 1))
        line.boxType = .separator
        root.addSubview(line)
    }

    private func makeTextView(width: CGFloat) -> NSTextView {
        let body = OCRTextView(frame: NSRect(x: 0, y: 0, width: width, height: 20))
        body.isEditable = false
        body.isSelectable = true
        body.isRichText = false
        body.importsGraphics = false
        body.drawsBackground = false
        body.isVerticallyResizable = true
        body.isHorizontallyResizable = false
        body.textContainerInset = .zero
        body.textContainer?.lineFragmentPadding = 0
        body.textContainer?.widthTracksTextView = true
        body.autoresizingMask = [.width]
        body.onEscape = close
        body.onCopy = copyText
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 3.5
        body.textStorage?.setAttributedString(NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: 14),
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: paragraph
        ]))
        // Measure the actual text container so line wraps match the selectable text.
        if let manager = body.layoutManager, let container = body.textContainer {
            manager.ensureLayout(for: container)
            body.setFrameSize(NSSize(width: width, height: max(20, ceil(manager.usedRect(for: container).height))))
        }
        return body
    }

    private func scrollView(for document: NSView, frame: NSRect) -> NSScrollView {
        let scroll = NSScrollView(frame: frame)
        scroll.hasVerticalScroller = document.frame.height > frame.height
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.borderType = .noBorder
        scroll.drawsBackground = false
        scroll.documentView = document
        return scroll
    }

    private func addCode(_ payload: String, to list: NSView, at y: CGFloat) {
        let icon = NSImageView(frame: NSRect(x: 0, y: y + 9, width: 16, height: 16))
        icon.image = NSImage(systemSymbolName: "qrcode", accessibilityDescription: "二维码")
        icon.contentTintColor = .secondaryLabelColor
        list.addSubview(icon)

        var right = list.bounds.width
        func place(_ button: OCRButton) {
            right -= 28
            button.frame = NSRect(x: right, y: y + 4, width: 28, height: 26)
            list.addSubview(button)
        }
        place(OCRButton(symbol: "doc.on.doc", help: "复制二维码内容") { [copyText] _ in
            copyText(payload)
        })
        if let url = Self.webURL(for: payload) {
            place(OCRButton(symbol: "arrow.up.right.square", help: "在浏览器中打开链接") { [openURL] _ in
                openURL(url)
            })
        }

        let field = NSTextField(labelWithString: payload)
        field.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        field.isSelectable = true
        field.usesSingleLineMode = true
        field.lineBreakMode = .byTruncatingMiddle
        field.toolTip = payload
        field.frame = NSRect(x: 22, y: y + 8, width: right - 28, height: 18)
        list.addSubview(field)
    }

    static func webURL(for payload: String) -> URL? {
        guard let url = URL(string: payload.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = url.host, !host.isEmpty else { return nil }
        return url
    }
}

private class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

private final class OCRContentView: FlippedView {
    var onEscape: (() -> Void)?
    var onCopy: (() -> Void)?

    override var acceptsFirstResponder: Bool { true }
    override func cancelOperation(_ sender: Any?) { onEscape?() }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            onEscape?()
        } else if event.keyCode == 36 || event.keyCode == 76 {
            onCopy?()
        } else {
            super.keyDown(with: event)
        }
    }
}

private final class OCRTextView: NSTextView {
    var onEscape: (() -> Void)?
    var onCopy: ((String) -> Void)?

    override func copy(_ sender: Any?) {
        let selection = selectedRange()
        onCopy?(selection.length > 0 ? (string as NSString).substring(with: selection) : string)
    }

    override func cancelOperation(_ sender: Any?) {
        if selectedRange().length > 0 {
            setSelectedRange(NSRange(location: 0, length: 0))
        } else {
            onEscape?()
        }
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            cancelOperation(nil)
        } else if event.keyCode == 36 || event.keyCode == 76 {
            onCopy?(string)
        } else if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
                  event.charactersIgnoringModifiers?.lowercased() == "c" {
            copy(nil)
        } else {
            super.keyDown(with: event)
        }
    }
}

private final class OCRButton: NSButton {
    private let handler: (OCRButton) -> Void

    init(title: String = "", symbol: String? = nil, help: String, handler: @escaping (OCRButton) -> Void) {
        self.handler = handler
        super.init(frame: .zero)
        self.title = title
        bezelStyle = .accessoryBarAction
        showsBorderOnlyWhileMouseInside = true
        font = .systemFont(ofSize: 12.5, weight: .medium)
        contentTintColor = .secondaryLabelColor
        if let symbol {
            image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 12, weight: .medium))
            imagePosition = title.isEmpty ? .imageOnly : .imageLeading
        }
        toolTip = help
        if title.isEmpty { setAccessibilityLabel(help) }
        target = self
        action = #selector(invoke)
    }

    @objc private func invoke() { handler(self) }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}
