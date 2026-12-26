import AppKit
import ClipPinCore
import Foundation

// MARK: - Right Preview Inspector Pane

final class ClipboardPreviewPaneView: NSView {
    var onPinToDesktop: (() -> Void)?
    var onTogglePinList: (() -> Void)?
    var onPaste: (() -> Void)?
    var onDelete: (() -> Void)?
    var onCopyOCRText: (() -> Void)?
    var onRevealInFinder: ((ClipboardFileSummary) -> Void)?
    var onOpenURL: ((URL) -> Void)?
    var onCopyColorValue: ((String) -> Void)?
    var onCopyTransformedJSON: ((_ outputText: String, _ toastMessage: String) -> Void)?

    private let leftDivider = ClipboardHairlineView()

    // Header bar (type badge + summary + contextual pill + icon toolbar)
    private let toolbarView = NSView()
    private let headerDivider = ClipboardHairlineView()
    private let typeBadgeBox = NSView()
    private let typeBadgeIcon = NSImageView()
    private let typeBadgeLabel = NSTextField(labelWithString: "")
    private let headerSummaryLabel = NSTextField(labelWithString: "")

    private let contextualActionPill = ClipboardActionPillButton()
    private let pinToDesktopButton: ClipboardIconButton
    private let pinToListButton: ClipboardIconButton
    private let pasteButton: ClipboardIconButton
    private let deleteButton: ClipboardIconButton

    // Main content switching stage
    private let contentArea = NSView()

    // 1) Prose / Code text preview
    private let textContainerBox = NSView()
    private let textScrollView = NSScrollView()
    private let textView = ClipboardCodeSafeTextView()
    private var isCodeStyledText = false
    private var activeCodeSourceText: String?
    private var activeCodeLanguageBadge: String?
    private var activeSearchQuery: String = ""

    // 2) Image + OCR preview
    private let imagePreviewContainer = NSView()
    private let imageStageBox = NSView()
    private let previewImageView = ClipboardFittedImagePreviewView()
    private let ocrBox = NSView()
    private let ocrHeaderLabel = NSTextField(labelWithString: "图中识别文字")
    private let ocrScrollView = NSScrollView()
    private let ocrTextView = NSTextView()

    // 3) Color preview card
    private let colorPreviewContainer = NSView()
    private let colorHeroSwatch = ClipboardColorSwatchView()
    private let colorHeroHexLabel = NSTextField(labelWithString: "")
    private let colorHeroSubLabel = NSTextField(labelWithString: "")
    private let colorSpecsStack = NSStackView()
    private var colorSpecRowViews: [ClipboardColorSpecRowView] = []

    // 4) URL preview card
    private let urlPreviewContainer = NSView()
    private let urlCardBox = NSView()
    private let urlGlobeIconBox = NSView()
    private let urlGlobeIconView = NSImageView()
    private let urlHostLabel = NSTextField(labelWithString: "")
    private let urlSecurityPillBox = NSView()
    private let urlSecurityDot = NSView()
    private let urlSecurityLabel = NSTextField(labelWithString: "")
    private var urlHostSpecRow: ClipboardColorSpecRowView!
    private var urlPathSpecRow: ClipboardColorSpecRowView!
    private let urlFullBox = NSView()
    private let urlFullHeaderLabel = NSTextField(labelWithString: "完整链接")
    private let urlFullStringTextView = ClipboardCodeSafeTextView()
    private let urlFullScrollView = NSScrollView()
    private var currentURLIsHTTPS = true

    // 5) File preview card + file list
    private let filePreviewContainer = NSView()
    private let fileImageStageBox = NSView()
    private let filePreviewImageView = ClipboardFittedImagePreviewView()
    private let fileListScrollView = NSScrollView()
    private let fileListStack = NSStackView()
    private var fileListTopToImageConstraint: NSLayoutConstraint!
    private var fileListTopToEdgeConstraint: NSLayoutConstraint!

    // 5b) Unix Epoch Timestamp preview card
    private let timestampPreviewContainer = NSView()
    private let timestampHeroCardBox = NSView()
    private let timestampIconBox = NSView()
    private let timestampIconView = NSImageView()
    private let timestampLocalHeroLabel = NSTextField(labelWithString: "")
    private let timestampRelativeSubLabel = NSTextField(labelWithString: "")
    private let timestampCopyISOPill = ClipboardActionPillButton()
    private let timestampSpecsStack = NSStackView()
    private var timestampSpecRows: [ClipboardColorSpecRowView] = []
    private var timestampISOHandler: (() -> Void)?

    // 5c) Offline JWT Token preview card
    private let jwtPreviewContainer = NSView()
    private let jwtStatusCardBox = NSView()
    private let jwtIconBox = NSView()
    private let jwtIconView = NSImageView()
    private let jwtClaimsSummaryLabel = NSTextField(labelWithString: "")
    private let jwtExpPillBox = NSView()
    private let jwtExpDot = NSView()
    private let jwtExpLabel = NSTextField(labelWithString: "")
    private let jwtCodeBox = NSView()
    private let jwtScrollView = NSScrollView()
    private let jwtTextView = ClipboardCodeSafeTextView()
    private var activeParsedJWT: ClipboardParsedJWT?
    private var currentJWTExpState: ClipboardParsedJWT.ExpirationState = .none

    // 6) Empty state
    private let emptyStateView = NSView()
    private let emptyIconBadgeBox = NSView()
    private let emptyIconView = NSImageView()
    private let emptyLabel = NSTextField(labelWithString: "暂无可预览内容")
    private let emptySubtitleLabel = NSTextField(wrappingLabelWithString: "")

    // Metadata footer
    private let footerDivider = ClipboardHairlineView()
    private let footerView = NSView()
    private let appIconView = NSImageView()
    private let appValueLabel = NSTextField(labelWithString: "未知应用")
    private let firstCopiedValueLabel = NSTextField(labelWithString: "—")
    private let lastCopiedValueLabel = NSTextField(labelWithString: "—")
    private let copyCountValueLabel = NSTextField(labelWithString: "0")
    private let rightMetaDetailLabel = NSTextField(labelWithString: "")

    private var imageStageBottomToContainerConstraint: NSLayoutConstraint!
    private var imageStageBottomToOCRConstraint: NSLayoutConstraint!
    private var contextualActionHandler: (() -> Void)?

    override init(frame frameRect: NSRect) {
        pinToDesktopButton = ClipboardIconButton(
            symbolName: "rectangle.on.rectangle",
            tooltip: "贴到桌面 (⌥D)",
            target: nil,
            action: nil
        )
        pinToListButton = ClipboardIconButton(
            symbolName: "pin",
            tooltip: "固定到列表顶部 (⌥P)",
            target: nil,
            action: nil
        )
        pasteButton = ClipboardIconButton(
            symbolName: "doc.on.clipboard",
            tooltip: "粘贴 (↩)",
            target: nil,
            action: nil
        )
        deleteButton = ClipboardIconButton(
            symbolName: "trash",
            tooltip: "删除 (⌥⌫)",
            target: nil,
            action: nil
        )
        deleteButton.isDestructive = true

        super.init(frame: frameRect)
        setupHierarchy()
        wireButtons()
        updateColors()
        showEmpty()
    }

    required init?(coder: NSCoder) {
        nil
    }

    private func wireButtons() {
        pinToDesktopButton.target = self
        pinToDesktopButton.action = #selector(handlePinToDesktop)
        pinToListButton.target = self
        pinToListButton.action = #selector(handleTogglePinList)
        pasteButton.target = self
        pasteButton.action = #selector(handlePaste)
        deleteButton.target = self
        deleteButton.action = #selector(handleDelete)
        contextualActionPill.onClick = { [weak self] in
            self?.contextualActionHandler?()
        }
        timestampCopyISOPill.onClick = { [weak self] in
            self?.timestampISOHandler?()
        }
    }

    private func setupHierarchy() {
        leftDivider.translatesAutoresizingMaskIntoConstraints = false
        addSubview(leftDivider)

        // Header toolbar
        toolbarView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(toolbarView)

        headerDivider.translatesAutoresizingMaskIntoConstraints = false
        addSubview(headerDivider)

        typeBadgeBox.wantsLayer = true
        typeBadgeBox.layer?.cornerRadius = 5.5
        typeBadgeBox.layer?.cornerCurve = .continuous
        typeBadgeBox.layer?.masksToBounds = true
        typeBadgeBox.layer?.borderWidth = 0.5
        typeBadgeBox.setContentHuggingPriority(.required, for: .horizontal)
        typeBadgeBox.setContentCompressionResistancePriority(.required, for: .horizontal)
        typeBadgeBox.translatesAutoresizingMaskIntoConstraints = false

        typeBadgeIcon.imageScaling = .scaleProportionallyDown
        typeBadgeIcon.translatesAutoresizingMaskIntoConstraints = false
        typeBadgeBox.addSubview(typeBadgeIcon)

        typeBadgeLabel.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
        typeBadgeLabel.lineBreakMode = .byClipping
        typeBadgeLabel.setContentHuggingPriority(.required, for: .horizontal)
        typeBadgeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        typeBadgeLabel.translatesAutoresizingMaskIntoConstraints = false
        typeBadgeBox.addSubview(typeBadgeLabel)

        headerSummaryLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        headerSummaryLabel.textColor = .secondaryLabelColor
        headerSummaryLabel.lineBreakMode = .byTruncatingTail
        headerSummaryLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        headerSummaryLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        headerSummaryLabel.translatesAutoresizingMaskIntoConstraints = false

        let headerSpacer = NSView()
        headerSpacer.setContentHuggingPriority(.init(1), for: .horizontal)
        headerSpacer.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        headerSpacer.translatesAutoresizingMaskIntoConstraints = false

        contextualActionPill.isHidden = true
        contextualActionPill.setContentHuggingPriority(.required, for: .horizontal)
        contextualActionPill.setContentCompressionResistancePriority(.required, for: .horizontal)
        contextualActionPill.translatesAutoresizingMaskIntoConstraints = false

        let buttonStack = NSStackView(views: [pinToDesktopButton, pinToListButton, pasteButton, deleteButton])
        buttonStack.orientation = .horizontal
        buttonStack.spacing = 3
        buttonStack.alignment = .centerY
        buttonStack.setContentHuggingPriority(.required, for: .horizontal)
        buttonStack.setContentCompressionResistancePriority(.required, for: .horizontal)
        buttonStack.translatesAutoresizingMaskIntoConstraints = false

        let headerBarStack = NSStackView(views: [
            typeBadgeBox,
            headerSummaryLabel,
            headerSpacer,
            contextualActionPill,
            buttonStack,
        ])
        headerBarStack.orientation = .horizontal
        headerBarStack.alignment = .centerY
        headerBarStack.spacing = 7
        headerBarStack.detachesHiddenViews = true
        headerBarStack.translatesAutoresizingMaskIntoConstraints = false
        toolbarView.addSubview(headerBarStack)

        for btn in [pinToDesktopButton, pinToListButton, pasteButton, deleteButton] {
            btn.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                btn.widthAnchor.constraint(equalToConstant: 26),
                btn.heightAnchor.constraint(equalToConstant: 26),
            ])
        }

        // Main content container
        contentArea.translatesAutoresizingMaskIntoConstraints = false
        addSubview(contentArea)

        setupTextPreviewViews()
        setupImagePreviewViews()
        setupColorPreviewViews()
        setupURLPreviewViews()
        setupFilePreviewViews()
        setupTimestampPreviewViews()
        setupJWTPreviewViews()
        setupEmptyStateViews()
        setupMetadataFooterViews()

        NSLayoutConstraint.activate([
            leftDivider.leadingAnchor.constraint(equalTo: leadingAnchor),
            leftDivider.topAnchor.constraint(equalTo: topAnchor),
            leftDivider.bottomAnchor.constraint(equalTo: bottomAnchor),
            leftDivider.widthAnchor.constraint(equalToConstant: 0.5),

            toolbarView.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            toolbarView.leadingAnchor.constraint(equalTo: leftDivider.trailingAnchor, constant: 14),
            toolbarView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            toolbarView.heightAnchor.constraint(equalToConstant: 32),

            headerBarStack.leadingAnchor.constraint(equalTo: toolbarView.leadingAnchor),
            headerBarStack.trailingAnchor.constraint(equalTo: toolbarView.trailingAnchor),
            headerBarStack.centerYAnchor.constraint(equalTo: toolbarView.centerYAnchor),

            typeBadgeBox.heightAnchor.constraint(equalToConstant: 21),

            typeBadgeIcon.leadingAnchor.constraint(equalTo: typeBadgeBox.leadingAnchor, constant: 6.5),
            typeBadgeIcon.centerYAnchor.constraint(equalTo: typeBadgeBox.centerYAnchor),
            typeBadgeIcon.widthAnchor.constraint(equalToConstant: 11),
            typeBadgeIcon.heightAnchor.constraint(equalToConstant: 11),

            typeBadgeLabel.leadingAnchor.constraint(equalTo: typeBadgeIcon.trailingAnchor, constant: 4),
            typeBadgeLabel.trailingAnchor.constraint(equalTo: typeBadgeBox.trailingAnchor, constant: -7),
            typeBadgeLabel.centerYAnchor.constraint(equalTo: typeBadgeBox.centerYAnchor),

            headerDivider.leadingAnchor.constraint(equalTo: leftDivider.trailingAnchor, constant: 14),
            headerDivider.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            headerDivider.topAnchor.constraint(equalTo: toolbarView.bottomAnchor, constant: 4),
            headerDivider.heightAnchor.constraint(equalToConstant: 0.5),

            contentArea.topAnchor.constraint(equalTo: headerDivider.bottomAnchor, constant: 6),
            contentArea.leadingAnchor.constraint(equalTo: leftDivider.trailingAnchor),
            contentArea.trailingAnchor.constraint(equalTo: trailingAnchor),
            contentArea.bottomAnchor.constraint(equalTo: footerDivider.topAnchor, constant: -4),
        ])
    }

    // MARK: - Subview Builders

    private func setupTextPreviewViews() {
        textContainerBox.wantsLayer = true
        textContainerBox.layer?.cornerRadius = 9
        textContainerBox.layer?.cornerCurve = .continuous
        textContainerBox.layer?.masksToBounds = true
        textContainerBox.translatesAutoresizingMaskIntoConstraints = false
        contentArea.addSubview(textContainerBox)

        textScrollView.hasVerticalScroller = true
        textScrollView.hasHorizontalScroller = false
        textScrollView.autohidesScrollers = true
        textScrollView.drawsBackground = false
        textScrollView.borderType = .noBorder
        textScrollView.translatesAutoresizingMaskIntoConstraints = false

        textView.isEditable = false
        textView.isSelectable = true
        textView.drawsBackground = false
        textView.textColor = .labelColor
        textView.textContainerInset = NSSize(width: 12, height: 10)
        textView.isHorizontallyResizable = false
        textView.isVerticallyResizable = true
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.lineFragmentPadding = 0
        textScrollView.documentView = textView
        textContainerBox.addSubview(textScrollView)

        NSLayoutConstraint.activate([
            textContainerBox.leadingAnchor.constraint(equalTo: contentArea.leadingAnchor, constant: 14),
            textContainerBox.trailingAnchor.constraint(equalTo: contentArea.trailingAnchor, constant: -14),
            textContainerBox.topAnchor.constraint(equalTo: contentArea.topAnchor, constant: 4),
            textContainerBox.bottomAnchor.constraint(equalTo: contentArea.bottomAnchor, constant: -4),

            textScrollView.leadingAnchor.constraint(equalTo: textContainerBox.leadingAnchor),
            textScrollView.trailingAnchor.constraint(equalTo: textContainerBox.trailingAnchor),
            textScrollView.topAnchor.constraint(equalTo: textContainerBox.topAnchor),
            textScrollView.bottomAnchor.constraint(equalTo: textContainerBox.bottomAnchor),
        ])
    }

    private func setupImagePreviewViews() {
        imagePreviewContainer.translatesAutoresizingMaskIntoConstraints = false
        contentArea.addSubview(imagePreviewContainer)

        imageStageBox.wantsLayer = true
        imageStageBox.layer?.cornerRadius = 9
        imageStageBox.layer?.cornerCurve = .continuous
        imageStageBox.layer?.masksToBounds = true
        imageStageBox.layer?.borderWidth = 0.5
        imageStageBox.translatesAutoresizingMaskIntoConstraints = false
        imagePreviewContainer.addSubview(imageStageBox)

        previewImageView.translatesAutoresizingMaskIntoConstraints = false
        imageStageBox.addSubview(previewImageView)

        ocrBox.wantsLayer = true
        ocrBox.layer?.cornerRadius = 8.5
        ocrBox.layer?.cornerCurve = .continuous
        ocrBox.layer?.masksToBounds = true
        ocrBox.layer?.borderWidth = 0.5
        ocrBox.isHidden = true
        ocrBox.translatesAutoresizingMaskIntoConstraints = false
        imagePreviewContainer.addSubview(ocrBox)

        ocrHeaderLabel.font = NSFont.systemFont(ofSize: 10.5, weight: .semibold)
        ocrHeaderLabel.textColor = .secondaryLabelColor
        ocrHeaderLabel.translatesAutoresizingMaskIntoConstraints = false
        ocrBox.addSubview(ocrHeaderLabel)

        ocrScrollView.hasVerticalScroller = true
        ocrScrollView.autohidesScrollers = true
        ocrScrollView.drawsBackground = false
        ocrScrollView.borderType = .noBorder
        ocrScrollView.translatesAutoresizingMaskIntoConstraints = false

        ocrTextView.isEditable = false
        ocrTextView.isSelectable = true
        ocrTextView.drawsBackground = false
        ocrTextView.font = NSFont.systemFont(ofSize: 11.5, weight: .regular)
        ocrTextView.textColor = .labelColor
        ocrTextView.textContainerInset = NSSize(width: 0, height: 2)
        ocrTextView.isHorizontallyResizable = false
        ocrTextView.isVerticallyResizable = true
        ocrTextView.autoresizingMask = [.width]
        ocrTextView.textContainer?.widthTracksTextView = true
        ocrTextView.textContainer?.lineFragmentPadding = 0
        ocrScrollView.documentView = ocrTextView
        ocrBox.addSubview(ocrScrollView)

        imageStageBottomToContainerConstraint = imageStageBox.bottomAnchor.constraint(
            equalTo: imagePreviewContainer.bottomAnchor,
            constant: -6
        )
        imageStageBottomToOCRConstraint = imageStageBox.bottomAnchor.constraint(
            equalTo: ocrBox.topAnchor,
            constant: -8
        )

        NSLayoutConstraint.activate([
            imagePreviewContainer.leadingAnchor.constraint(equalTo: contentArea.leadingAnchor),
            imagePreviewContainer.trailingAnchor.constraint(equalTo: contentArea.trailingAnchor),
            imagePreviewContainer.topAnchor.constraint(equalTo: contentArea.topAnchor),
            imagePreviewContainer.bottomAnchor.constraint(equalTo: contentArea.bottomAnchor),

            imageStageBox.leadingAnchor.constraint(equalTo: imagePreviewContainer.leadingAnchor, constant: 14),
            imageStageBox.trailingAnchor.constraint(equalTo: imagePreviewContainer.trailingAnchor, constant: -14),
            imageStageBox.topAnchor.constraint(equalTo: imagePreviewContainer.topAnchor, constant: 4),
            imageStageBottomToContainerConstraint,

            previewImageView.leadingAnchor.constraint(equalTo: imageStageBox.leadingAnchor, constant: 8),
            previewImageView.trailingAnchor.constraint(equalTo: imageStageBox.trailingAnchor, constant: -8),
            previewImageView.topAnchor.constraint(equalTo: imageStageBox.topAnchor, constant: 8),
            previewImageView.bottomAnchor.constraint(equalTo: imageStageBox.bottomAnchor, constant: -8),

            ocrBox.leadingAnchor.constraint(equalTo: imagePreviewContainer.leadingAnchor, constant: 14),
            ocrBox.trailingAnchor.constraint(equalTo: imagePreviewContainer.trailingAnchor, constant: -14),
            ocrBox.bottomAnchor.constraint(equalTo: imagePreviewContainer.bottomAnchor, constant: -6),
            ocrBox.heightAnchor.constraint(equalToConstant: 76),

            ocrHeaderLabel.leadingAnchor.constraint(equalTo: ocrBox.leadingAnchor, constant: 11),
            ocrHeaderLabel.topAnchor.constraint(equalTo: ocrBox.topAnchor, constant: 7),

            ocrScrollView.leadingAnchor.constraint(equalTo: ocrBox.leadingAnchor, constant: 11),
            ocrScrollView.trailingAnchor.constraint(equalTo: ocrBox.trailingAnchor, constant: -11),
            ocrScrollView.topAnchor.constraint(equalTo: ocrHeaderLabel.bottomAnchor, constant: 3),
            ocrScrollView.bottomAnchor.constraint(equalTo: ocrBox.bottomAnchor, constant: -6),
        ])
    }

    private func setupColorPreviewViews() {
        colorPreviewContainer.isHidden = true
        colorPreviewContainer.translatesAutoresizingMaskIntoConstraints = false
        contentArea.addSubview(colorPreviewContainer)

        colorHeroSwatch.cornerRadius = 11
        colorHeroSwatch.translatesAutoresizingMaskIntoConstraints = false
        colorPreviewContainer.addSubview(colorHeroSwatch)

        colorHeroHexLabel.font = NSFont.monospacedSystemFont(ofSize: 20, weight: .bold)
        colorHeroHexLabel.alignment = .center
        colorHeroHexLabel.translatesAutoresizingMaskIntoConstraints = false

        colorHeroSubLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)
        colorHeroSubLabel.alignment = .center
        colorHeroSubLabel.translatesAutoresizingMaskIntoConstraints = false

        let heroStack = NSStackView(views: [colorHeroHexLabel, colorHeroSubLabel])
        heroStack.orientation = .vertical
        heroStack.alignment = .centerX
        heroStack.spacing = 2
        heroStack.translatesAutoresizingMaskIntoConstraints = false
        colorHeroSwatch.addSubview(heroStack)

        for key in ["HEX", "RGB", "HSL", "Swift"] {
            let row = ClipboardColorSpecRowView(label: key)
            row.onCopy = { [weak self] val in
                self?.onCopyColorValue?(val)
            }
            colorSpecRowViews.append(row)
        }

        colorSpecsStack.setViews(colorSpecRowViews, in: .leading)
        colorSpecsStack.orientation = .vertical
        colorSpecsStack.alignment = .leading
        colorSpecsStack.spacing = 6
        colorSpecsStack.translatesAutoresizingMaskIntoConstraints = false
        colorPreviewContainer.addSubview(colorSpecsStack)

        for row in colorSpecRowViews {
            row.translatesAutoresizingMaskIntoConstraints = false
        }

        let colorBottomConstraint = colorPreviewContainer.bottomAnchor.constraint(
            lessThanOrEqualTo: contentArea.bottomAnchor,
            constant: -4
        )
        colorBottomConstraint.priority = .defaultHigh

        NSLayoutConstraint.activate([
            colorPreviewContainer.leadingAnchor.constraint(equalTo: contentArea.leadingAnchor, constant: 14),
            colorPreviewContainer.trailingAnchor.constraint(equalTo: contentArea.trailingAnchor, constant: -14),
            colorPreviewContainer.topAnchor.constraint(equalTo: contentArea.topAnchor, constant: 6),
            colorBottomConstraint,

            colorHeroSwatch.leadingAnchor.constraint(equalTo: colorPreviewContainer.leadingAnchor),
            colorHeroSwatch.trailingAnchor.constraint(equalTo: colorPreviewContainer.trailingAnchor),
            colorHeroSwatch.topAnchor.constraint(equalTo: colorPreviewContainer.topAnchor),
            colorHeroSwatch.heightAnchor.constraint(equalToConstant: 108),

            heroStack.centerXAnchor.constraint(equalTo: colorHeroSwatch.centerXAnchor),
            heroStack.centerYAnchor.constraint(equalTo: colorHeroSwatch.centerYAnchor),

            colorSpecsStack.leadingAnchor.constraint(equalTo: colorPreviewContainer.leadingAnchor),
            colorSpecsStack.trailingAnchor.constraint(equalTo: colorPreviewContainer.trailingAnchor),
            colorSpecsStack.topAnchor.constraint(equalTo: colorHeroSwatch.bottomAnchor, constant: 10),
            colorSpecsStack.bottomAnchor.constraint(equalTo: colorPreviewContainer.bottomAnchor),
        ])

        for row in colorSpecRowViews {
            row.widthAnchor.constraint(equalTo: colorSpecsStack.widthAnchor).isActive = true
        }
    }

    private func setupURLPreviewViews() {
        urlPreviewContainer.isHidden = true
        urlPreviewContainer.translatesAutoresizingMaskIntoConstraints = false
        contentArea.addSubview(urlPreviewContainer)

        urlCardBox.wantsLayer = true
        urlCardBox.layer?.cornerRadius = 10
        urlCardBox.layer?.cornerCurve = .continuous
        urlCardBox.layer?.masksToBounds = true
        urlCardBox.layer?.borderWidth = 0.5
        urlCardBox.translatesAutoresizingMaskIntoConstraints = false
        urlPreviewContainer.addSubview(urlCardBox)

        urlGlobeIconBox.wantsLayer = true
        urlGlobeIconBox.layer?.cornerRadius = 8
        urlGlobeIconBox.layer?.cornerCurve = .continuous
        urlGlobeIconBox.translatesAutoresizingMaskIntoConstraints = false
        urlCardBox.addSubview(urlGlobeIconBox)

        let globeCfg = NSImage.SymbolConfiguration(pointSize: 16, weight: .medium)
        urlGlobeIconView.image = NSImage(systemSymbolName: "safari.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(globeCfg)
        urlGlobeIconView.contentTintColor = .controlAccentColor
        urlGlobeIconView.translatesAutoresizingMaskIntoConstraints = false
        urlGlobeIconBox.addSubview(urlGlobeIconView)

        urlHostLabel.font = NSFont.systemFont(ofSize: 14, weight: .semibold)
        urlHostLabel.textColor = .labelColor
        urlHostLabel.lineBreakMode = .byTruncatingTail
        urlHostLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        urlHostLabel.translatesAutoresizingMaskIntoConstraints = false
        urlCardBox.addSubview(urlHostLabel)

        urlSecurityPillBox.wantsLayer = true
        urlSecurityPillBox.layer?.cornerRadius = 5
        urlSecurityPillBox.layer?.cornerCurve = .continuous
        urlSecurityPillBox.layer?.masksToBounds = true
        urlSecurityPillBox.setContentHuggingPriority(.required, for: .horizontal)
        urlSecurityPillBox.setContentCompressionResistancePriority(.required, for: .horizontal)
        urlSecurityPillBox.translatesAutoresizingMaskIntoConstraints = false
        urlCardBox.addSubview(urlSecurityPillBox)

        urlSecurityDot.wantsLayer = true
        urlSecurityDot.layer?.cornerRadius = 2.5
        urlSecurityDot.translatesAutoresizingMaskIntoConstraints = false
        urlSecurityPillBox.addSubview(urlSecurityDot)

        urlSecurityLabel.font = NSFont.systemFont(ofSize: 10.5, weight: .medium)
        urlSecurityLabel.lineBreakMode = .byClipping
        urlSecurityLabel.setContentHuggingPriority(.required, for: .horizontal)
        urlSecurityLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        urlSecurityLabel.translatesAutoresizingMaskIntoConstraints = false
        urlSecurityPillBox.addSubview(urlSecurityLabel)

        urlHostSpecRow = ClipboardColorSpecRowView(label: "域名")
        urlHostSpecRow.onCopy = { [weak self] val in self?.onCopyColorValue?(val) }
        urlHostSpecRow.translatesAutoresizingMaskIntoConstraints = false
        urlPreviewContainer.addSubview(urlHostSpecRow)

        urlPathSpecRow = ClipboardColorSpecRowView(label: "路径")
        urlPathSpecRow.onCopy = { [weak self] val in self?.onCopyColorValue?(val) }
        urlPathSpecRow.translatesAutoresizingMaskIntoConstraints = false
        urlPreviewContainer.addSubview(urlPathSpecRow)

        urlFullBox.wantsLayer = true
        urlFullBox.layer?.cornerRadius = 9.5
        urlFullBox.layer?.cornerCurve = .continuous
        urlFullBox.layer?.masksToBounds = true
        urlFullBox.layer?.borderWidth = 0.5
        urlFullBox.translatesAutoresizingMaskIntoConstraints = false
        urlPreviewContainer.addSubview(urlFullBox)

        urlFullHeaderLabel.font = NSFont.systemFont(ofSize: 10.5, weight: .semibold)
        urlFullHeaderLabel.textColor = .secondaryLabelColor
        urlFullHeaderLabel.translatesAutoresizingMaskIntoConstraints = false
        urlFullBox.addSubview(urlFullHeaderLabel)

        urlFullScrollView.hasVerticalScroller = true
        urlFullScrollView.autohidesScrollers = true
        urlFullScrollView.drawsBackground = false
        urlFullScrollView.borderType = .noBorder
        urlFullScrollView.translatesAutoresizingMaskIntoConstraints = false
        urlFullBox.addSubview(urlFullScrollView)

        urlFullStringTextView.isEditable = false
        urlFullStringTextView.isSelectable = true
        urlFullStringTextView.drawsBackground = false
        urlFullStringTextView.font = NSFont.monospacedSystemFont(ofSize: 12.0, weight: .regular)
        urlFullStringTextView.textColor = .labelColor
        urlFullStringTextView.textContainerInset = NSSize(width: 0, height: 2)
        urlFullStringTextView.isHorizontallyResizable = false
        urlFullStringTextView.isVerticallyResizable = true
        urlFullStringTextView.autoresizingMask = [.width]
        urlFullStringTextView.textContainer?.widthTracksTextView = true
        urlFullStringTextView.textContainer?.lineFragmentPadding = 0
        urlFullScrollView.documentView = urlFullStringTextView

        NSLayoutConstraint.activate([
            urlPreviewContainer.leadingAnchor.constraint(equalTo: contentArea.leadingAnchor, constant: 14),
            urlPreviewContainer.trailingAnchor.constraint(equalTo: contentArea.trailingAnchor, constant: -14),
            urlPreviewContainer.topAnchor.constraint(equalTo: contentArea.topAnchor, constant: 6),
            urlPreviewContainer.bottomAnchor.constraint(equalTo: contentArea.bottomAnchor, constant: -6),

            urlCardBox.leadingAnchor.constraint(equalTo: urlPreviewContainer.leadingAnchor),
            urlCardBox.trailingAnchor.constraint(equalTo: urlPreviewContainer.trailingAnchor),
            urlCardBox.topAnchor.constraint(equalTo: urlPreviewContainer.topAnchor),
            urlCardBox.heightAnchor.constraint(equalToConstant: 58),

            urlGlobeIconBox.leadingAnchor.constraint(equalTo: urlCardBox.leadingAnchor, constant: 12),
            urlGlobeIconBox.centerYAnchor.constraint(equalTo: urlCardBox.centerYAnchor),
            urlGlobeIconBox.widthAnchor.constraint(equalToConstant: 34),
            urlGlobeIconBox.heightAnchor.constraint(equalToConstant: 34),

            urlGlobeIconView.centerXAnchor.constraint(equalTo: urlGlobeIconBox.centerXAnchor),
            urlGlobeIconView.centerYAnchor.constraint(equalTo: urlGlobeIconBox.centerYAnchor),

            urlHostLabel.leadingAnchor.constraint(equalTo: urlGlobeIconBox.trailingAnchor, constant: 10),
            urlHostLabel.trailingAnchor.constraint(lessThanOrEqualTo: urlSecurityPillBox.leadingAnchor, constant: -8),
            urlHostLabel.centerYAnchor.constraint(equalTo: urlCardBox.centerYAnchor),

            urlSecurityPillBox.trailingAnchor.constraint(equalTo: urlCardBox.trailingAnchor, constant: -12),
            urlSecurityPillBox.centerYAnchor.constraint(equalTo: urlCardBox.centerYAnchor),
            urlSecurityPillBox.heightAnchor.constraint(equalToConstant: 21),

            urlSecurityDot.leadingAnchor.constraint(equalTo: urlSecurityPillBox.leadingAnchor, constant: 7),
            urlSecurityDot.centerYAnchor.constraint(equalTo: urlSecurityPillBox.centerYAnchor),
            urlSecurityDot.widthAnchor.constraint(equalToConstant: 5),
            urlSecurityDot.heightAnchor.constraint(equalToConstant: 5),

            urlSecurityLabel.leadingAnchor.constraint(equalTo: urlSecurityDot.trailingAnchor, constant: 4.5),
            urlSecurityLabel.trailingAnchor.constraint(equalTo: urlSecurityPillBox.trailingAnchor, constant: -7.5),
            urlSecurityLabel.centerYAnchor.constraint(equalTo: urlSecurityPillBox.centerYAnchor),

            urlHostSpecRow.leadingAnchor.constraint(equalTo: urlPreviewContainer.leadingAnchor),
            urlHostSpecRow.trailingAnchor.constraint(equalTo: urlPreviewContainer.trailingAnchor),
            urlHostSpecRow.topAnchor.constraint(equalTo: urlCardBox.bottomAnchor, constant: 8),

            urlPathSpecRow.leadingAnchor.constraint(equalTo: urlPreviewContainer.leadingAnchor),
            urlPathSpecRow.trailingAnchor.constraint(equalTo: urlPreviewContainer.trailingAnchor),
            urlPathSpecRow.topAnchor.constraint(equalTo: urlHostSpecRow.bottomAnchor, constant: 6),

            urlFullBox.leadingAnchor.constraint(equalTo: urlPreviewContainer.leadingAnchor),
            urlFullBox.trailingAnchor.constraint(equalTo: urlPreviewContainer.trailingAnchor),
            urlFullBox.topAnchor.constraint(equalTo: urlPathSpecRow.bottomAnchor, constant: 8),
            urlFullBox.bottomAnchor.constraint(equalTo: urlPreviewContainer.bottomAnchor),

            urlFullHeaderLabel.leadingAnchor.constraint(equalTo: urlFullBox.leadingAnchor, constant: 11),
            urlFullHeaderLabel.topAnchor.constraint(equalTo: urlFullBox.topAnchor, constant: 8),

            urlFullScrollView.leadingAnchor.constraint(equalTo: urlFullBox.leadingAnchor, constant: 11),
            urlFullScrollView.trailingAnchor.constraint(equalTo: urlFullBox.trailingAnchor, constant: -11),
            urlFullScrollView.topAnchor.constraint(equalTo: urlFullHeaderLabel.bottomAnchor, constant: 4),
            urlFullScrollView.bottomAnchor.constraint(equalTo: urlFullBox.bottomAnchor, constant: -8),
        ])
    }

    private func setupFilePreviewViews() {
        filePreviewContainer.isHidden = true
        filePreviewContainer.translatesAutoresizingMaskIntoConstraints = false
        contentArea.addSubview(filePreviewContainer)

        fileImageStageBox.wantsLayer = true
        fileImageStageBox.layer?.cornerRadius = 9
        fileImageStageBox.layer?.cornerCurve = .continuous
        fileImageStageBox.layer?.masksToBounds = true
        fileImageStageBox.layer?.borderWidth = 0.5
        fileImageStageBox.isHidden = true
        fileImageStageBox.translatesAutoresizingMaskIntoConstraints = false
        filePreviewContainer.addSubview(fileImageStageBox)

        filePreviewImageView.translatesAutoresizingMaskIntoConstraints = false
        fileImageStageBox.addSubview(filePreviewImageView)

        fileListScrollView.hasVerticalScroller = true
        fileListScrollView.autohidesScrollers = true
        fileListScrollView.drawsBackground = false
        fileListScrollView.borderType = .noBorder
        fileListScrollView.translatesAutoresizingMaskIntoConstraints = false
        filePreviewContainer.addSubview(fileListScrollView)

        let flippedDoc = ClipboardFlippedStackDocumentView()
        flippedDoc.translatesAutoresizingMaskIntoConstraints = false

        fileListStack.orientation = .vertical
        fileListStack.alignment = .leading
        fileListStack.spacing = 6
        fileListStack.translatesAutoresizingMaskIntoConstraints = false
        flippedDoc.addSubview(fileListStack)
        fileListScrollView.documentView = flippedDoc

        fileListTopToEdgeConstraint = fileListScrollView.topAnchor.constraint(
            equalTo: filePreviewContainer.topAnchor,
            constant: 4
        )
        fileListTopToImageConstraint = fileListScrollView.topAnchor.constraint(
            equalTo: fileImageStageBox.bottomAnchor,
            constant: 8
        )

        NSLayoutConstraint.activate([
            filePreviewContainer.leadingAnchor.constraint(equalTo: contentArea.leadingAnchor, constant: 14),
            filePreviewContainer.trailingAnchor.constraint(equalTo: contentArea.trailingAnchor, constant: -14),
            filePreviewContainer.topAnchor.constraint(equalTo: contentArea.topAnchor),
            filePreviewContainer.bottomAnchor.constraint(equalTo: contentArea.bottomAnchor, constant: -4),

            fileImageStageBox.leadingAnchor.constraint(equalTo: filePreviewContainer.leadingAnchor),
            fileImageStageBox.trailingAnchor.constraint(equalTo: filePreviewContainer.trailingAnchor),
            fileImageStageBox.topAnchor.constraint(equalTo: filePreviewContainer.topAnchor, constant: 4),
            fileImageStageBox.heightAnchor.constraint(equalToConstant: 148),

            filePreviewImageView.leadingAnchor.constraint(equalTo: fileImageStageBox.leadingAnchor, constant: 8),
            filePreviewImageView.trailingAnchor.constraint(equalTo: fileImageStageBox.trailingAnchor, constant: -8),
            filePreviewImageView.topAnchor.constraint(equalTo: fileImageStageBox.topAnchor, constant: 8),
            filePreviewImageView.bottomAnchor.constraint(equalTo: fileImageStageBox.bottomAnchor, constant: -8),

            fileListTopToEdgeConstraint,
            fileListScrollView.leadingAnchor.constraint(equalTo: filePreviewContainer.leadingAnchor),
            fileListScrollView.trailingAnchor.constraint(equalTo: filePreviewContainer.trailingAnchor),
            fileListScrollView.bottomAnchor.constraint(equalTo: filePreviewContainer.bottomAnchor),

            flippedDoc.widthAnchor.constraint(equalTo: fileListScrollView.contentView.widthAnchor),

            fileListStack.leadingAnchor.constraint(equalTo: flippedDoc.leadingAnchor),
            fileListStack.trailingAnchor.constraint(equalTo: flippedDoc.trailingAnchor),
            fileListStack.topAnchor.constraint(equalTo: flippedDoc.topAnchor),
            fileListStack.bottomAnchor.constraint(equalTo: flippedDoc.bottomAnchor),
        ])
    }

    private func setupTimestampPreviewViews() {
        timestampPreviewContainer.isHidden = true
        timestampPreviewContainer.translatesAutoresizingMaskIntoConstraints = false
        contentArea.addSubview(timestampPreviewContainer)

        timestampHeroCardBox.wantsLayer = true
        timestampHeroCardBox.layer?.cornerRadius = 10.5
        timestampHeroCardBox.layer?.cornerCurve = .continuous
        timestampHeroCardBox.layer?.masksToBounds = true
        timestampHeroCardBox.layer?.borderWidth = 0.5
        timestampHeroCardBox.translatesAutoresizingMaskIntoConstraints = false
        timestampPreviewContainer.addSubview(timestampHeroCardBox)

        timestampIconBox.wantsLayer = true
        timestampIconBox.layer?.cornerRadius = 9
        timestampIconBox.layer?.cornerCurve = .continuous
        timestampIconBox.translatesAutoresizingMaskIntoConstraints = false
        timestampHeroCardBox.addSubview(timestampIconBox)

        let clockCfg = NSImage.SymbolConfiguration(pointSize: 16.5, weight: .medium)
        timestampIconView.image = NSImage(systemSymbolName: "clock.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(clockCfg)
        timestampIconView.contentTintColor = .controlAccentColor
        timestampIconView.translatesAutoresizingMaskIntoConstraints = false
        timestampIconBox.addSubview(timestampIconView)

        timestampLocalHeroLabel.font = NSFont.monospacedSystemFont(ofSize: 16.0, weight: .semibold)
        timestampLocalHeroLabel.textColor = .labelColor
        timestampLocalHeroLabel.lineBreakMode = .byClipping
        timestampLocalHeroLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        timestampLocalHeroLabel.translatesAutoresizingMaskIntoConstraints = false

        timestampRelativeSubLabel.font = NSFont.systemFont(ofSize: 11.5, weight: .regular)
        timestampRelativeSubLabel.textColor = .secondaryLabelColor
        timestampRelativeSubLabel.lineBreakMode = .byTruncatingTail
        timestampRelativeSubLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        timestampRelativeSubLabel.translatesAutoresizingMaskIntoConstraints = false

        let heroTextStack = NSStackView(views: [timestampLocalHeroLabel, timestampRelativeSubLabel])
        heroTextStack.orientation = .vertical
        heroTextStack.alignment = .leading
        heroTextStack.spacing = 2
        heroTextStack.translatesAutoresizingMaskIntoConstraints = false
        timestampHeroCardBox.addSubview(heroTextStack)

        timestampCopyISOPill.configure(
            symbolName: "globe",
            title: "复制 ISO 8601",
            tooltip: "复制 UTC ISO-8601 标准时间"
        )
        timestampCopyISOPill.setContentHuggingPriority(.required, for: .horizontal)
        timestampCopyISOPill.setContentCompressionResistancePriority(.required, for: .horizontal)
        timestampCopyISOPill.translatesAutoresizingMaskIntoConstraints = false
        timestampHeroCardBox.addSubview(timestampCopyISOPill)

        let rowSpecs: [(label: String, toast: String)] = [
            ("本地时间", "已复制本地时间"),
            ("ISO 8601", "已复制 ISO 8601"),
            ("秒级纪元", "已复制秒级时间戳"),
            ("毫秒纪元", "已复制毫秒时间戳"),
        ]
        for item in rowSpecs {
            let row = ClipboardColorSpecRowView(label: item.label, keyWidth: 62)
            let toastMsg = item.toast
            row.onCopy = { [weak self] val in
                self?.onCopyTransformedJSON?(val, toastMsg)
            }
            row.translatesAutoresizingMaskIntoConstraints = false
            timestampSpecRows.append(row)
        }

        timestampSpecsStack.setViews(timestampSpecRows, in: .leading)
        timestampSpecsStack.orientation = .vertical
        timestampSpecsStack.alignment = .leading
        timestampSpecsStack.spacing = 6
        timestampSpecsStack.translatesAutoresizingMaskIntoConstraints = false
        timestampPreviewContainer.addSubview(timestampSpecsStack)

        let tsBottomConstraint = timestampPreviewContainer.bottomAnchor.constraint(
            lessThanOrEqualTo: contentArea.bottomAnchor,
            constant: -4
        )
        tsBottomConstraint.priority = .defaultHigh

        NSLayoutConstraint.activate([
            timestampPreviewContainer.leadingAnchor.constraint(equalTo: contentArea.leadingAnchor, constant: 14),
            timestampPreviewContainer.trailingAnchor.constraint(equalTo: contentArea.trailingAnchor, constant: -14),
            timestampPreviewContainer.topAnchor.constraint(equalTo: contentArea.topAnchor, constant: 6),
            tsBottomConstraint,

            timestampHeroCardBox.leadingAnchor.constraint(equalTo: timestampPreviewContainer.leadingAnchor),
            timestampHeroCardBox.trailingAnchor.constraint(equalTo: timestampPreviewContainer.trailingAnchor),
            timestampHeroCardBox.topAnchor.constraint(equalTo: timestampPreviewContainer.topAnchor),
            timestampHeroCardBox.heightAnchor.constraint(equalToConstant: 72),

            timestampIconBox.leadingAnchor.constraint(equalTo: timestampHeroCardBox.leadingAnchor, constant: 12),
            timestampIconBox.centerYAnchor.constraint(equalTo: timestampHeroCardBox.centerYAnchor),
            timestampIconBox.widthAnchor.constraint(equalToConstant: 36),
            timestampIconBox.heightAnchor.constraint(equalToConstant: 36),

            timestampIconView.centerXAnchor.constraint(equalTo: timestampIconBox.centerXAnchor),
            timestampIconView.centerYAnchor.constraint(equalTo: timestampIconBox.centerYAnchor),

            heroTextStack.leadingAnchor.constraint(equalTo: timestampIconBox.trailingAnchor, constant: 10),
            heroTextStack.trailingAnchor.constraint(lessThanOrEqualTo: timestampCopyISOPill.leadingAnchor, constant: -10),
            heroTextStack.centerYAnchor.constraint(equalTo: timestampHeroCardBox.centerYAnchor),

            timestampCopyISOPill.trailingAnchor.constraint(equalTo: timestampHeroCardBox.trailingAnchor, constant: -12),
            timestampCopyISOPill.centerYAnchor.constraint(equalTo: timestampHeroCardBox.centerYAnchor),

            timestampSpecsStack.leadingAnchor.constraint(equalTo: timestampPreviewContainer.leadingAnchor),
            timestampSpecsStack.trailingAnchor.constraint(equalTo: timestampPreviewContainer.trailingAnchor),
            timestampSpecsStack.topAnchor.constraint(equalTo: timestampHeroCardBox.bottomAnchor, constant: 10),
            timestampSpecsStack.bottomAnchor.constraint(equalTo: timestampPreviewContainer.bottomAnchor),
        ])

        for row in timestampSpecRows {
            row.widthAnchor.constraint(equalTo: timestampSpecsStack.widthAnchor).isActive = true
        }
    }

    private func setupJWTPreviewViews() {
        jwtPreviewContainer.isHidden = true
        jwtPreviewContainer.translatesAutoresizingMaskIntoConstraints = false
        contentArea.addSubview(jwtPreviewContainer)

        jwtStatusCardBox.wantsLayer = true
        jwtStatusCardBox.layer?.cornerRadius = 9.5
        jwtStatusCardBox.layer?.cornerCurve = .continuous
        jwtStatusCardBox.layer?.masksToBounds = true
        jwtStatusCardBox.layer?.borderWidth = 0.5
        jwtStatusCardBox.translatesAutoresizingMaskIntoConstraints = false
        jwtPreviewContainer.addSubview(jwtStatusCardBox)

        jwtIconBox.wantsLayer = true
        jwtIconBox.layer?.cornerRadius = 7
        jwtIconBox.layer?.cornerCurve = .continuous
        jwtIconBox.translatesAutoresizingMaskIntoConstraints = false
        jwtStatusCardBox.addSubview(jwtIconBox)

        let keyCfg = NSImage.SymbolConfiguration(pointSize: 12.5, weight: .medium)
        jwtIconView.image = (
            NSImage(systemSymbolName: "key.horizontal.fill", accessibilityDescription: nil)
            ?? NSImage(systemSymbolName: "key.fill", accessibilityDescription: nil)
        )?.withSymbolConfiguration(keyCfg)
        jwtIconView.contentTintColor = .controlAccentColor
        jwtIconView.translatesAutoresizingMaskIntoConstraints = false
        jwtIconBox.addSubview(jwtIconView)

        jwtClaimsSummaryLabel.font = NSFont.systemFont(ofSize: 12.0, weight: .semibold)
        jwtClaimsSummaryLabel.textColor = .labelColor
        jwtClaimsSummaryLabel.lineBreakMode = .byTruncatingTail
        jwtClaimsSummaryLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        jwtClaimsSummaryLabel.translatesAutoresizingMaskIntoConstraints = false
        jwtStatusCardBox.addSubview(jwtClaimsSummaryLabel)

        jwtExpPillBox.wantsLayer = true
        jwtExpPillBox.layer?.cornerRadius = 5
        jwtExpPillBox.layer?.cornerCurve = .continuous
        jwtExpPillBox.layer?.masksToBounds = true
        jwtExpPillBox.setContentHuggingPriority(.required, for: .horizontal)
        jwtExpPillBox.setContentCompressionResistancePriority(.required, for: .horizontal)
        jwtExpPillBox.translatesAutoresizingMaskIntoConstraints = false
        jwtStatusCardBox.addSubview(jwtExpPillBox)

        jwtExpDot.wantsLayer = true
        jwtExpDot.layer?.cornerRadius = 2.5
        jwtExpDot.translatesAutoresizingMaskIntoConstraints = false
        jwtExpPillBox.addSubview(jwtExpDot)

        jwtExpLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .medium)
        jwtExpLabel.lineBreakMode = .byClipping
        jwtExpLabel.setContentHuggingPriority(.required, for: .horizontal)
        jwtExpLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        jwtExpLabel.translatesAutoresizingMaskIntoConstraints = false
        jwtExpPillBox.addSubview(jwtExpLabel)

        jwtCodeBox.wantsLayer = true
        jwtCodeBox.layer?.cornerRadius = 9
        jwtCodeBox.layer?.cornerCurve = .continuous
        jwtCodeBox.layer?.masksToBounds = true
        jwtCodeBox.layer?.borderWidth = 0.5
        jwtCodeBox.translatesAutoresizingMaskIntoConstraints = false
        jwtPreviewContainer.addSubview(jwtCodeBox)

        jwtScrollView.hasVerticalScroller = true
        jwtScrollView.hasHorizontalScroller = false
        jwtScrollView.autohidesScrollers = true
        jwtScrollView.drawsBackground = false
        jwtScrollView.borderType = .noBorder
        jwtScrollView.translatesAutoresizingMaskIntoConstraints = false

        jwtTextView.isEditable = false
        jwtTextView.isSelectable = true
        jwtTextView.drawsBackground = false
        jwtTextView.textColor = .labelColor
        jwtTextView.textContainerInset = NSSize(width: 12, height: 10)
        jwtTextView.isHorizontallyResizable = false
        jwtTextView.isVerticallyResizable = true
        jwtTextView.autoresizingMask = [.width]
        jwtTextView.textContainer?.widthTracksTextView = true
        jwtTextView.textContainer?.lineFragmentPadding = 0
        jwtScrollView.documentView = jwtTextView
        jwtCodeBox.addSubview(jwtScrollView)

        NSLayoutConstraint.activate([
            jwtPreviewContainer.leadingAnchor.constraint(equalTo: contentArea.leadingAnchor, constant: 14),
            jwtPreviewContainer.trailingAnchor.constraint(equalTo: contentArea.trailingAnchor, constant: -14),
            jwtPreviewContainer.topAnchor.constraint(equalTo: contentArea.topAnchor, constant: 6),
            jwtPreviewContainer.bottomAnchor.constraint(equalTo: contentArea.bottomAnchor, constant: -6),

            jwtStatusCardBox.leadingAnchor.constraint(equalTo: jwtPreviewContainer.leadingAnchor),
            jwtStatusCardBox.trailingAnchor.constraint(equalTo: jwtPreviewContainer.trailingAnchor),
            jwtStatusCardBox.topAnchor.constraint(equalTo: jwtPreviewContainer.topAnchor),
            jwtStatusCardBox.heightAnchor.constraint(equalToConstant: 46),

            jwtIconBox.leadingAnchor.constraint(equalTo: jwtStatusCardBox.leadingAnchor, constant: 10),
            jwtIconBox.centerYAnchor.constraint(equalTo: jwtStatusCardBox.centerYAnchor),
            jwtIconBox.widthAnchor.constraint(equalToConstant: 28),
            jwtIconBox.heightAnchor.constraint(equalToConstant: 28),

            jwtIconView.centerXAnchor.constraint(equalTo: jwtIconBox.centerXAnchor),
            jwtIconView.centerYAnchor.constraint(equalTo: jwtIconBox.centerYAnchor),

            jwtClaimsSummaryLabel.leadingAnchor.constraint(equalTo: jwtIconBox.trailingAnchor, constant: 9),
            jwtClaimsSummaryLabel.trailingAnchor.constraint(lessThanOrEqualTo: jwtExpPillBox.leadingAnchor, constant: -8),
            jwtClaimsSummaryLabel.centerYAnchor.constraint(equalTo: jwtStatusCardBox.centerYAnchor),

            jwtExpPillBox.trailingAnchor.constraint(equalTo: jwtStatusCardBox.trailingAnchor, constant: -10),
            jwtExpPillBox.centerYAnchor.constraint(equalTo: jwtStatusCardBox.centerYAnchor),
            jwtExpPillBox.heightAnchor.constraint(equalToConstant: 21),

            jwtExpDot.leadingAnchor.constraint(equalTo: jwtExpPillBox.leadingAnchor, constant: 7),
            jwtExpDot.centerYAnchor.constraint(equalTo: jwtExpPillBox.centerYAnchor),
            jwtExpDot.widthAnchor.constraint(equalToConstant: 5),
            jwtExpDot.heightAnchor.constraint(equalToConstant: 5),

            jwtExpLabel.leadingAnchor.constraint(equalTo: jwtExpDot.trailingAnchor, constant: 4.5),
            jwtExpLabel.trailingAnchor.constraint(equalTo: jwtExpPillBox.trailingAnchor, constant: -7.5),
            jwtExpLabel.centerYAnchor.constraint(equalTo: jwtExpPillBox.centerYAnchor),

            jwtCodeBox.leadingAnchor.constraint(equalTo: jwtPreviewContainer.leadingAnchor),
            jwtCodeBox.trailingAnchor.constraint(equalTo: jwtPreviewContainer.trailingAnchor),
            jwtCodeBox.topAnchor.constraint(equalTo: jwtStatusCardBox.bottomAnchor, constant: 8),
            jwtCodeBox.bottomAnchor.constraint(equalTo: jwtPreviewContainer.bottomAnchor),

            jwtScrollView.leadingAnchor.constraint(equalTo: jwtCodeBox.leadingAnchor),
            jwtScrollView.trailingAnchor.constraint(equalTo: jwtCodeBox.trailingAnchor),
            jwtScrollView.topAnchor.constraint(equalTo: jwtCodeBox.topAnchor),
            jwtScrollView.bottomAnchor.constraint(equalTo: jwtCodeBox.bottomAnchor),
        ])
    }

    private func setupEmptyStateViews() {
        emptyStateView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(emptyStateView)

        emptyIconBadgeBox.wantsLayer = true
        emptyIconBadgeBox.layer?.cornerRadius = 11
        emptyIconBadgeBox.layer?.cornerCurve = .continuous
        emptyIconBadgeBox.layer?.masksToBounds = true
        emptyIconBadgeBox.layer?.borderWidth = 0.5
        emptyIconBadgeBox.translatesAutoresizingMaskIntoConstraints = false
        emptyStateView.addSubview(emptyIconBadgeBox)

        let emptyConfig = NSImage.SymbolConfiguration(pointSize: 18.5, weight: .light)
        emptyIconView.image = NSImage(systemSymbolName: "sidebar.right", accessibilityDescription: nil)?
            .withSymbolConfiguration(emptyConfig)
        emptyIconView.imageScaling = .scaleProportionallyDown
        emptyIconView.contentTintColor = .tertiaryLabelColor
        emptyIconView.translatesAutoresizingMaskIntoConstraints = false
        emptyIconBadgeBox.addSubview(emptyIconView)

        emptyLabel.font = NSFont.systemFont(ofSize: 13, weight: .medium)
        emptyLabel.textColor = .secondaryLabelColor
        emptyLabel.alignment = .center
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        emptyStateView.addSubview(emptyLabel)

        emptySubtitleLabel.font = NSFont.systemFont(ofSize: 11.5, weight: .regular)
        emptySubtitleLabel.textColor = .tertiaryLabelColor
        emptySubtitleLabel.alignment = .center
        emptySubtitleLabel.maximumNumberOfLines = 2
        emptySubtitleLabel.preferredMaxLayoutWidth = 320
        emptySubtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        emptyStateView.addSubview(emptySubtitleLabel)

        NSLayoutConstraint.activate([
            emptyStateView.centerXAnchor.constraint(equalTo: centerXAnchor),
            emptyStateView.centerYAnchor.constraint(equalTo: centerYAnchor, constant: 6),
            emptyStateView.leadingAnchor.constraint(greaterThanOrEqualTo: leftDivider.trailingAnchor, constant: 28),
            emptyStateView.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -28),

            emptyIconBadgeBox.topAnchor.constraint(equalTo: emptyStateView.topAnchor),
            emptyIconBadgeBox.centerXAnchor.constraint(equalTo: emptyStateView.centerXAnchor),
            emptyIconBadgeBox.widthAnchor.constraint(equalToConstant: 44),
            emptyIconBadgeBox.heightAnchor.constraint(equalToConstant: 44),

            emptyIconView.centerXAnchor.constraint(equalTo: emptyIconBadgeBox.centerXAnchor),
            emptyIconView.centerYAnchor.constraint(equalTo: emptyIconBadgeBox.centerYAnchor),

            emptyLabel.topAnchor.constraint(equalTo: emptyIconBadgeBox.bottomAnchor, constant: 11),
            emptyLabel.leadingAnchor.constraint(greaterThanOrEqualTo: emptyStateView.leadingAnchor),
            emptyLabel.trailingAnchor.constraint(lessThanOrEqualTo: emptyStateView.trailingAnchor),
            emptyLabel.centerXAnchor.constraint(equalTo: emptyStateView.centerXAnchor),

            emptySubtitleLabel.topAnchor.constraint(equalTo: emptyLabel.bottomAnchor, constant: 5),
            emptySubtitleLabel.leadingAnchor.constraint(equalTo: emptyStateView.leadingAnchor),
            emptySubtitleLabel.trailingAnchor.constraint(equalTo: emptyStateView.trailingAnchor),
            emptySubtitleLabel.bottomAnchor.constraint(equalTo: emptyStateView.bottomAnchor),
        ])
    }

    private func setupMetadataFooterViews() {
        footerDivider.translatesAutoresizingMaskIntoConstraints = false
        addSubview(footerDivider)

        footerView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(footerView)

        let appKeyLabel = makeMetaKeyLabel("来源应用")
        let firstKeyLabel = makeMetaKeyLabel("首次复制")
        let lastKeyLabel = makeMetaKeyLabel("最近复制")
        let countKeyLabel = makeMetaKeyLabel("复制次数")

        for valueLabel in [appValueLabel, firstCopiedValueLabel, lastCopiedValueLabel, copyCountValueLabel] {
            valueLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .regular)
            valueLabel.textColor = .labelColor
            valueLabel.lineBreakMode = .byTruncatingTail
            valueLabel.translatesAutoresizingMaskIntoConstraints = false
        }
        appValueLabel.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)

        rightMetaDetailLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        rightMetaDetailLabel.textColor = .secondaryLabelColor
        rightMetaDetailLabel.alignment = .right
        rightMetaDetailLabel.lineBreakMode = .byTruncatingTail
        rightMetaDetailLabel.translatesAutoresizingMaskIntoConstraints = false

        appIconView.imageScaling = .scaleProportionallyUpOrDown
        appIconView.translatesAutoresizingMaskIntoConstraints = false

        let countSpacer = NSView()
        countSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let appRow = NSStackView(views: [appKeyLabel, appIconView, appValueLabel, countSpacer, countKeyLabel, copyCountValueLabel])
        appRow.orientation = .horizontal
        appRow.spacing = 5
        appRow.alignment = .centerY
        appRow.translatesAutoresizingMaskIntoConstraints = false

        let lastSpacer = NSView()
        lastSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let lastRow = NSStackView(views: [lastKeyLabel, lastCopiedValueLabel, lastSpacer, rightMetaDetailLabel])
        lastRow.orientation = .horizontal
        lastRow.spacing = 6
        lastRow.alignment = .centerY
        lastRow.translatesAutoresizingMaskIntoConstraints = false

        let firstRow = NSStackView(views: [firstKeyLabel, firstCopiedValueLabel])
        firstRow.orientation = .horizontal
        firstRow.spacing = 6
        firstRow.alignment = .centerY
        firstRow.translatesAutoresizingMaskIntoConstraints = false

        let metaStack = NSStackView(views: [appRow, lastRow, firstRow])
        metaStack.orientation = .vertical
        metaStack.alignment = .leading
        metaStack.spacing = 4
        metaStack.translatesAutoresizingMaskIntoConstraints = false
        footerView.addSubview(metaStack)

        NSLayoutConstraint.activate([
            footerDivider.leadingAnchor.constraint(equalTo: leftDivider.trailingAnchor, constant: 14),
            footerDivider.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            footerDivider.bottomAnchor.constraint(equalTo: footerView.topAnchor),
            footerDivider.heightAnchor.constraint(equalToConstant: 0.5),

            footerView.leadingAnchor.constraint(equalTo: leftDivider.trailingAnchor),
            footerView.trailingAnchor.constraint(equalTo: trailingAnchor),
            footerView.bottomAnchor.constraint(equalTo: bottomAnchor),
            footerView.heightAnchor.constraint(equalToConstant: 74),

            appIconView.widthAnchor.constraint(equalToConstant: 14),
            appIconView.heightAnchor.constraint(equalToConstant: 14),

            metaStack.leadingAnchor.constraint(equalTo: footerView.leadingAnchor, constant: 14),
            metaStack.trailingAnchor.constraint(equalTo: footerView.trailingAnchor, constant: -14),
            metaStack.centerYAnchor.constraint(equalTo: footerView.centerYAnchor),

            appRow.widthAnchor.constraint(equalTo: metaStack.widthAnchor),
            lastRow.widthAnchor.constraint(equalTo: metaStack.widthAnchor),
            firstRow.widthAnchor.constraint(equalTo: metaStack.widthAnchor),
        ])
    }

    private func makeMetaKeyLabel(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = NSFont.systemFont(ofSize: 11.5, weight: .regular)
        label.textColor = .secondaryLabelColor
        label.setContentHuggingPriority(.required, for: .horizontal)
        label.setContentCompressionResistancePriority(.required, for: .horizontal)
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }

    // MARK: - Appearance Updates

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    private func updateColors() {
        performWithEffectiveAppearance { isDark in
            if isDark {
                typeBadgeBox.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.08).cgColor
                typeBadgeBox.layer?.borderColor = NSColor.white.withAlphaComponent(0.12).cgColor
                typeBadgeLabel.textColor = .labelColor
                typeBadgeIcon.contentTintColor = .secondaryLabelColor

                imageStageBox.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.04).cgColor
                imageStageBox.layer?.borderColor = NSColor.white.withAlphaComponent(0.13).cgColor

                fileImageStageBox.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.04).cgColor
                fileImageStageBox.layer?.borderColor = NSColor.white.withAlphaComponent(0.13).cgColor

                ocrBox.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.055).cgColor
                ocrBox.layer?.borderColor = NSColor.white.withAlphaComponent(0.11).cgColor

                urlCardBox.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.055).cgColor
                urlCardBox.layer?.borderColor = NSColor.white.withAlphaComponent(0.11).cgColor
                urlFullBox.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.045).cgColor
                urlFullBox.layer?.borderColor = NSColor.white.withAlphaComponent(0.10).cgColor
                urlGlobeIconBox.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.22).cgColor

                timestampHeroCardBox.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.055).cgColor
                timestampHeroCardBox.layer?.borderColor = NSColor.white.withAlphaComponent(0.11).cgColor
                timestampIconBox.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.22).cgColor

                jwtStatusCardBox.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.055).cgColor
                jwtStatusCardBox.layer?.borderColor = NSColor.white.withAlphaComponent(0.11).cgColor
                jwtIconBox.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.22).cgColor
                jwtCodeBox.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.045).cgColor
                jwtCodeBox.layer?.borderColor = NSColor.white.withAlphaComponent(0.10).cgColor

                emptyIconBadgeBox.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.045).cgColor
                emptyIconBadgeBox.layer?.borderColor = NSColor.white.withAlphaComponent(0.10).cgColor
            } else {
                typeBadgeBox.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.045).cgColor
                typeBadgeBox.layer?.borderColor = NSColor.black.withAlphaComponent(0.075).cgColor
                typeBadgeLabel.textColor = .labelColor
                typeBadgeIcon.contentTintColor = .secondaryLabelColor

                imageStageBox.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.028).cgColor
                imageStageBox.layer?.borderColor = NSColor.black.withAlphaComponent(0.095).cgColor

                fileImageStageBox.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.028).cgColor
                fileImageStageBox.layer?.borderColor = NSColor.black.withAlphaComponent(0.095).cgColor

                ocrBox.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.032).cgColor
                ocrBox.layer?.borderColor = NSColor.black.withAlphaComponent(0.075).cgColor

                urlCardBox.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.032).cgColor
                urlCardBox.layer?.borderColor = NSColor.black.withAlphaComponent(0.075).cgColor
                urlFullBox.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.028).cgColor
                urlFullBox.layer?.borderColor = NSColor.black.withAlphaComponent(0.072).cgColor
                urlGlobeIconBox.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.11).cgColor

                timestampHeroCardBox.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.032).cgColor
                timestampHeroCardBox.layer?.borderColor = NSColor.black.withAlphaComponent(0.075).cgColor
                timestampIconBox.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.11).cgColor

                jwtStatusCardBox.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.032).cgColor
                jwtStatusCardBox.layer?.borderColor = NSColor.black.withAlphaComponent(0.075).cgColor
                jwtIconBox.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.11).cgColor
                jwtCodeBox.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.032).cgColor
                jwtCodeBox.layer?.borderColor = NSColor.black.withAlphaComponent(0.075).cgColor

                emptyIconBadgeBox.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.028).cgColor
                emptyIconBadgeBox.layer?.borderColor = NSColor.black.withAlphaComponent(0.072).cgColor
            }

            updateURLSecurityPillAppearance(isDark: isDark)
            updateJWTExpirationPillAppearance(isDark: isDark)
            updateTextContainerAppearance(isDark: isDark)
            if let jwt = activeParsedJWT {
                jwtTextView.textStorage?.setAttributedString(
                    Self.makeJWTAttributedInspectorText(jwt: jwt, query: activeSearchQuery, isDark: isDark)
                )
            }
            if isCodeStyledText,
               let codeSource = activeCodeSourceText,
               let badge = activeCodeLanguageBadge {
                let highlighted = Self.applyCodeSearchHighlights(
                    to: ClipboardSyntaxHighlighter.formatCodeAttributedString(
                        codeSource,
                        languageBadge: badge,
                        isDark: isDark
                    ),
                    query: activeSearchQuery,
                    isDark: isDark
                )
                textView.textStorage?.setAttributedString(highlighted)
            }
        }
    }

    private func updateURLSecurityPillAppearance(isDark: Bool) {
        if currentURLIsHTTPS {
            urlSecurityDot.layer?.backgroundColor = NSColor.systemGreen.cgColor
            urlSecurityLabel.textColor = isDark
                ? NSColor.systemGreen
                : NSColor(srgbRed: 0.10, green: 0.52, blue: 0.22, alpha: 1.0)
            urlSecurityPillBox.layer?.backgroundColor = NSColor.systemGreen.withAlphaComponent(isDark ? 0.16 : 0.11).cgColor
        } else {
            urlSecurityDot.layer?.backgroundColor = NSColor.systemOrange.cgColor
            urlSecurityLabel.textColor = isDark
                ? NSColor.systemOrange
                : NSColor(srgbRed: 0.68, green: 0.36, blue: 0.04, alpha: 1.0)
            urlSecurityPillBox.layer?.backgroundColor = NSColor.systemOrange.withAlphaComponent(isDark ? 0.16 : 0.11).cgColor
        }
    }

    private func updateJWTExpirationPillAppearance(isDark: Bool) {
        switch currentJWTExpState {
        case .valid:
            jwtExpDot.layer?.backgroundColor = NSColor.systemGreen.cgColor
            jwtExpLabel.textColor = isDark
                ? NSColor.systemGreen
                : NSColor(srgbRed: 0.10, green: 0.52, blue: 0.22, alpha: 1.0)
            jwtExpPillBox.layer?.backgroundColor = NSColor.systemGreen.withAlphaComponent(isDark ? 0.16 : 0.11).cgColor
        case .expired:
            jwtExpDot.layer?.backgroundColor = NSColor.systemOrange.cgColor
            jwtExpLabel.textColor = isDark
                ? NSColor.systemOrange
                : NSColor(srgbRed: 0.68, green: 0.36, blue: 0.04, alpha: 1.0)
            jwtExpPillBox.layer?.backgroundColor = NSColor.systemOrange.withAlphaComponent(isDark ? 0.16 : 0.11).cgColor
        case .none:
            jwtExpDot.layer?.backgroundColor = NSColor.secondaryLabelColor.cgColor
            jwtExpLabel.textColor = .secondaryLabelColor
            jwtExpPillBox.layer?.backgroundColor = (
                isDark ? NSColor.white.withAlphaComponent(0.08) : NSColor.black.withAlphaComponent(0.05)
            ).cgColor
        }
    }

    private func updateTextContainerAppearance(isDark: Bool) {
        if isCodeStyledText {
            textContainerBox.layer?.borderWidth = 0.5
            if isDark {
                textContainerBox.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.045).cgColor
                textContainerBox.layer?.borderColor = NSColor.white.withAlphaComponent(0.10).cgColor
            } else {
                textContainerBox.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.032).cgColor
                textContainerBox.layer?.borderColor = NSColor.black.withAlphaComponent(0.075).cgColor
            }
        } else {
            textContainerBox.layer?.borderWidth = 0
            textContainerBox.layer?.backgroundColor = NSColor.clear.cgColor
            textContainerBox.layer?.borderColor = nil
        }
    }

    // MARK: - Content Binding

    func update(
        record: ClipboardItemRecord?,
        semantic: ClipboardSemanticContent?,
        searchQuery: String = "",
        fullImage: NSImage?,
        filePreviewImage: NSImage?,
        appIcon: NSImage?
    ) {
        guard let record, let semantic else {
            let hasQuery = !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            showEmpty(hasSearchQuery: hasQuery, isFiltered: false)
            return
        }

        setInspectorChromeHidden(false)
        hideAllContentContainers()
        activeSearchQuery = searchQuery
        setActionButtonsEnabled(true)

        // Header badge & summary
        typeBadgeBox.isHidden = false
        let symCfg = NSImage.SymbolConfiguration(pointSize: 10, weight: .semibold)
        typeBadgeIcon.image = (
            NSImage(systemSymbolName: semantic.typeBadgeSymbol, accessibilityDescription: nil)
            ?? NSImage(systemSymbolName: "doc.text", accessibilityDescription: nil)
        )?.withSymbolConfiguration(symCfg)
        typeBadgeLabel.stringValue = semantic.typeBadgeTitle
        headerSummaryLabel.stringValue = ClipboardFormatting.previewHeaderSummary(for: record, semantic: semantic)

        // Pin state
        pinToListButton.setSymbol(record.isPinned ? "pin.fill" : "pin")
        pinToListButton.isActiveAccent = record.isPinned
        pinToListButton.toolTip = record.isPinned ? "取消固定 (⌥P)" : "固定到列表顶部 (⌥P)"

        // Footer metadata
        appIconView.image = appIcon
        if appIcon?.isTemplate == true {
            appIconView.contentTintColor = .secondaryLabelColor
        } else {
            appIconView.contentTintColor = nil
        }
        appValueLabel.stringValue = record.sourceAppName ?? "未知应用"
        firstCopiedValueLabel.stringValue = ClipboardFormatting.formatChineseDate(record.firstCopiedAt)
        lastCopiedValueLabel.stringValue = ClipboardFormatting.formatChineseDate(record.lastCopiedAt)
        copyCountValueLabel.stringValue = "\(record.copyCount) 次"
        var detailParts: [String] = []
        if record.contentType == .image, record.dpiScale >= 1.8 {
            detailParts.append("@\(Int(round(record.dpiScale)))x Retina")
        }
        if record.isPinned {
            detailParts.append("已固定")
        }
        rightMetaDetailLabel.stringValue = detailParts.joined(separator: " · ")

        switch semantic {
        case .image:
            imagePreviewContainer.isHidden = false
            previewImageView.image = fullImage

            let ocr = record.ocrText?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !ocr.isEmpty {
                contextualActionPill.configure(
                    symbolName: "doc.text.viewfinder",
                    title: "复制图中文字",
                    tooltip: "将识别到的图中文字复制到剪贴板"
                )
                contextualActionHandler = { [weak self] in self?.onCopyOCRText?() }
                contextualActionPill.isHidden = false

                ocrBox.isHidden = false
                performWithEffectiveAppearance { isDark in
                    ocrTextView.textStorage?.setAttributedString(
                        Self.makePreviewHighlightedText(
                            ocr,
                            query: searchQuery,
                            font: NSFont.systemFont(ofSize: 11.5, weight: .regular),
                            lineSpacing: 2.5,
                            isDark: isDark
                        )
                    )
                }
                ocrScrollView.contentView.scroll(to: .zero)
                ocrScrollView.reflectScrolledClipView(ocrScrollView.contentView)
                imageStageBottomToContainerConstraint.isActive = false
                imageStageBottomToOCRConstraint.isActive = true
            } else {
                ocrBox.isHidden = true
                ocrTextView.string = ""
                imageStageBottomToOCRConstraint.isActive = false
                imageStageBottomToContainerConstraint.isActive = true
            }

        case .color(let color):
            colorPreviewContainer.isHidden = false
            colorHeroSwatch.parsedColor = color
            colorHeroHexLabel.stringValue = color.hexString
            colorHeroSubLabel.stringValue = color.rgbString

            let heroTextColor: NSColor = color.prefersDarkForeground
                ? NSColor.black.withAlphaComponent(0.86)
                : NSColor.white.withAlphaComponent(0.96)
            colorHeroHexLabel.textColor = heroTextColor
            colorHeroSubLabel.textColor = heroTextColor.withAlphaComponent(0.78)

            let values = [color.hexString, color.rgbString, color.hslString, color.swiftColorString]
            for (idx, row) in colorSpecRowViews.enumerated() where idx < values.count {
                row.valueString = values[idx]
            }

            contextualActionPill.configure(
                symbolName: "eyedropper",
                title: "复制 HEX",
                tooltip: "复制标准 HEX 色值 (\(color.hexString))"
            )
            contextualActionHandler = { [weak self] in
                self?.onCopyColorValue?(color.hexString)
            }
            contextualActionPill.isHidden = false

        case .timestamp(let ts):
            timestampPreviewContainer.isHidden = false
            timestampLocalHeroLabel.stringValue = ts.localFormattedString
            timestampRelativeSubLabel.stringValue = "\(ts.localTimeZoneBadge) 本地时区 · \(ts.relativeDescription())"

            let tsValues = [
                ts.localFormattedString,
                ts.utcISO8601String,
                "\(ts.epochSeconds)",
                "\(ts.epochMilliseconds)",
            ]
            for (idx, row) in timestampSpecRows.enumerated() where idx < tsValues.count {
                row.valueString = tsValues[idx]
            }

            timestampISOHandler = { [weak self] in
                self?.onCopyTransformedJSON?(ts.utcISO8601String, "已复制 ISO 8601")
            }

            contextualActionPill.configure(
                symbolName: "clock",
                title: "复制本地时间",
                shortcut: "⌘↩",
                tooltip: "复制格式化本地时间到剪贴板 (⌘↩)"
            )
            contextualActionHandler = { [weak self] in
                self?.onCopyTransformedJSON?(ts.localFormattedString, "已复制本地时间")
            }
            contextualActionPill.isHidden = false

        case .jwt(let jwt):
            jwtPreviewContainer.isHidden = false
            activeParsedJWT = jwt
            currentJWTExpState = jwt.expirationState()
            jwtClaimsSummaryLabel.stringValue = jwt.claimsSummaryTitle
            jwtExpLabel.stringValue = jwt.expirationBadgeText()

            performWithEffectiveAppearance { isDark in
                updateJWTExpirationPillAppearance(isDark: isDark)
                jwtTextView.textStorage?.setAttributedString(
                    Self.makeJWTAttributedInspectorText(jwt: jwt, query: searchQuery, isDark: isDark)
                )
            }
            jwtScrollView.contentView.scroll(to: .zero)
            jwtScrollView.reflectScrolledClipView(jwtScrollView.contentView)

            contextualActionPill.configure(
                symbolName: "curlybraces",
                title: "复制解码 JSON",
                shortcut: "⌘↩",
                tooltip: "复制解码后的 Header 与 Payload JSON (⌘↩)"
            )
            contextualActionHandler = { [weak self] in
                self?.onCopyTransformedJSON?(jwt.combinedDecodedJSON, "已复制解码 JSON")
            }
            contextualActionPill.isHidden = false

        case .url(let urlSummary):
            urlPreviewContainer.isHidden = false
            currentURLIsHTTPS = urlSummary.isSecureHTTPS
            urlHostLabel.stringValue = urlSummary.host
            urlSecurityLabel.stringValue = urlSummary.isSecureHTTPS ? "HTTPS 加密" : "HTTP 明文"
            urlHostSpecRow.valueString = urlSummary.host
            urlPathSpecRow.valueString = urlSummary.pathSummary
            performWithEffectiveAppearance { isDark in
                updateURLSecurityPillAppearance(isDark: isDark)
            }

            let para = NSMutableParagraphStyle()
            para.lineSpacing = 4.0
            para.lineBreakMode = .byWordWrapping
            let softWrappedURL = Self.insertURLSoftBreaks(urlSummary.rawString)
            urlFullStringTextView.textStorage?.setAttributedString(
                NSAttributedString(
                    string: softWrappedURL,
                    attributes: [
                        .font: NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular),
                        .foregroundColor: NSColor.labelColor,
                        .paragraphStyle: para,
                    ]
                )
            )
            urlFullScrollView.contentView.scroll(to: .zero)
            urlFullScrollView.reflectScrolledClipView(urlFullScrollView.contentView)

            contextualActionPill.configure(
                symbolName: "safari",
                title: "在浏览器中打开",
                shortcut: "⌘↩",
                tooltip: "在默认浏览器中打开链接 (⌘↩)"
            )
            contextualActionHandler = { [weak self] in
                self?.onOpenURL?(urlSummary.url)
            }
            contextualActionPill.isHidden = false

        case .file(let fileSummary):
            filePreviewContainer.isHidden = false
            if let filePreviewImage {
                fileImageStageBox.isHidden = false
                filePreviewImageView.image = filePreviewImage
                fileListTopToEdgeConstraint.isActive = false
                fileListTopToImageConstraint.isActive = true
            } else {
                fileImageStageBox.isHidden = true
                filePreviewImageView.image = nil
                fileListTopToImageConstraint.isActive = false
                fileListTopToEdgeConstraint.isActive = true
            }

            rebuildFileEntryCards(for: fileSummary)
            fileListScrollView.contentView.scroll(to: .zero)
            fileListScrollView.reflectScrolledClipView(fileListScrollView.contentView)

            if fileSummary.anyExists {
                contextualActionPill.configure(
                    symbolName: "folder",
                    title: "在访达中显示",
                    shortcut: "⌘↩",
                    tooltip: "在访达中定位所选文件 (⌘↩)"
                )
                contextualActionHandler = { [weak self] in
                    self?.onRevealInFinder?(fileSummary)
                }
                contextualActionPill.isHidden = false
            }

        case .text(let flavor, _, _):
            textContainerBox.isHidden = false
            isCodeStyledText = flavor.isMonospaced
            let rawText = record.textContent ?? ""

            switch flavor {
            case .code(let languageBadge):
                let displayCodeText: String
                if languageBadge == "JSON", let jsonInfo = ClipboardJSONFormatter.inspect(rawText) {
                    displayCodeText = jsonInfo.prettyPrinted
                    let byteCount = Int64(max(record.byteSize, rawText.utf8.count))
                    if jsonInfo.wasOriginallyMinified {
                        headerSummaryLabel.stringValue = "已自动格式化预览"
                        var jsonMetaParts = ["单行原稿", ClipboardFormatting.formatBytes(byteCount)]
                        if record.isPinned {
                            jsonMetaParts.append("已固定")
                        }
                        rightMetaDetailLabel.stringValue = jsonMetaParts.joined(separator: " · ")

                        contextualActionPill.configure(
                            symbolName: "curlybraces",
                            title: "复制格式化 JSON",
                            shortcut: "⌘↩",
                            tooltip: "复制 2 空格缩进的格式化 JSON 到剪贴板 (⌘↩)"
                        )
                        contextualActionHandler = { [weak self] in
                            self?.onCopyTransformedJSON?(jsonInfo.prettyPrinted, "已复制格式化 JSON")
                        }
                    } else {
                        headerSummaryLabel.stringValue = "\(jsonInfo.prettyLineCount) 行 · \(ClipboardFormatting.formatBytes(byteCount))"
                        contextualActionPill.configure(
                            symbolName: "arrow.down.right.and.arrow.up.left",
                            title: "复制压缩 JSON",
                            shortcut: "⌘↩",
                            tooltip: "复制单行压缩 JSON 到剪贴板 (⌘↩)"
                        )
                        contextualActionHandler = { [weak self] in
                            self?.onCopyTransformedJSON?(jsonInfo.minified, "已复制压缩 JSON")
                        }
                    }
                    contextualActionPill.isHidden = false
                } else {
                    displayCodeText = rawText
                }

                activeCodeSourceText = displayCodeText
                activeCodeLanguageBadge = languageBadge
                textView.textContainerInset = NSSize(width: 12, height: 10)
                performWithEffectiveAppearance { isDark in
                    updateTextContainerAppearance(isDark: isDark)
                    let highlighted = Self.applyCodeSearchHighlights(
                        to: ClipboardSyntaxHighlighter.formatCodeAttributedString(
                            displayCodeText,
                            languageBadge: languageBadge,
                            isDark: isDark
                        ),
                        query: searchQuery,
                        isDark: isDark
                    )
                    textView.textStorage?.setAttributedString(highlighted)
                }

            case .prose:
                activeCodeSourceText = nil
                activeCodeLanguageBadge = nil
                textView.textContainerInset = NSSize(width: 2, height: 6)
                performWithEffectiveAppearance { isDark in
                    updateTextContainerAppearance(isDark: isDark)
                    textView.textStorage?.setAttributedString(
                        Self.makePreviewHighlightedText(
                            rawText,
                            query: searchQuery,
                            font: NSFont.systemFont(ofSize: 13.5, weight: .regular),
                            lineSpacing: 4.5,
                            isDark: isDark
                        )
                    )
                }
            }

            textScrollView.contentView.scroll(to: .zero)
            textScrollView.reflectScrolledClipView(textScrollView.contentView)
        }
    }

    private static func applyCodeSearchHighlights(
        to attributed: NSAttributedString,
        query: String,
        isDark: Bool
    ) -> NSAttributedString {
        let ranges = ClipboardFormatting.highlightRanges(in: attributed.string, query: query)
        guard !ranges.isEmpty else { return attributed }
        let mutable = NSMutableAttributedString(attributedString: attributed)
        let bg = NSColor.controlAccentColor.withAlphaComponent(isDark ? 0.32 : 0.17)
        for r in ranges {
            mutable.addAttribute(.backgroundColor, value: bg, range: r)
        }
        return mutable
    }

    private static func makeJWTAttributedInspectorText(
        jwt: ClipboardParsedJWT,
        query: String,
        isDark: Bool
    ) -> NSAttributedString {
        let headingPara = NSMutableParagraphStyle()
        headingPara.paragraphSpacing = 4.0
        let headingAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 10.5, weight: .semibold),
            .foregroundColor: NSColor.secondaryLabelColor,
            .paragraphStyle: headingPara,
        ]

        let combined = NSMutableAttributedString()
        combined.append(NSAttributedString(string: "HEADER · 头部声明\n", attributes: headingAttrs))
        combined.append(
            ClipboardSyntaxHighlighter.formatCodeAttributedString(
                jwt.headerPrettyJSON,
                languageBadge: "JSON",
                isDark: isDark
            )
        )
        combined.append(NSAttributedString(string: "\n\nPAYLOAD · 载荷数据\n", attributes: headingAttrs))
        combined.append(
            ClipboardSyntaxHighlighter.formatCodeAttributedString(
                jwt.payloadPrettyJSON,
                languageBadge: "JSON",
                isDark: isDark
            )
        )
        return applyCodeSearchHighlights(to: combined, query: query, isDark: isDark)
    }

    private static func makePreviewHighlightedText(
        _ text: String,
        query: String,
        font: NSFont,
        lineSpacing: CGFloat,
        isDark: Bool
    ) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = lineSpacing
        let attr = NSMutableAttributedString(
            string: text,
            attributes: [
                .font: font,
                .foregroundColor: NSColor.labelColor,
                .paragraphStyle: paragraph,
            ]
        )
        let ranges = ClipboardFormatting.highlightRanges(in: text, query: query)
        if !ranges.isEmpty {
            let bg = NSColor.controlAccentColor.withAlphaComponent(isDark ? 0.28 : 0.16)
            for r in ranges {
                attr.addAttribute(.backgroundColor, value: bg, range: r)
            }
        }
        return attr
    }

    private static func insertURLSoftBreaks(_ rawURL: String) -> String {
        guard rawURL.count > 48 else { return rawURL }
        var out = String()
        out.reserveCapacity(rawURL.count + 8)
        let scalars = Array(rawURL.unicodeScalars)
        for i in 0..<scalars.count {
            let s = scalars[i]
            out.unicodeScalars.append(s)
            if s == "/" {
                let prevIsColon = (i > 0 && scalars[i - 1] == ":")
                let prevIsSlash = (i > 0 && scalars[i - 1] == "/")
                let nextIsSlash = (i + 1 < scalars.count && scalars[i + 1] == "/")
                if !prevIsColon && !prevIsSlash && !nextIsSlash && i + 1 < scalars.count {
                    out.unicodeScalars.append("\u{200B}")
                }
            } else if (s == "?" || s == "&" || s == "=") && i + 1 < scalars.count {
                out.unicodeScalars.append("\u{200B}")
            }
        }
        return out
    }

    private func rebuildFileEntryCards(for summary: ClipboardFileSummary) {
        for subview in fileListStack.arrangedSubviews {
            fileListStack.removeArrangedSubview(subview)
            subview.removeFromSuperview()
        }

        for entry in summary.entries {
            let icon = ClipboardFormatting.fileIcon(for: entry, size: 28)
            let card = ClipboardFileItemCardView(entry: entry, icon: icon)
            card.translatesAutoresizingMaskIntoConstraints = false
            fileListStack.addArrangedSubview(card)
            card.widthAnchor.constraint(equalTo: fileListStack.widthAnchor).isActive = true
        }
    }

    private func hideAllContentContainers() {
        emptyStateView.isHidden = true
        textContainerBox.isHidden = true
        imagePreviewContainer.isHidden = true
        colorPreviewContainer.isHidden = true
        timestampPreviewContainer.isHidden = true
        jwtPreviewContainer.isHidden = true
        urlPreviewContainer.isHidden = true
        filePreviewContainer.isHidden = true
        contextualActionPill.isHidden = true
        contextualActionHandler = nil
        timestampISOHandler = nil
        activeCodeSourceText = nil
        activeCodeLanguageBadge = nil
        activeParsedJWT = nil
        activeSearchQuery = ""
    }

    private func setInspectorChromeHidden(_ hidden: Bool) {
        toolbarView.isHidden = hidden
        headerDivider.isHidden = hidden
        contentArea.isHidden = hidden
        footerDivider.isHidden = hidden
        footerView.isHidden = hidden
    }

    func showEmpty(
        title: String = "暂无可预览内容",
        hasSearchQuery: Bool = false,
        isFiltered: Bool = false
    ) {
        clearForIdle()
        hideAllContentContainers()
        setInspectorChromeHidden(true)

        typeBadgeBox.isHidden = true
        headerSummaryLabel.stringValue = ""

        let symbolName = (hasSearchQuery || isFiltered) ? "sidebar.right" : "doc.richtext"
        let emptyConfig = NSImage.SymbolConfiguration(pointSize: 18.5, weight: .light)
        emptyIconView.image = (
            NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)
            ?? NSImage(systemSymbolName: "sidebar.right", accessibilityDescription: nil)
        )?.withSymbolConfiguration(emptyConfig)

        emptyLabel.stringValue = title
        if hasSearchQuery {
            emptySubtitleLabel.stringValue = "按 ESC 清空搜索词，或按 Tab 切换筛选分类"
        } else if isFiltered {
            emptySubtitleLabel.stringValue = "按 Tab 切换筛选分类，或按 ⌘1 查看全部记录"
        } else {
            emptySubtitleLabel.stringValue = "复制文本、图片、链接或文件后将在此显示详情"
        }
        emptyStateView.isHidden = false

        setActionButtonsEnabled(false)
        pinToListButton.setSymbol("pin")
        pinToListButton.isActiveAccent = false

        appIconView.image = nil
        appValueLabel.stringValue = "—"
        firstCopiedValueLabel.stringValue = "—"
        lastCopiedValueLabel.stringValue = "—"
        copyCountValueLabel.stringValue = "0"
        rightMetaDetailLabel.stringValue = ""
    }

    func clearForIdle() {
        previewImageView.image = nil
        filePreviewImageView.image = nil
        colorHeroSwatch.parsedColor = nil
        activeCodeSourceText = nil
        activeCodeLanguageBadge = nil
        activeParsedJWT = nil
        textView.string = ""
        ocrTextView.string = ""
        urlFullStringTextView.string = ""
        jwtTextView.string = ""
        appIconView.image = nil
        contextualActionHandler = nil
        timestampISOHandler = nil

        for subview in fileListStack.arrangedSubviews {
            fileListStack.removeArrangedSubview(subview)
            subview.removeFromSuperview()
        }
    }

    private func setActionButtonsEnabled(_ enabled: Bool) {
        pinToDesktopButton.isEnabled = enabled
        pinToListButton.isEnabled = enabled
        pasteButton.isEnabled = enabled
        deleteButton.isEnabled = enabled
    }

    @objc private func handlePinToDesktop() { onPinToDesktop?() }
    @objc private func handleTogglePinList() { onTogglePinList?() }
    @objc private func handlePaste() { onPaste?() }
    @objc private func handleDelete() { onDelete?() }
}

// MARK: - Helper Subviews for Preview Cards

/// Renders an aspect-fitted preview image with a soft elevation shadow and crisp adaptive inner/outer rim
/// directly hugging the fitted image bounds so dark screenshots stay distinct on dark stages and white
/// screenshots stay distinct on light stages.
private final class ClipboardFittedImagePreviewView: NSView {
    var image: NSImage? {
        didSet { needsDisplay = true }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let image, image.size.width > 0, image.size.height > 0 else { return }
        let avail = bounds.insetBy(dx: 4, dy: 4)
        guard avail.width > 4, avail.height > 4 else { return }

        let scale = min(1.0, min(avail.width / image.size.width, avail.height / image.size.height))
        let fittedW = max(1, round(image.size.width * scale))
        let fittedH = max(1, round(image.size.height * scale))
        let imgRect = NSRect(
            x: round(avail.midX - fittedW / 2),
            y: round(avail.midY - fittedH / 2),
            width: fittedW,
            height: fittedH
        )
        let cornerRadius: CGFloat = 6.5
        let isDark = clipPinIsDark

        // 1. Subtle elevation shadow + neutral backing
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowBlurRadius = isDark ? 10 : 7
        shadow.shadowOffset = NSSize(width: 0, height: -2)
        shadow.shadowColor = NSColor.black.withAlphaComponent(isDark ? 0.44 : 0.10)
        shadow.set()

        let backingPath = NSBezierPath(roundedRect: imgRect, xRadius: cornerRadius, yRadius: cornerRadius)
        (isDark ? NSColor(calibratedWhite: 0.13, alpha: 1.0) : NSColor.white).setFill()
        backingPath.fill()
        NSGraphicsContext.restoreGraphicsState()

        // 2. Clipped high-interpolation image draw
        NSGraphicsContext.saveGraphicsState()
        let clipPath = NSBezierPath(roundedRect: imgRect, xRadius: cornerRadius, yRadius: cornerRadius)
        clipPath.addClip()
        NSGraphicsContext.current?.imageInterpolation = .high
        image.draw(
            in: imgRect,
            from: .zero,
            operation: .sourceOver,
            fraction: 1.0,
            respectFlipped: true,
            hints: nil
        )
        NSGraphicsContext.restoreGraphicsState()

        // 3. Adaptive dual rim hugging exact fitted image bounds
        if isDark {
            let outerShadowPath = NSBezierPath(
                roundedRect: imgRect.insetBy(dx: -0.5, dy: -0.5),
                xRadius: cornerRadius + 0.5,
                yRadius: cornerRadius + 0.5
            )
            outerShadowPath.lineWidth = 0.6
            NSColor.black.withAlphaComponent(0.48).setStroke()
            outerShadowPath.stroke()

            let innerRimPath = NSBezierPath(
                roundedRect: imgRect.insetBy(dx: 0.35, dy: 0.35),
                xRadius: max(1, cornerRadius - 0.35),
                yRadius: max(1, cornerRadius - 0.35)
            )
            innerRimPath.lineWidth = 0.85
            NSColor.white.withAlphaComponent(0.18).setStroke()
            innerRimPath.stroke()
        } else {
            let outerRimPath = NSBezierPath(
                roundedRect: imgRect.insetBy(dx: -0.3, dy: -0.3),
                xRadius: cornerRadius + 0.3,
                yRadius: cornerRadius + 0.3
            )
            outerRimPath.lineWidth = 0.65
            NSColor.black.withAlphaComponent(0.10).setStroke()
            outerRimPath.stroke()

            let innerRimPath = NSBezierPath(
                roundedRect: imgRect.insetBy(dx: 0.4, dy: 0.4),
                xRadius: max(1, cornerRadius - 0.4),
                yRadius: max(1, cornerRadius - 0.4)
            )
            innerRimPath.lineWidth = 0.5
            NSColor.white.withAlphaComponent(0.55).setStroke()
            innerRimPath.stroke()
        }
    }
}

/// Ensures manual text selection & Cmd+C inside the code preview strips soft-wrap `\u{200B}` markers
/// and leading line-number gutter tabs cleanly.
private final class ClipboardCodeSafeTextView: NSTextView {
    override func writeSelection(to pboard: NSPasteboard, types: [NSPasteboard.PasteboardType]) -> Bool {
        let range = selectedRange()
        guard range.length > 0, let nsStr = string as NSString?, NSMaxRange(range) <= nsStr.length else {
            return super.writeSelection(to: pboard, types: types)
        }
        var raw = nsStr.substring(with: range).replacingOccurrences(of: "\u{200B}", with: "")
        raw = raw
            .components(separatedBy: "\n")
            .map { line in
                if let tabIdx = line.firstIndex(of: "\t") {
                    let prefix = line[..<tabIdx].trimmingCharacters(in: .whitespaces)
                    if !prefix.isEmpty && prefix.allSatisfy(\.isNumber) {
                        return String(line[line.index(after: tabIdx)...])
                    }
                }
                return line
            }
            .joined(separator: "\n")
        pboard.clearContents()
        return pboard.setString(raw, forType: .string)
    }
}

private final class ClipboardFlippedStackDocumentView: NSView {
    override var isFlipped: Bool { true }
}

private final class ClipboardColorSpecRowView: NSView {
    var onCopy: ((String) -> Void)?
    private let keyLabel = NSTextField(labelWithString: "")
    private let valueLabel = NSTextField(labelWithString: "")
    private let copyHintLabel = NSTextField(labelWithString: "复制")
    private var trackingAreaRef: NSTrackingArea?
    private var isHovered = false

    var valueString: String = "" {
        didSet {
            valueLabel.stringValue = valueString
        }
    }

    init(label: String, keyWidth: CGFloat = 44) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 7
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.borderWidth = 0.5

        keyLabel.stringValue = label
        keyLabel.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
        keyLabel.textColor = .secondaryLabelColor
        keyLabel.setContentHuggingPriority(.required, for: .horizontal)
        keyLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        keyLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(keyLabel)

        valueLabel.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
        valueLabel.textColor = .labelColor
        valueLabel.lineBreakMode = .byTruncatingMiddle
        valueLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        valueLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(valueLabel)

        copyHintLabel.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        copyHintLabel.textColor = .controlAccentColor
        copyHintLabel.isHidden = true
        copyHintLabel.setContentHuggingPriority(.required, for: .horizontal)
        copyHintLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        copyHintLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(copyHintLabel)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 29),
            keyLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            keyLabel.widthAnchor.constraint(equalToConstant: keyWidth),
            keyLabel.centerYAnchor.constraint(equalTo: centerYAnchor),

            valueLabel.leadingAnchor.constraint(equalTo: keyLabel.trailingAnchor, constant: 6),
            valueLabel.trailingAnchor.constraint(lessThanOrEqualTo: copyHintLabel.leadingAnchor, constant: -8),
            valueLabel.centerYAnchor.constraint(equalTo: centerYAnchor),

            copyHintLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            copyHintLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])

        updateAppearance()
    }

    required init?(coder: NSCoder) {
        nil
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        copyHintLabel.isHidden = false
        updateAppearance()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        copyHintLabel.isHidden = true
        updateAppearance()
    }

    override func mouseDown(with event: NSEvent) {
        guard !valueString.isEmpty else { return }
        onCopy?(valueString)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateAppearance()
    }

    override func isAccessibilityElement() -> Bool {
        true
    }

    override func accessibilityRole() -> NSAccessibility.Role? {
        .button
    }

    override func accessibilityLabel() -> String? {
        "复制 \(keyLabel.stringValue)：\(valueString)"
    }

    override func accessibilityPerformPress() -> Bool {
        guard !valueString.isEmpty else { return false }
        onCopy?(valueString)
        return true
    }

    private func updateAppearance() {
        performWithEffectiveAppearance { isDark in
            if isDark {
                copyHintLabel.textColor = .white
                layer?.backgroundColor = NSColor.white.withAlphaComponent(isHovered ? 0.095 : 0.048).cgColor
                layer?.borderColor = NSColor.white.withAlphaComponent(isHovered ? 0.16 : 0.09).cgColor
            } else {
                copyHintLabel.textColor = .controlAccentColor
                layer?.backgroundColor = NSColor.black.withAlphaComponent(isHovered ? 0.055 : 0.028).cgColor
                layer?.borderColor = NSColor.black.withAlphaComponent(isHovered ? 0.11 : 0.068).cgColor
            }
        }
    }
}

private final class ClipboardFileItemCardView: NSView {
    private let entry: ClipboardFileEntry
    private let iconView = NSImageView()
    private let nameLabel = NSTextField(labelWithString: "")
    private let pathLabel = NSTextField(labelWithString: "")
    private let statusPillBox = NSView()
    private let statusDot = NSView()
    private let statusLabel = NSTextField(labelWithString: "")

    init(entry: ClipboardFileEntry, icon: NSImage) {
        self.entry = entry
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 8.5
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.borderWidth = 0.5

        iconView.image = icon
        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(iconView)

        nameLabel.stringValue = entry.fileName
        nameLabel.font = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
        nameLabel.textColor = .labelColor
        nameLabel.lineBreakMode = .byTruncatingMiddle
        nameLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        nameLabel.translatesAutoresizingMaskIntoConstraints = false

        pathLabel.stringValue = entry.directoryDisplayPath
        pathLabel.font = NSFont.systemFont(ofSize: 11, weight: .regular)
        pathLabel.textColor = .secondaryLabelColor
        pathLabel.lineBreakMode = .byTruncatingMiddle
        pathLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        pathLabel.translatesAutoresizingMaskIntoConstraints = false

        let textStack = NSStackView(views: [nameLabel, pathLabel])
        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 2
        textStack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(textStack)

        statusPillBox.wantsLayer = true
        statusPillBox.layer?.cornerRadius = 5
        statusPillBox.layer?.cornerCurve = .continuous
        statusPillBox.layer?.masksToBounds = true
        statusPillBox.setContentHuggingPriority(.required, for: .horizontal)
        statusPillBox.setContentCompressionResistancePriority(.required, for: .horizontal)
        statusPillBox.translatesAutoresizingMaskIntoConstraints = false
        addSubview(statusPillBox)

        statusDot.wantsLayer = true
        statusDot.layer?.cornerRadius = 2.5
        statusDot.translatesAutoresizingMaskIntoConstraints = false
        statusPillBox.addSubview(statusDot)

        if entry.exists {
            if entry.isDirectory {
                statusLabel.stringValue = "文件夹"
            } else if let size = entry.byteSize, size > 0 {
                statusLabel.stringValue = ClipboardFormatting.formatBytes(size)
            } else {
                statusLabel.stringValue = "已就绪"
            }
        } else {
            statusLabel.stringValue = "不存在"
        }
        statusLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .medium)
        statusLabel.lineBreakMode = .byClipping
        statusLabel.setContentHuggingPriority(.required, for: .horizontal)
        statusLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusPillBox.addSubview(statusLabel)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 52),

            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 28),
            iconView.heightAnchor.constraint(equalToConstant: 28),

            textStack.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 9),
            textStack.trailingAnchor.constraint(lessThanOrEqualTo: statusPillBox.leadingAnchor, constant: -8),
            textStack.centerYAnchor.constraint(equalTo: centerYAnchor),

            statusPillBox.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            statusPillBox.centerYAnchor.constraint(equalTo: centerYAnchor),
            statusPillBox.heightAnchor.constraint(equalToConstant: 20),

            statusDot.leadingAnchor.constraint(equalTo: statusPillBox.leadingAnchor, constant: 6.5),
            statusDot.centerYAnchor.constraint(equalTo: statusPillBox.centerYAnchor),
            statusDot.widthAnchor.constraint(equalToConstant: 5),
            statusDot.heightAnchor.constraint(equalToConstant: 5),

            statusLabel.leadingAnchor.constraint(equalTo: statusDot.trailingAnchor, constant: 4.5),
            statusLabel.trailingAnchor.constraint(equalTo: statusPillBox.trailingAnchor, constant: -7),
            statusLabel.centerYAnchor.constraint(equalTo: statusPillBox.centerYAnchor),
        ])

        updateAppearance()
    }

    required init?(coder: NSCoder) {
        nil
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateAppearance()
    }

    override func isAccessibilityElement() -> Bool {
        true
    }

    override func accessibilityRole() -> NSAccessibility.Role? {
        .group
    }

    override func accessibilityLabel() -> String? {
        "\(entry.fileName)，\(statusLabel.stringValue)，路径 \(entry.directoryDisplayPath)"
    }

    private func updateAppearance() {
        performWithEffectiveAppearance { isDark in
            if isDark {
                layer?.backgroundColor = NSColor.white.withAlphaComponent(0.05).cgColor
                layer?.borderColor = NSColor.white.withAlphaComponent(0.10).cgColor
            } else {
                layer?.backgroundColor = NSColor.black.withAlphaComponent(0.028).cgColor
                layer?.borderColor = NSColor.black.withAlphaComponent(0.07).cgColor
            }

            if entry.exists {
                statusDot.layer?.backgroundColor = NSColor.systemGreen.cgColor
                statusLabel.textColor = isDark
                    ? NSColor.systemGreen
                    : NSColor(srgbRed: 0.10, green: 0.52, blue: 0.22, alpha: 1.0)
                statusPillBox.layer?.backgroundColor = NSColor.systemGreen.withAlphaComponent(isDark ? 0.16 : 0.11).cgColor
            } else {
                statusDot.layer?.backgroundColor = NSColor.systemOrange.cgColor
                statusLabel.textColor = isDark
                    ? NSColor.systemOrange
                    : NSColor(srgbRed: 0.68, green: 0.36, blue: 0.04, alpha: 1.0)
                statusPillBox.layer?.backgroundColor = NSColor.systemOrange.withAlphaComponent(isDark ? 0.16 : 0.11).cgColor
            }
        }
    }
}
