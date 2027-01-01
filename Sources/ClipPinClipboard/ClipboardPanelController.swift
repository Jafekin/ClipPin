import AppKit
import ClipPinCore
import Foundation
import UniformTypeIdentifiers

struct ClipboardExportError: Error {
    let message: String
}

struct ClipboardExportSpec {
    enum Payload {
        case data(Data)
        case copyExistingFile(URL)
    }

    let defaultFileName: String
    let allowedContentTypes: [UTType]
    let allowsOtherFileTypes: Bool
    let panelTitle: String
    let payload: Payload
}

public final class ClipboardPanelController: NSObject {
    public static let shared = ClipboardPanelController()

    public var onRequestPinRecord: ((ClipboardItemRecord) -> Void)?

    public var isVisible: Bool {
        panel?.isVisible ?? false
    }

    private static let collapsedWidth: CGFloat = 440
    private static let expandedWidth: CGFloat = 920
    private static let minCollapsedHeight: CGFloat = 188
    private static let minExpandedHeight: CGFloat = 472
    private static let defaultMaxPanelHeight: CGFloat = 588
    private static let topChromeHeight: CGFloat = 77
    private static let footerChromeHeight: CGFloat = 26
    private static let listVerticalPadding: CGFloat = 10
    private static let openSettingsNotification = Notification.Name("com.jafekin.ClipPin.openSettings")

    private var panel: ClipboardFloatingPanel?
    private var listWidthConstraint: NSLayoutConstraint?
    private var previewWidthConstraint: NSLayoutConstraint?
    private var rightPaneBottomConstraint: NSLayoutConstraint?
    private var searchBarView: ClipboardSearchBarView?
    private var filterBarView: ClipboardFilterBarView?
    private var previewToggleButton: ClipboardIconButton?
    private var tableView: ClipboardHoverTableView?
    private var previewPane: ClipboardPreviewPaneView?
    private var footerBarView: ClipboardFooterBarView?
    private var toastView: ClipboardInlineToastView?
    private var emptyListStack: NSStackView?
    private var emptyListIconView: NSImageView?
    private var emptyListLabel: NSTextField?

    private var records: [ClipboardItemRecord] = []
    private var totalMatchingSearchCount: Int = 0
    private var activeFilter: ClipboardFilterCategory = .all
    private var demoRecordsOverride: [ClipboardItemRecord]?
    private var previewExpanded: Bool = false
    private var previousFrontmostApp: NSRunningApplication?

    // Keep the search field anchored through filtering and preview toggles.
    private var pinnedTopLeft: NSPoint?
    private var isUpdatingFrameInternally = false

    // Event monitors & dismissal guards
    private var keyMonitor: Any?
    private var globalMouseMonitor: Any?
    private var localMouseMonitor: Any?
    private var appActivateObserver: NSObjectProtocol?
    private var screenParamsObserver: NSObjectProtocol?
    private var isContextMenuOpen = false
    private var isDraggingSessionActive = false
    private var lastKeyDownHadMarkedText = false
    private var contextMenuTargetRow: Int?
    private var tempDragFileURLs: [URL] = []

    // Ephemeral caches cleared completely whenever closePanel() runs.
    private var thumbnailCache: [Int64: NSImage] = [:]
    private var appIconCache: [String: NSImage] = [:]
    private var fileIconCache: [String: NSImage] = [:]
    private var classificationCache: [Int64: ClipboardSemanticContent] = [:]
    private var lastLoadedPreviewItemID: Int64?
    private var lastLoadedPreviewImage: NSImage?
    private let rowPreviews = FileImagePreviews(
        fitting: NSSize(width: ClipboardRowCellView.imageMaxWidth, height: ClipboardRowCellView.imageMaxHeight)
    )
    private let panePreviews = FileImagePreviews(fitting: ClipboardPreviewPaneView.fileImageMaxSize)
    private var isLoadingRowPreviews = false
    private lazy var fileAccess = SilentFileAccess()

    private override init() {
        super.init()
    }

    public func togglePanel() {
        if isVisible {
            closePanel()
        } else {
            showPanel()
        }
    }

    public func showPanel() {
        showPanel(withRecordsOverride: nil, forcePreviewExpanded: nil)
    }

    public func showPanel(
        withRecordsOverride recordsOverride: [ClipboardItemRecord]?,
        forcePreviewExpanded: Bool? = nil
    ) {
        let mouseLocation = NSEvent.mouseLocation
        var caret: CGRect?
        if let frontApp = NSWorkspace.shared.frontmostApplication,
           frontApp.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            previousFrontmostApp = frontApp
            // Resolve before the panel's search field can take keyboard focus.
            if recordsOverride == nil, AppSettings.shared.clipboardPanelFollowsCaret,
               let primaryTop = NSScreen.screens.first?.frame.maxY,
               let bounds = ClipboardCaret.bounds(in: frontApp.processIdentifier) {
                caret = ClipboardCaret.appKitRect(from: bounds, primaryTop: primaryTop)
            }
        }

        guard let panel = preparePanel(
            withRecordsOverride: recordsOverride, forcePreviewExpanded: forcePreviewExpanded
        ) else { return }
        positionPanel(panel, mouseLocation: mouseLocation, caret: caret)
        installEventMonitors()

        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if recordsOverride != nil || reduceMotion {
            // Deterministic synchronous opacity for demo/snapshot suites & Reduce Motion accessibility.
            panel.alphaValue = 1
            panel.makeKeyAndOrderFront(nil)
            if let searchField = searchBarView?.textField {
                panel.makeFirstResponder(searchField)
            }
        } else {
            panel.alphaValue = 0
            panel.makeKeyAndOrderFront(nil)
            if let searchField = searchBarView?.textField {
                panel.makeFirstResponder(searchField)
            }
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.08
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().alphaValue = 1
            }
        }
    }

    /// Builds the panel and fills its list, without showing it.
    func preparePanel(
        withRecordsOverride recordsOverride: [ClipboardItemRecord]?,
        forcePreviewExpanded: Bool?
    ) -> ClipboardFloatingPanel? {
        demoRecordsOverride = recordsOverride
        previewExpanded = forcePreviewExpanded ?? AppSettings.shared.clipboardPreviewExpanded
        activeFilter = .all
        isContextMenuOpen = false
        isDraggingSessionActive = false
        lastKeyDownHadMarkedText = false
        fileAccess = SilentFileAccess()

        ensurePanelBuilt()

        searchBarView?.textField.stringValue = ""
        searchBarView?.updateClearVisibility()
        filterBarView?.selectedCategory = .all
        toastView?.hideImmediately()
        tableView?.resetHoverState()
        previewToggleButton?.isActive = previewExpanded
        previewPane?.isHidden = !previewExpanded
        rightPaneBottomConstraint?.isActive = previewExpanded

        reloadRecords(keepingSelectionIndex: 0, adjustWindowHeight: false)
        return panel
    }

    public func closePanel() {
        removeEventMonitors()
        toastView?.hideImmediately()
        isContextMenuOpen = false
        isDraggingSessionActive = false
        contextMenuTargetRow = nil
        pinnedTopLeft = nil

        if let panel, panel.isVisible {
            panel.orderOut(nil)
        }

        // Strict idle memory hygiene: release full-res preview, row thumbnails, icons, classifications, and records.
        lastLoadedPreviewItemID = nil
        lastLoadedPreviewImage = nil
        rowPreviews.clear()
        panePreviews.clear()
        thumbnailCache.removeAll(keepingCapacity: false)
        appIconCache.removeAll(keepingCapacity: false)
        fileIconCache.removeAll(keepingCapacity: false)
        classificationCache.removeAll(keepingCapacity: false)
        previewPane?.clearForIdle()
        records.removeAll(keepingCapacity: false)
        totalMatchingSearchCount = 0
        demoRecordsOverride = nil
        tableView?.resetHoverState()
        tableView?.reloadData()
        cleanupTempDragFiles()

        ClipPinStorage.shared.purgeThumbnailMemoryCache()
    }

    private func cleanupTempDragFiles() {
        guard !tempDragFileURLs.isEmpty else { return }
        let fm = FileManager.default
        for url in tempDragFileURLs {
            try? fm.removeItem(at: url)
        }
        tempDragFileURLs.removeAll(keepingCapacity: false)
    }

    public func refreshIfVisible() {
        guard isVisible else { return }
        fileAccess = SilentFileAccess()
        rowPreviews.retryFailed()
        panePreviews.retryFailed()
        classificationCache.removeAll(keepingCapacity: true)
        let previousSelectedID = selectedRecord?.id
        reloadRecords(keepingSelectionID: previousSelectedID, adjustWindowHeight: true)
    }

    public func selectRow(_ row: Int) {
        guard row >= 0, row < records.count, let tableView else { return }
        tableView.suppressHoverUntilMouseMoves()
        if tableView.selectedRow != row {
            tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        }
        tableView.scrollRowToVisible(row)
        tableView.enumerateAvailableRowViews { rowView, index in
            if let cell = rowView.view(atColumn: 0) as? ClipboardRowCellView {
                cell.applySelectionStyle(index == row)
            }
        }
        refreshPreviewPane()
        panel?.contentView?.layoutSubtreeIfNeeded()
    }

    // MARK: - Panel Construction

    private func ensurePanelBuilt() {
        guard panel == nil else { return }

        let targetWidth = previewExpanded ? Self.expandedWidth : Self.collapsedWidth
        let contentRect = NSRect(x: 0, y: 0, width: targetWidth, height: Self.minExpandedHeight)
        let newPanel = ClipboardFloatingPanel(
            contentRect: contentRect,
            styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        newPanel.isFloatingPanel = true
        newPanel.level = .floating
        newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        newPanel.backgroundColor = .clear
        newPanel.isOpaque = false
        newPanel.hasShadow = true
        newPanel.isReleasedWhenClosed = false
        newPanel.hidesOnDeactivate = false
        newPanel.delegate = self

        let vibrancy = ClipboardVibrancyRootView(frame: contentRect)
        newPanel.contentView = vibrancy

        // Bottom full-width status & shortcut hint bar (26pt)
        let footerBar = ClipboardFooterBarView()
        footerBar.moreButton.target = self
        footerBar.moreButton.action = #selector(showMoreActions(_:))
        footerBar.translatesAutoresizingMaskIntoConstraints = false
        vibrancy.addSubview(footerBar)

        // Left list pane
        let leftPane = NSView()
        leftPane.translatesAutoresizingMaskIntoConstraints = false
        vibrancy.addSubview(leftPane)

        let searchBar = ClipboardSearchBarView()
        searchBar.translatesAutoresizingMaskIntoConstraints = false
        searchBar.textField.delegate = self
        searchBar.onClear = { [weak self] in
            guard let self else { return }
            if !self.clearSearchQueryIfNonEmpty() {
                self.refocusSearchField()
            }
        }
        leftPane.addSubview(searchBar)

        let toggleBtn = ClipboardIconButton(
            symbolName: "sidebar.right",
            tooltip: "展开/收起右侧预览面板 (⌘\\)",
            pointSize: 13.5,
            target: self,
            action: #selector(handleTogglePreviewPane)
        )
        toggleBtn.translatesAutoresizingMaskIntoConstraints = false
        leftPane.addSubview(toggleBtn)

        let filterBar = ClipboardFilterBarView()
        filterBar.translatesAutoresizingMaskIntoConstraints = false
        filterBar.onSelectCategory = { [weak self] category in
            self?.selectFilterCategory(category)
        }
        leftPane.addSubview(filterBar)

        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.contentInsets = NSEdgeInsets(top: 2, left: 0, bottom: 8, right: 0)
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        let table = ClipboardHoverTableView()
        table.style = .plain
        table.headerView = nil
        table.backgroundColor = .clear
        table.intercellSpacing = NSSize(width: 0, height: 2)
        table.rowSizeStyle = .custom
        table.selectionHighlightStyle = .none
        table.allowsEmptySelection = true
        table.allowsMultipleSelection = false
        table.focusRingType = .none
        table.refusesFirstResponder = true
        table.usesAutomaticRowHeights = false
        table.verticalMotionCanBeginDrag = true
        table.setDraggingSourceOperationMask(.copy, forLocal: false)
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.target = self
        table.action = #selector(handleTableSingleClick)
        table.doubleAction = #selector(handleTableDoubleClick)
        table.dataSource = self
        table.delegate = self
        table.setAccessibilityLabel("剪贴板历史列表")
        table.onBuildContextMenu = { [weak self] row in
            self?.buildContextMenu(forRow: row)
        }

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("ClipboardColumn"))
        column.width = Self.collapsedWidth
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.sizeLastColumnToFit()
        scrollView.documentView = table
        leftPane.addSubview(scrollView)

        let emptyIcon = NSImageView()
        let emptyCfg = NSImage.SymbolConfiguration(pointSize: 22, weight: .light)
        emptyIcon.image = NSImage(systemSymbolName: "tray", accessibilityDescription: nil)?
            .withSymbolConfiguration(emptyCfg)
        emptyIcon.contentTintColor = .secondaryLabelColor
        emptyIcon.translatesAutoresizingMaskIntoConstraints = false

        let emptyLabel = NSTextField(labelWithString: "复制内容后将自动显示在这里")
        emptyLabel.font = NSFont.systemFont(ofSize: 12.5, weight: .regular)
        emptyLabel.textColor = .secondaryLabelColor
        emptyLabel.alignment = .center
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false

        let emptyStack = NSStackView(views: [emptyIcon, emptyLabel])
        emptyStack.orientation = .vertical
        emptyStack.alignment = .centerX
        emptyStack.spacing = 6
        emptyStack.isHidden = true
        emptyStack.translatesAutoresizingMaskIntoConstraints = false
        leftPane.addSubview(emptyStack)

        // Right preview pane
        let rightPane = ClipboardPreviewPaneView()
        rightPane.translatesAutoresizingMaskIntoConstraints = false
        rightPane.onPinToDesktop = { [weak self] in self?.pinSelectedRecordToDesktop() }
        rightPane.onTogglePinList = { [weak self] in self?.togglePinOnSelectedRecord() }
        rightPane.onPaste = { [weak self] in self?.pasteSelectedRecord(plainTextOnly: false) }
        rightPane.onDelete = { [weak self] in self?.deleteSelectedRecord() }
        rightPane.onCopyOCRText = { [weak self] in self?.copySelectedOCRText() }
        rightPane.onRevealInFinder = { [weak self] summary in self?.revealFilesInFinder(summary) }
        rightPane.onOpenURL = { [weak self] url in self?.openURLInBrowser(url) }
        rightPane.onCopyColorValue = { [weak self] value in self?.copyLiteralValueToClipboard(value) }
        rightPane.onCopyTransformedJSON = { [weak self] output, toastMessage in
            self?.copyTransformedJSON(output, toastMessage: toastMessage)
        }
        vibrancy.addSubview(rightPane)

        // Inline toast overlay
        let toast = ClipboardInlineToastView()
        toast.translatesAutoresizingMaskIntoConstraints = false
        vibrancy.addSubview(toast)

        let listWidth = leftPane.widthAnchor.constraint(equalToConstant: Self.collapsedWidth)
        let previewWidth = rightPane.widthAnchor.constraint(equalToConstant: Self.expandedWidth - Self.collapsedWidth)
        listWidthConstraint = listWidth
        previewWidthConstraint = previewWidth
        let previewBottom = rightPane.bottomAnchor.constraint(equalTo: footerBar.topAnchor)
        previewBottom.isActive = previewExpanded
        rightPaneBottomConstraint = previewBottom

        NSLayoutConstraint.activate([
            footerBar.leadingAnchor.constraint(equalTo: vibrancy.leadingAnchor),
            footerBar.trailingAnchor.constraint(equalTo: vibrancy.trailingAnchor),
            footerBar.bottomAnchor.constraint(equalTo: vibrancy.bottomAnchor),

            leftPane.leadingAnchor.constraint(equalTo: vibrancy.leadingAnchor),
            leftPane.topAnchor.constraint(equalTo: vibrancy.topAnchor),
            leftPane.bottomAnchor.constraint(equalTo: footerBar.topAnchor),
            listWidth,

            searchBar.leadingAnchor.constraint(equalTo: leftPane.leadingAnchor, constant: 10),
            searchBar.topAnchor.constraint(equalTo: leftPane.topAnchor, constant: 10),
            searchBar.heightAnchor.constraint(equalToConstant: 32),
            searchBar.trailingAnchor.constraint(equalTo: toggleBtn.leadingAnchor, constant: -6),

            toggleBtn.trailingAnchor.constraint(equalTo: leftPane.trailingAnchor, constant: -10),
            toggleBtn.centerYAnchor.constraint(equalTo: searchBar.centerYAnchor),
            toggleBtn.widthAnchor.constraint(equalToConstant: 32),
            toggleBtn.heightAnchor.constraint(equalToConstant: 32),

            filterBar.leadingAnchor.constraint(equalTo: leftPane.leadingAnchor, constant: 10),
            filterBar.trailingAnchor.constraint(equalTo: leftPane.trailingAnchor, constant: -10),
            filterBar.topAnchor.constraint(equalTo: searchBar.bottomAnchor, constant: 7),
            filterBar.heightAnchor.constraint(equalToConstant: 24),

            scrollView.leadingAnchor.constraint(equalTo: leftPane.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: leftPane.trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: filterBar.bottomAnchor, constant: 4),
            scrollView.bottomAnchor.constraint(equalTo: leftPane.bottomAnchor),

            emptyStack.centerXAnchor.constraint(equalTo: scrollView.centerXAnchor),
            emptyStack.centerYAnchor.constraint(equalTo: scrollView.centerYAnchor, constant: -4),

            rightPane.leadingAnchor.constraint(equalTo: leftPane.trailingAnchor),
            previewWidth,
            rightPane.topAnchor.constraint(equalTo: vibrancy.topAnchor),

            toast.centerXAnchor.constraint(equalTo: vibrancy.centerXAnchor),
            toast.bottomAnchor.constraint(equalTo: footerBar.topAnchor, constant: -10),
        ])

        rowPreviews.onLoad = { [weak self] path in self?.showRowPreview(at: path) }
        panePreviews.onLoad = { [weak self] path in self?.showPanePreview(at: path) }

        panel = newPanel
        searchBarView = searchBar
        filterBarView = filterBar
        previewToggleButton = toggleBtn
        tableView = table
        previewPane = rightPane
        footerBarView = footerBar
        toastView = toast
        emptyListStack = emptyStack
        emptyListIconView = emptyIcon
        emptyListLabel = emptyLabel
    }

    // MARK: - Panel size and placement

    private func desiredPanelHeight() -> CGFloat {
        let maxHeight = Self.defaultMaxPanelHeight
        let minHeight = previewExpanded ? Self.minExpandedHeight : Self.minCollapsedHeight
        let fixedChrome = Self.topChromeHeight + Self.listVerticalPadding + Self.footerChromeHeight
        if records.isEmpty {
            return minHeight
        }

        if let tableView, tableView.numberOfRows == records.count {
            let lastRowMaxY = ceil(tableView.rect(ofRow: records.count - 1).maxY)
            if lastRowMaxY > 0 {
                let exactNatural = fixedChrome + lastRowMaxY
                return round(max(minHeight, min(exactNatural, maxHeight)))
            }
        }

        var rowsHeight: CGFloat = 0
        for record in records {
            rowsHeight += rowHeight(for: record) + 2
            if rowsHeight + fixedChrome >= maxHeight {
                return maxHeight
            }
        }
        let natural = fixedChrome + rowsHeight
        return round(max(minHeight, min(natural, maxHeight)))
    }

    private func resolveActiveScreen(at mouseLocation: NSPoint) -> NSScreen? {
        NSScreen.screens.first(where: { NSMouseInRect(mouseLocation, $0.frame, false) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
    }

    private var desiredPanelSize: NSSize {
        NSSize(width: previewExpanded ? Self.expandedWidth : Self.collapsedWidth, height: desiredPanelHeight())
    }

    private func fitPanes(to width: CGFloat) {
        // A portrait display may be narrower than the two standard panes.
        let listWidth = previewExpanded ? floor(width * Self.collapsedWidth / Self.expandedWidth) : width
        listWidthConstraint?.constant = listWidth
        if previewExpanded {
            previewWidthConstraint?.constant = width - listWidth
        }
    }

    private func positionPanel(_ panel: NSPanel, mouseLocation: NSPoint, caret: CGRect?) {
        let size = desiredPanelSize
        let caretFrame = caret.flatMap { rect in
            ClipboardPanelPlacement.openingFrame(
                nearCaret: rect, size: size, visibleFrames: NSScreen.screens.map(\.visibleFrame)
            )
        }
        let openingFrame = caretFrame ?? resolveActiveScreen(at: mouseLocation).map { screen in
            let placement = ClipboardPanelPlacement(size: size, visibleFrame: screen.visibleFrame)
            return placement.openingFrame(near: AppSettings.shared.clipboardOpensAtMouse ? mouseLocation : nil)
        }
        isUpdatingFrameInternally = true
        if let frame = openingFrame {
            fitPanes(to: frame.width)
            panel.setFrame(frame, display: true)
        } else {
            fitPanes(to: size.width)
            panel.setContentSize(size)
            panel.center()
        }
        isUpdatingFrameInternally = false
        pinnedTopLeft = NSPoint(x: panel.frame.minX, y: panel.frame.maxY)
        panel.invalidateShadow()
    }

    private func updatePanelFrame(animated: Bool) {
        guard let panel, let visible = (panel.screen ?? NSScreen.main)?.visibleFrame else { return }
        let placement = ClipboardPanelPlacement(size: desiredPanelSize, visibleFrame: visible)
        let anchor = pinnedTopLeft ?? NSPoint(x: panel.frame.minX, y: panel.frame.maxY)
        let frame = placement.frame(topLeft: anchor)
        fitPanes(to: frame.width)
        guard panel.frame != frame else { return }

        let shouldAnimate = animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if shouldAnimate {
            isUpdatingFrameInternally = true
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.14
                ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                panel.animator().setFrame(frame, display: true)
            }, completionHandler: { [weak self, weak panel] in
                self?.isUpdatingFrameInternally = false
                panel?.invalidateShadow()
            })
        } else {
            isUpdatingFrameInternally = true
            panel.setFrame(frame, display: true)
            isUpdatingFrameInternally = false
            panel.invalidateShadow()
        }
    }

    private func updatePreviewPaneVisibility(animated: Bool) {
        previewToggleButton?.isActive = previewExpanded
        previewPane?.isHidden = !previewExpanded
        rightPaneBottomConstraint?.isActive = previewExpanded
        updatePanelFrame(animated: animated)
    }

    // MARK: - Data Loading, Filtering & Classification

    private var selectedRecord: ClipboardItemRecord? {
        guard let row = tableView?.selectedRow, row >= 0, row < records.count else {
            return nil
        }
        return records[row]
    }

    private var currentQuery: String {
        searchBarView?.textField.stringValue ?? ""
    }

    private func semanticContent(for record: ClipboardItemRecord) -> ClipboardSemanticContent {
        if let cached = classificationCache[record.id] {
            return cached
        }
        let classified = ClipboardContentClassifier.classify(record, access: fileAccess)
        classificationCache[record.id] = classified
        return classified
    }

    private func selectFilterCategory(_ category: ClipboardFilterCategory) {
        guard activeFilter != category else {
            refocusSearchField()
            return
        }
        activeFilter = category
        filterBarView?.selectedCategory = category
        let keepID = selectedRecord?.id
        reloadRecords(keepingSelectionIndex: 0, keepingSelectionID: keepID, adjustWindowHeight: true)
        refocusSearchField()
    }

    private func cycleFilterCategory(delta: Int) {
        let all = ClipboardFilterCategory.allCases
        guard let currentIndex = all.firstIndex(of: activeFilter) else { return }
        let nextIndex = (currentIndex + delta + all.count) % all.count
        selectFilterCategory(all[nextIndex])
    }

    private func reloadRecords(
        keepingSelectionIndex preferredIndex: Int? = nil,
        keepingSelectionID: Int64? = nil,
        adjustWindowHeight: Bool = true
    ) {
        let query = currentQuery
        let hasQuery = !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        let searchMatched: [ClipboardItemRecord]
        if let override = demoRecordsOverride {
            searchMatched = override.filter { ClipboardFormatting.matchesQuery($0, query: query) }
        } else {
            let limit = max(AppSettings.shared.maxHistoryItems, 200)
            searchMatched = ClipPinStorage.shared.fetchItems(query: query, limit: limit)
        }

        totalMatchingSearchCount = searchMatched.count

        let filtered: [ClipboardItemRecord]
        if activeFilter == .all {
            filtered = searchMatched
        } else {
            filtered = searchMatched.filter { item in
                activeFilter.matches(record: item, semantic: semanticContent(for: item))
            }
        }

        records = filtered
        let retainedIDs = Set(searchMatched.map(\.id))
        thumbnailCache = thumbnailCache.filter { retainedIDs.contains($0.key) }
        classificationCache = classificationCache.filter { retainedIDs.contains($0.key) }

        let emptyMsg = activeFilter.emptyStateMessage(hasSearchQuery: hasQuery)
        emptyListStack?.isHidden = !records.isEmpty
        emptyListLabel?.stringValue = emptyMsg
        if let emptyListIconView {
            let cfg = NSImage.SymbolConfiguration(pointSize: 22, weight: .light)
            let sym = hasQuery ? "magnifyingglass" : activeFilter.symbolName
            emptyListIconView.image = NSImage(systemSymbolName: sym, accessibilityDescription: nil)?
                .withSymbolConfiguration(cfg)
        }

        footerBarView?.updateCount(
            displayed: records.count,
            totalBeforeFilter: totalMatchingSearchCount,
            isFiltered: activeFilter != .all
        )

        tableView?.resetHoverState()
        tableView?.reloadData()

        if !records.isEmpty {
            let targetIndex: Int
            if let id = keepingSelectionID, let idx = records.firstIndex(where: { $0.id == id }) {
                targetIndex = idx
            } else if let idx = preferredIndex {
                targetIndex = max(0, min(idx, records.count - 1))
            } else {
                targetIndex = 0
            }
            tableView?.selectRowIndexes(IndexSet(integer: targetIndex), byExtendingSelection: false)
            tableView?.scrollRowToVisible(targetIndex)
        } else {
            tableView?.deselectAll(nil)
        }

        if adjustWindowHeight && isVisible {
            updatePanelFrame(animated: false)
        }

        refreshPreviewPane()
    }

    // MARK: - Image & Icon Resolution (Supports Storage Relative Paths & Absolute Demo Paths)

    private func resolvedImageFileURL(for relativeOrAbsolutePath: String?) -> URL? {
        guard let rawPath = relativeOrAbsolutePath, !rawPath.isEmpty else { return nil }
        if rawPath.hasPrefix("/") {
            return URL(fileURLWithPath: rawPath)
        }
        return ClipPinStorage.shared.baseDirectoryURL.appendingPathComponent(rawPath)
    }

    private func thumbnail(for record: ClipboardItemRecord) -> NSImage? {
        guard record.contentType == .image else { return nil }
        if let cached = thumbnailCache[record.id] {
            return cached
        }
        if let loaded = ClipPinStorage.shared.loadThumbnail(for: record) {
            thumbnailCache[record.id] = loaded
            return loaded
        }
        // Fallback for absolute temporary image paths used in isolated snapshot/demo suites.
        for candidatePath in [record.thumbRelPath, record.imageRelPath] {
            if let url = resolvedImageFileURL(for: candidatePath),
               FileManager.default.fileExists(atPath: url.path),
               let cg = ImageCodec.loadCGImage(at: url) {
                let scale = (candidatePath == record.imageRelPath) ? CGFloat(max(1.0, record.dpiScale)) : 1.0
                let img = ImageCodec.makeNSImage(from: cg, dpiScale: scale)
                thumbnailCache[record.id] = img
                return img
            }
        }
        return nil
    }

    private func loadFullPreviewImage(for record: ClipboardItemRecord) -> NSImage? {
        guard record.contentType == .image else { return nil }
        if lastLoadedPreviewItemID == record.id, let cached = lastLoadedPreviewImage {
            return cached
        }
        if let loaded = ClipPinStorage.shared.loadFullImage(for: record) {
            lastLoadedPreviewItemID = record.id
            lastLoadedPreviewImage = loaded
            return loaded
        }
        if let url = resolvedImageFileURL(for: record.imageRelPath),
           FileManager.default.fileExists(atPath: url.path),
           let cg = ImageCodec.loadCGImage(at: url) {
            let img = ImageCodec.makeNSImage(from: cg, dpiScale: CGFloat(max(1.0, record.dpiScale)))
            lastLoadedPreviewItemID = record.id
            lastLoadedPreviewImage = img
            return img
        }
        let fallback = thumbnail(for: record)
        lastLoadedPreviewItemID = record.id
        lastLoadedPreviewImage = fallback
        return fallback
    }

    // MARK: - Previews of Image Files

    /// The file whose picture the row of a record shows. Only records of a single file have one.
    private func rowPreviewPath(for record: ClipboardItemRecord) -> String? {
        guard record.contentType == .file, case .file(let summary) = semanticContent(for: record),
              summary.entries.count == 1, summary.previewImagePath == record.textContent else { return nil }
        return record.textContent
    }

    private func rowPreview(for record: ClipboardItemRecord) -> FileImagePreviews.Preview? {
        // Row heights are needed for the whole list. Do not look for files that have no preview yet.
        guard record.contentType == .file, let path = record.textContent,
              let preview = rowPreviews.preview(at: path), rowPreviewPath(for: record) != nil else { return nil }
        return preview
    }

    private func rowHeight(for record: ClipboardItemRecord) -> CGFloat {
        ClipboardFormatting.rowHeight(
            for: record,
            thumbnail: record.contentType == .image ? thumbnail(for: record) : nil,
            fileImageSize: rowPreview(for: record)?.size,
            maxWidth: ClipboardRowCellView.imageMaxWidth,
            maxHeight: ClipboardRowCellView.imageMaxHeight
        )
    }

    /// Loads the previews for the rows that exist now, once the table has finished creating them.
    private func loadRowPreviews() {
        guard !isLoadingRowPreviews else { return }
        isLoadingRowPreviews = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.isLoadingRowPreviews = false
            var paths: [String] = []
            self.tableView?.enumerateAvailableRowViews { _, row in
                guard row >= 0, row < self.records.count else { return }
                if let path = self.rowPreviewPath(for: self.records[row]) { paths.append(path) }
            }
            self.rowPreviews.load(paths)
        }
    }

    private func showRowPreview(at path: String) {
        guard let tableView, let row = records.firstIndex(where: {
            $0.contentType == .file && $0.textContent == path
        }) else { return }
        let firstVisibleRow = tableView.rows(in: tableView.visibleRect).location
        let oldHeight = tableView.rect(ofRow: row).height
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            tableView.noteHeightOfRows(withIndexesChanged: IndexSet(integer: row))
        }
        tableView.reloadData(forRowIndexes: IndexSet(integer: row), columnIndexes: IndexSet(integer: 0))
        if row < firstVisibleRow {
            // Keep the rows the user is looking at in place.
            let growth = tableView.rect(ofRow: row).height - oldHeight
            tableView.scroll(NSPoint(x: tableView.visibleRect.minX, y: tableView.visibleRect.minY + growth))
        }
        if isVisible {
            updatePanelFrame(animated: false)
        }
    }

    private func showPanePreview(at path: String) {
        guard let record = selectedRecord, case .file(let summary) = semanticContent(for: record),
              summary.previewImagePath == path else { return }
        refreshPreviewPane()
    }

    private func appIcon(for bundleID: String?) -> NSImage {
        let key = bundleID ?? "__unknown__"
        if let cached = appIconCache[key] {
            return cached
        }
        let icon = ClipboardFormatting.appIcon(for: bundleID)
        appIconCache[key] = icon
        return icon
    }

    private func fileIcon(for entry: ClipboardFileEntry) -> NSImage {
        let key = "\(entry.exists ? "1" : "0"):\(entry.path)"
        if let cached = fileIconCache[key] {
            return cached
        }
        let icon = ClipboardFormatting.fileIcon(for: entry, size: 16)
        fileIconCache[key] = icon
        return icon
    }

    private func refreshPreviewPane() {
        guard let previewPane else { return }
        let hasQuery = !currentQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        guard let record = selectedRecord else {
            lastLoadedPreviewItemID = nil
            lastLoadedPreviewImage = nil
            previewPane.showEmpty(
                hasSearchQuery: hasQuery,
                isFiltered: activeFilter != .all
            )
            return
        }

        let semantic = semanticContent(for: record)
        let icon = appIcon(for: record.sourceAppBundleID)

        let fullImage: NSImage?
        if record.contentType == .image {
            fullImage = loadFullPreviewImage(for: record)
        } else {
            lastLoadedPreviewItemID = nil
            lastLoadedPreviewImage = nil
            fullImage = nil
        }

        var filePreviewImage: NSImage?
        if previewExpanded, case .file(let summary) = semantic, let path = summary.previewImagePath {
            panePreviews.load([path])
            // Until the larger one is ready, the one from the list takes its place.
            filePreviewImage = panePreviews.preview(at: path)?.image ?? rowPreviews.preview(at: path)?.image
        }

        previewPane.update(
            record: record,
            semantic: semantic,
            searchQuery: currentQuery,
            fullImage: fullImage,
            filePreviewImage: filePreviewImage,
            appIcon: icon
        )
    }

    private func refocusSearchField() {
        guard let panel, let searchField = searchBarView?.textField else { return }
        if (panel.firstResponder as? NSTextView)?.delegate as AnyObject? !== searchField {
            panel.makeFirstResponder(searchField)
        }
    }

    @discardableResult
    private func clearSearchQueryIfNonEmpty() -> Bool {
        let editorString = (searchBarView?.textField.currentEditor() as? NSTextView)?.string ?? ""
        guard !currentQuery.isEmpty || !editorString.isEmpty else {
            return false
        }
        searchBarView?.textField.stringValue = ""
        if let editor = searchBarView?.textField.currentEditor() as? NSTextView, !editor.string.isEmpty {
            editor.string = ""
        }
        searchBarView?.updateClearVisibility()
        reloadRecords(keepingSelectionIndex: 0, adjustWindowHeight: true)
        refocusSearchField()
        searchBarView?.updateClearVisibility()
        return true
    }

    // MARK: - User Actions

    @objc private func handleTogglePreviewPane() {
        previewExpanded.toggle()
        if demoRecordsOverride == nil {
            AppSettings.shared.clipboardPreviewExpanded = previewExpanded
        }
        updatePreviewPaneVisibility(animated: true)
        if previewExpanded {
            refreshPreviewPane()
        }
    }

    @objc private func handleTableSingleClick() {
        guard let tableView else { return }
        let row = tableView.clickedRow
        guard row >= 0, row < records.count else { return }
        if tableView.selectedRow != row {
            tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        }
        refreshPreviewPane()
        refocusSearchField()
    }

    @objc private func handleTableDoubleClick() {
        guard let row = tableView?.clickedRow, row >= 0, row < records.count else { return }
        let plainOnly = NSEvent.modifierFlags.contains(.option)
        pasteRecord(records[row], plainTextOnly: plainOnly)
    }

    private func pasteSelectedRecord(plainTextOnly: Bool) {
        guard let record = selectedRecord else { return }
        pasteRecord(record, plainTextOnly: plainTextOnly)
    }

    private func copySelectedRecordWithoutPasting(plainTextOnly: Bool) {
        guard let record = selectedRecord else { return }
        copyRecordWithoutPasting(record, plainTextOnly: plainTextOnly)
    }

    private func saveSelectedRecordAs() {
        guard let record = selectedRecord else { return }
        saveRecordAs(record)
    }

    // MARK: - ⌘S Direct Save-As Export

    func prepareExportSpec(
        for record: ClipboardItemRecord,
        exportDate: Date = Date()
    ) -> Result<ClipboardExportSpec, ClipboardExportError> {
        let semantic = semanticContent(for: record)
        let stamp = Self.exportTimestampString(for: exportDate)

        switch record.contentType {
        case .image:
            let cgImage: CGImage? = ClipPinStorage.shared.loadCGImage(for: record) ?? {
                if let url = resolvedImageFileURL(for: record.imageRelPath),
                   FileManager.default.fileExists(atPath: url.path),
                   let cg = ImageCodec.loadCGImage(at: url) {
                    return cg
                }
                return thumbnail(for: record)?.cgImage(forProposedRect: nil, context: nil, hints: nil)
            }()
            guard let cgImage,
                  let pngData = ImageCodec.encodePNGData(
                    from: cgImage,
                    dpiScale: CGFloat(max(1.0, record.dpiScale))
                  ) else {
                return .failure(ClipboardExportError(message: "无法读取原图数据"))
            }
            return .success(
                ClipboardExportSpec(
                    defaultFileName: "ClipPin_\(stamp).png",
                    allowedContentTypes: [.png],
                    allowsOtherFileTypes: false,
                    panelTitle: "另存为 PNG 图片",
                    payload: .data(pngData)
                )
            )

        case .file:
            guard case .file(let summary) = semantic,
                  let sourceEntry = summary.primaryEntry.exists
                    ? summary.primaryEntry
                    : summary.entries.first(where: \.exists) else {
                return .failure(ClipboardExportError(message: "源文件已移动或不存在，无法另存为"))
            }
            return .success(Self.makeFileCopyExportSpec(for: sourceEntry))

        case .text:
            if case .file(let summary) = semantic,
               let sourceEntry = summary.primaryEntry.exists
                ? summary.primaryEntry
                : summary.entries.first(where: \.exists) {
                return .success(Self.makeFileCopyExportSpec(for: sourceEntry))
            }

            let rawText = record.textContent ?? ""
            let ext = Self.inferTextExportExtension(rawText: rawText, semantic: semantic)
            let utType = Self.utType(forExtension: ext)
            return .success(
                ClipboardExportSpec(
                    defaultFileName: "ClipPin_Snippet_\(stamp).\(ext)",
                    allowedContentTypes: [utType],
                    allowsOtherFileTypes: true,
                    panelTitle: "另存为文本片段",
                    payload: .data(Data(rawText.utf8))
                )
            )
        }
    }

    private static func makeFileCopyExportSpec(for entry: ClipboardFileEntry) -> ClipboardExportSpec {
        var allowed: [UTType] = []
        if !entry.isDirectory {
            let ext = (entry.fileName as NSString).pathExtension
            if !ext.isEmpty, let ut = UTType(filenameExtension: ext) {
                allowed = [ut]
            }
        }
        return ClipboardExportSpec(
            defaultFileName: entry.fileName,
            allowedContentTypes: allowed,
            allowsOtherFileTypes: true,
            panelTitle: "另存为文件副本",
            payload: .copyExistingFile(entry.fileURL)
        )
    }

    static func inferTextExportExtension(
        rawText: String,
        semantic: ClipboardSemanticContent
    ) -> String {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)

        switch semantic {
        case .text(let flavor, _, _):
            switch flavor {
            case .code(let badge):
                switch badge {
                case "JSON":
                    return "json"
                case "终端命令":
                    return "sh"
                case "HTML / XML":
                    return "html"
                case "Swift · 代码":
                    return isLikelyPythonCode(trimmed) ? "py" : "swift"
                case "SQL":
                    return "sql"
                default:
                    if isLikelyPythonCode(trimmed) { return "py" }
                    if isLikelyShellScript(trimmed) { return "sh" }
                    if isLikelyHTML(trimmed) { return "html" }
                    if isLikelySwiftCode(trimmed) { return "swift" }
                    if isLikelyMarkdown(trimmed) { return "md" }
                    return "txt"
                }

            case .prose:
                if isLikelyPythonCode(trimmed) { return "py" }
                if isLikelyMarkdown(trimmed) { return "md" }
                if isLikelyHTML(trimmed) { return "html" }
                return "txt"
            }

        case .url, .color, .timestamp, .jwt:
            return "txt"

        case .image:
            return "png"

        case .file(let summary):
            let ext = (summary.primaryEntry.fileName as NSString).pathExtension.lowercased()
            return ext.isEmpty ? "txt" : ext
        }
    }

    private static func isLikelyPythonCode(_ trimmed: String) -> Bool {
        if trimmed.hasPrefix("#!/usr/bin/env python") || trimmed.hasPrefix("#!/usr/bin/python") {
            return true
        }
        if trimmed.contains("if __name__ ==") {
            return true
        }
        let lines = trimmed.components(separatedBy: .newlines)
        for rawLine in lines.prefix(25) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if (line.hasPrefix("def ") && line.hasSuffix(":"))
                || (line.hasPrefix("elif ") && line.hasSuffix(":"))
                || (line.hasPrefix("class ") && line.hasSuffix(":"))
                || (line.hasPrefix("from ") && line.contains(" import ")) {
                return true
            }
        }
        return false
    }

    private static func isLikelyShellScript(_ trimmed: String) -> Bool {
        let shebangs = [
            "#!/bin/sh", "#!/bin/bash", "#!/bin/zsh",
            "#!/usr/bin/env bash", "#!/usr/bin/env zsh", "#!/usr/bin/env sh",
        ]
        return shebangs.contains(where: { trimmed.hasPrefix($0) })
    }

    private static func isLikelyHTML(_ trimmed: String) -> Bool {
        let lower = String(trimmed.prefix(32)).lowercased()
        return lower.hasPrefix("<!doctype html") || lower.hasPrefix("<html")
    }

    private static func isLikelySwiftCode(_ trimmed: String) -> Bool {
        trimmed.contains("import AppKit")
            || trimmed.contains("import SwiftUI")
            || trimmed.contains("import Foundation")
            || trimmed.contains("guard let ")
            || trimmed.contains("@MainActor")
    }

    private static func isLikelyMarkdown(_ trimmed: String) -> Bool {
        if trimmed.hasPrefix("# ") || trimmed.hasPrefix("## ") || trimmed.hasPrefix("### ") {
            return true
        }
        if trimmed.contains("```")
            || trimmed.contains("\n## ")
            || trimmed.contains("\n### ")
            || trimmed.contains("- [ ] ")
            || trimmed.contains("- [x] ")
            || (trimmed.contains("[") && trimmed.contains("](http")) {
            return true
        }
        return false
    }

    private static func utType(forExtension ext: String) -> UTType {
        switch ext {
        case "swift":
            return .swiftSource
        case "py":
            return .pythonScript
        case "json":
            return .json
        case "sh":
            return .shellScript
        case "html":
            return .html
        default:
            return UTType(filenameExtension: ext) ?? .plainText
        }
    }

    private static func exportTimestampString(for date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        return formatter.string(from: date)
    }

    static func writeExportPayload(
        _ payload: ClipboardExportSpec.Payload,
        to destinationURL: URL
    ) throws {
        switch payload {
        case .data(let data):
            try data.write(to: destinationURL, options: .atomic)

        case .copyExistingFile(let sourceURL):
            if sourceURL.standardizedFileURL.path == destinationURL.standardizedFileURL.path {
                return
            }
            let fm = FileManager.default
            let parentDir = destinationURL.deletingLastPathComponent()
            if !fm.fileExists(atPath: parentDir.path) {
                try fm.createDirectory(at: parentDir, withIntermediateDirectories: true)
            }
            let stagingURL = parentDir.appendingPathComponent(
                ".clippin-export-\(UUID().uuidString)-\(destinationURL.lastPathComponent)"
            )
            do {
                try fm.copyItem(at: sourceURL, to: stagingURL)
                if fm.fileExists(atPath: destinationURL.path) {
                    _ = try fm.replaceItemAt(destinationURL, withItemAt: stagingURL)
                } else {
                    try fm.moveItem(at: stagingURL, to: destinationURL)
                }
            } catch {
                try? fm.removeItem(at: stagingURL)
                throw error
            }
        }
    }

    private func saveRecordAs(_ record: ClipboardItemRecord) {
        let anchorScreen = panel?.screen ?? NSScreen.main
        let deferForMenuClose = isContextMenuOpen

        let spec: ClipboardExportSpec
        switch prepareExportSpec(for: record) {
        case .success(let prepared):
            spec = prepared
        case .failure(let exportError):
            toastView?.show(
                message: exportError.message,
                symbolName: "exclamationmark.triangle.fill",
                duration: 1.5
            )
            return
        }

        closePanel()

        let presentBlock = {
            let savePanel = NSSavePanel()
            savePanel.title = spec.panelTitle
            savePanel.canCreateDirectories = true
            savePanel.isExtensionHidden = false
            savePanel.allowsOtherFileTypes = spec.allowsOtherFileTypes
            if !spec.allowedContentTypes.isEmpty {
                savePanel.allowedContentTypes = spec.allowedContentTypes
            }
            savePanel.nameFieldStringValue = spec.defaultFileName
            savePanel.level = .floating

            NSApp.activate(ignoringOtherApps: true)
            savePanel.begin { response in
                guard response == .OK, let destinationURL = savePanel.url else {
                    return
                }
                do {
                    try Self.writeExportPayload(spec.payload, to: destinationURL)
                    ClipboardFloatingToastHUD.shared.show(
                        message: "已保存：\(destinationURL.lastPathComponent)",
                        anchorScreen: anchorScreen,
                        duration: 1.7
                    )
                } catch {
                    ClipboardFloatingToastHUD.shared.show(
                        message: "保存失败：\(error.localizedDescription)",
                        anchorScreen: anchorScreen,
                        duration: 2.0
                    )
                }
            }
        }

        if deferForMenuClose {
            DispatchQueue.main.async(execute: presentBlock)
        } else {
            presentBlock()
        }
    }

    private func copyRecordWithoutPasting(_ record: ClipboardItemRecord, plainTextOnly: Bool) {
        let anchorScreen = panel?.screen ?? NSScreen.main

        switch record.contentType {
        case .image:
            if plainTextOnly {
                let ocr = record.ocrText?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                guard !ocr.isEmpty else {
                    toastView?.show(
                        message: "该图片暂无可复制的识别文字",
                        symbolName: "info.circle.fill",
                        duration: 1.4
                    )
                    return
                }
                PasteboardService.shared.copyTextToClipboard(ocr, recordInHistory: false)
                closePanel()
                ClipboardFloatingToastHUD.shared.show(
                    message: "已复制图中纯文本到剪贴板",
                    anchorScreen: anchorScreen,
                    duration: 1.6
                )
                return
            }

            let cgImage: CGImage? = ClipPinStorage.shared.loadCGImage(for: record) ?? {
                guard let url = resolvedImageFileURL(for: record.imageRelPath) else { return nil }
                return ImageCodec.loadCGImage(at: url)
            }()
            guard let cgImage,
                  let pngData = ImageCodec.encodePNGData(
                    from: cgImage,
                    dpiScale: CGFloat(max(1.0, record.dpiScale))
                  ) else {
                toastView?.show(
                    message: "无法读取原图数据",
                    symbolName: "exclamationmark.triangle.fill",
                    duration: 1.4
                )
                return
            }

            PasteboardService.shared.copyImageDataWithoutRecording(pngData)
            closePanel()
            ClipboardFloatingToastHUD.shared.show(
                message: "已复制图片到剪贴板",
                anchorScreen: anchorScreen,
                duration: 1.6
            )

        case .file:
            let rawText = record.textContent ?? ""
            if plainTextOnly {
                PasteboardService.shared.copyTextToClipboard(rawText, recordInHistory: false)
                closePanel()
                ClipboardFloatingToastHUD.shared.show(
                    message: "已复制文件路径到剪贴板",
                    anchorScreen: anchorScreen,
                    duration: 1.6
                )
                return
            }

            guard let handover = fileHandover(for: record) else { return }
            closePanel()
            handover.resolve { notice in
                PasteboardService.shared.copyFilesWithoutRecording(rawText)
                ClipboardFloatingToastHUD.shared.show(
                    message: notice ?? "已复制文件到剪贴板",
                    anchorScreen: anchorScreen,
                    duration: notice == nil ? 1.6 : 2.4
                )
            }

        case .text:
            PasteboardService.shared.copyTextToClipboard(record.textContent ?? "", recordInHistory: false)
            closePanel()
            ClipboardFloatingToastHUD.shared.show(
                message: plainTextOnly ? "已复制纯文本到剪贴板" : "已复制到剪贴板",
                anchorScreen: anchorScreen,
                duration: 1.6
            )
        }
    }

    private func pasteRecord(_ record: ClipboardItemRecord, plainTextOnly: Bool) {
        let targetApp = previousFrontmostApp
        let anchorScreen = panel?.screen ?? NSScreen.main
        let isFile = record.contentType == .file && !plainTextOnly
        guard let handover = isFile ? fileHandover(for: record) : .proceed(notice: nil) else { return }

        panel?.prepareToPaste()
        closePanel()
        handover.resolve { notice in
            let didAutoPaste = PasteboardService.shared.activateItemForPaste(
                record,
                plainTextOnly: plainTextOnly,
                targetApp: targetApp
            )
            if let message = notice ?? (didAutoPaste ? nil : "已复制，授予辅助功能权限可自动粘贴") {
                ClipboardFloatingToastHUD.shared.show(message: message, anchorScreen: anchorScreen)
            }
        }
    }

    /// Nil if the files are gone. The panel then stays open and says so.
    private func fileHandover(for record: ClipboardItemRecord) -> FileHandover? {
        let files = PastedFiles(text: record.textContent ?? "")
        let handover = FileHandover(files, accessDeclined: AppSettings.shared.fileAccessDeclined)
        guard handover == .allFilesMissing else { return handover }
        showMissingFileToast()
        return nil
    }

    private func showMissingFileToast() {
        toastView?.show(
            message: "原文件已不存在或已被移动",
            symbolName: "exclamationmark.triangle.fill",
            duration: 1.5
        )
    }

    private func performContextualPrimaryActionOnSelection() -> Bool {
        guard let record = selectedRecord else { return false }
        switch semanticContent(for: record) {
        case .file(let summary):
            revealFilesInFinder(summary)
            return true
        case .url(let urlSummary):
            openURLInBrowser(urlSummary.url)
            return true
        case .timestamp(let ts):
            copyTransformedJSON(ts.localFormattedString, toastMessage: "已复制本地时间")
            return true
        case .jwt(let jwt):
            copyTransformedJSON(jwt.combinedDecodedJSON, toastMessage: "已复制 JSON")
            return true
        case .text(let flavor, _, _):
            if case .code(let badge) = flavor,
               badge == "JSON",
               let jsonInfo = ClipboardJSONFormatter.inspect(record.textContent ?? "") {
                if jsonInfo.wasOriginallyMinified {
                    copyTransformedJSON(jsonInfo.prettyPrinted, toastMessage: "已复制格式化 JSON")
                } else {
                    copyTransformedJSON(jsonInfo.minified, toastMessage: "已复制压缩 JSON")
                }
                return true
            }
            return false
        default:
            return false
        }
    }

    private func revealFilesInFinder(_ summary: ClipboardFileSummary) {
        let urls = summary.existingURLs
        guard !urls.isEmpty else {
            showMissingFileToast()
            return
        }
        closePanel()
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }

    private func openURLInBrowser(_ url: URL) {
        closePanel()
        NSWorkspace.shared.open(url)
    }

    private func copyLiteralValueToClipboard(_ value: String) {
        guard !value.isEmpty else { return }
        PasteboardService.shared.copyTextToClipboard(value, recordInHistory: false)
        toastView?.show(message: "已复制 \(value)", duration: 1.3)
    }

    private func copyTransformedJSON(_ output: String, toastMessage: String) {
        guard !output.isEmpty else { return }
        PasteboardService.shared.copyTextToClipboard(output, recordInHistory: false)
        toastView?.show(
            message: toastMessage,
            symbolName: "checkmark.circle.fill",
            duration: 1.4
        )
    }

    private func deleteSelectedRecord() {
        guard let row = tableView?.selectedRow, row >= 0, row < records.count else { return }
        deleteRecord(atRow: row)
    }

    private func deleteRecord(atRow row: Int) {
        guard row >= 0, row < records.count else { return }
        let record = records[row]

        if let override = demoRecordsOverride {
            demoRecordsOverride = override.filter { $0.id != record.id }
        } else {
            ClipPinStorage.shared.deleteItem(id: record.id)
        }
        thumbnailCache.removeValue(forKey: record.id)
        classificationCache.removeValue(forKey: record.id)
        if lastLoadedPreviewItemID == record.id {
            lastLoadedPreviewItemID = nil
            lastLoadedPreviewImage = nil
        }

        let nextIndex = min(row, max(0, records.count - 2))
        reloadRecords(keepingSelectionIndex: nextIndex, adjustWindowHeight: true)
        toastView?.show(message: "已删除记录", symbolName: "trash.fill", duration: 1.1)
    }

    private func togglePinOnSelectedRecord() {
        guard let record = selectedRecord else { return }
        togglePin(on: record)
    }

    private func togglePin(on record: ClipboardItemRecord) {
        let newState = !record.isPinned

        if let override = demoRecordsOverride {
            demoRecordsOverride = override.map { item in
                guard item.id == record.id else { return item }
                var updated = item
                updated.isPinned = newState
                return updated
            }
        } else {
            ClipPinStorage.shared.setPinned(newState, itemID: record.id)
        }

        reloadRecords(keepingSelectionID: record.id, adjustWindowHeight: true)
        toastView?.show(
            message: newState ? "已固定到列表顶部" : "已取消固定",
            symbolName: newState ? "pin.fill" : "pin.slash.fill",
            duration: 1.2
        )
    }

    private func pinSelectedRecordToDesktop() {
        guard let record = selectedRecord else { return }
        pinRecordToDesktop(record)
    }

    private func pinRecordToDesktop(_ record: ClipboardItemRecord) {
        let handler = onRequestPinRecord
        closePanel()
        handler?(record)
    }

    private func copySelectedOCRText() {
        guard let record = selectedRecord else { return }
        copyOCRText(from: record)
    }

    private func copyOCRText(from record: ClipboardItemRecord) {
        guard let ocr = record.ocrText?.trimmingCharacters(in: .whitespacesAndNewlines),
              !ocr.isEmpty else {
            return
        }
        PasteboardService.shared.copyTextToClipboard(ocr, recordInHistory: false)
        toastView?.show(message: "已复制图中文字", duration: 1.4)
    }

    private func moveSelection(delta: Int) {
        guard !records.isEmpty, let tableView else { return }
        tableView.suppressHoverUntilMouseMoves()
        let current = tableView.selectedRow
        let next: Int
        if current < 0 {
            next = delta >= 0 ? 0 : records.count - 1
        } else {
            next = max(0, min(current + delta, records.count - 1))
        }
        guard next != current else { return }
        tableView.selectRowIndexes(IndexSet(integer: next), byExtendingSelection: false)
        tableView.scrollRowToVisible(next)
        refreshPreviewPane()
    }

    private func selectBoundaryRow(first: Bool) {
        guard !records.isEmpty, let tableView else { return }
        tableView.suppressHoverUntilMouseMoves()
        let target = first ? 0 : (records.count - 1)
        if tableView.selectedRow != target {
            tableView.selectRowIndexes(IndexSet(integer: target), byExtendingSelection: false)
        }
        tableView.scrollRowToVisible(target)
        refreshPreviewPane()
    }

    // MARK: - Row actions

    @objc private func showMoreActions(_ sender: NSButton) {
        guard let row = tableView?.selectedRow, let menu = buildContextMenu(forRow: row) else { return }
        let edge = sender.isFlipped ? sender.bounds.maxY : sender.bounds.minY
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: edge), in: sender)
    }

    private func buildContextMenu(forRow row: Int) -> NSMenu? {
        guard row >= 0, row < records.count, let tableView else { return nil }
        if tableView.selectedRow != row {
            tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            refreshPreviewPane()
        }

        contextMenuTargetRow = row
        let record = records[row]
        let semantic = semanticContent(for: record)

        let menu = NSMenu(title: "剪贴板操作")
        menu.autoenablesItems = false
        menu.delegate = self

        menu.addItem(makeContextMenuItem(
            title: "粘贴",
            symbolName: "doc.on.clipboard",
            action: #selector(handleContextMenuPaste),
            shortcut: .clipboardPaste
        ))
        menu.addItem(makeContextMenuItem(
            title: "纯文本粘贴",
            symbolName: "text.alignleft",
            action: #selector(handleContextMenuPastePlain),
            shortcut: .clipboardPastePlain
        ))
        menu.addItem(makeContextMenuItem(
            title: "仅复制到剪贴板",
            symbolName: "doc.on.doc",
            action: #selector(handleContextMenuCopyOnly),
            keyEquivalent: "c",
            modifiers: [.command]
        ))
        let saveAsItem = makeContextMenuItem(
            title: "另存为…",
            symbolName: "square.and.arrow.down",
            action: #selector(handleContextMenuSaveAs),
            shortcut: .clipboardSave
        )
        if case .file(let summary) = semantic, !summary.anyExists {
            saveAsItem.isEnabled = false
        }
        menu.addItem(saveAsItem)
        menu.addItem(makeContextMenuItem(
            title: "贴到桌面",
            symbolName: "rectangle.on.rectangle",
            action: #selector(handleContextMenuPinDesktop),
            shortcut: .clipboardPinDesktop
        ))
        menu.addItem(makeContextMenuItem(
            title: record.isPinned ? "取消固定" : "固定到顶部",
            symbolName: record.isPinned ? "pin.slash" : "pin",
            action: #selector(handleContextMenuTogglePin),
            shortcut: .clipboardTogglePin
        ))

        switch semantic {
        case .file(let summary) where summary.anyExists:
            menu.addItem(makeContextMenuItem(
                title: "在访达中显示",
                symbolName: "folder",
                action: #selector(handleContextMenuRevealFinder),
                keyEquivalent: "\r",
                modifiers: [.command]
            ))

        case .url:
            menu.addItem(makeContextMenuItem(
                title: "打开链接",
                symbolName: "safari",
                action: #selector(handleContextMenuOpenURL),
                keyEquivalent: "\r",
                modifiers: [.command]
            ))

        case .color(let color):
            menu.addItem(makeContextMenuItem(
                title: "复制 HEX (\(color.hexString))",
                symbolName: "eyedropper",
                action: #selector(handleContextMenuCopyHex),
                keyEquivalent: "",
                modifiers: []
            ))

        case .timestamp(let ts):
            menu.addItem(makeContextMenuItem(
                title: "复制本地时间 (\(ts.localFormattedString))",
                symbolName: "clock",
                action: #selector(handleContextMenuCopyTimestampLocal),
                keyEquivalent: "\r",
                modifiers: [.command]
            ))
            menu.addItem(makeContextMenuItem(
                title: "复制 ISO 8601",
                symbolName: "globe",
                action: #selector(handleContextMenuCopyTimestampISO),
                keyEquivalent: "",
                modifiers: []
            ))

        case .jwt:
            menu.addItem(makeContextMenuItem(
                title: "复制 JSON",
                symbolName: "curlybraces",
                action: #selector(handleContextMenuCopyDecodedJWT),
                keyEquivalent: "\r",
                modifiers: [.command]
            ))

        case .image:
            let ocr = record.ocrText?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !ocr.isEmpty {
                menu.addItem(makeContextMenuItem(
                    title: "复制图中文字",
                    symbolName: "doc.text.viewfinder",
                    action: #selector(handleContextMenuCopyOCR),
                    keyEquivalent: "",
                    modifiers: []
                ))
            }

        case .text(let flavor, _, _):
            if case .code(let badge) = flavor,
               badge == "JSON",
               let jsonInfo = ClipboardJSONFormatter.inspect(record.textContent ?? "") {
                let title = jsonInfo.wasOriginallyMinified ? "复制格式化 JSON" : "复制压缩 JSON"
                let symbol = jsonInfo.wasOriginallyMinified ? "curlybraces" : "arrow.down.right.and.arrow.up.left"
                menu.addItem(makeContextMenuItem(
                    title: title,
                    symbolName: symbol,
                    action: #selector(handleContextMenuTransformJSON),
                    keyEquivalent: "\r",
                    modifiers: [.command]
                ))
            }

        default:
            break
        }

        menu.addItem(.separator())

        let deleteItem = makeContextMenuItem(
            title: "删除",
            symbolName: "trash",
            action: #selector(handleContextMenuDelete),
            keyEquivalent: "\u{08}",
            modifiers: [.option]
        )
        menu.addItem(deleteItem)

        menu.addItem(.separator())
        menu.addItem(makeContextMenuItem(
            title: previewExpanded ? "隐藏预览" : "显示预览",
            symbolName: "sidebar.right",
            action: #selector(handleTogglePreviewPane),
            keyEquivalent: "\\",
            modifiers: [.command]
        ))
        menu.addItem(makeContextMenuItem(
            title: "设置…",
            symbolName: "gearshape",
            action: #selector(handleContextMenuOpenSettings),
            keyEquivalent: ",",
            modifiers: [.command]
        ))

        return menu
    }

    private func makeContextMenuItem(
        title: String, symbolName: String, action: Selector, shortcut: LocalShortcutAction
    ) -> NSMenuItem {
        let combo = AppSettings.shared.localShortcut(for: shortcut)
        return makeContextMenuItem(
            title: title, symbolName: symbolName, action: action,
            keyEquivalent: combo.menuKeyEquivalent, modifiers: combo.nsEventModifierFlags
        )
    }

    private func makeContextMenuItem(
        title: String,
        symbolName: String,
        action: Selector,
        keyEquivalent: String,
        modifiers: NSEvent.ModifierFlags
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: keyEquivalent)
        item.target = self
        if !keyEquivalent.isEmpty {
            item.keyEquivalentModifierMask = modifiers
        }
        let cfg = NSImage.SymbolConfiguration(pointSize: 13, weight: .regular)
        item.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: title)?
            .withSymbolConfiguration(cfg)
        return item
    }

    private var contextMenuRecord: ClipboardItemRecord? {
        if let row = contextMenuTargetRow, row >= 0, row < records.count {
            return records[row]
        }
        return selectedRecord
    }

    @objc private func handleContextMenuPaste() {
        guard let record = contextMenuRecord else { return }
        pasteRecord(record, plainTextOnly: false)
    }

    @objc private func handleContextMenuPastePlain() {
        guard let record = contextMenuRecord else { return }
        pasteRecord(record, plainTextOnly: true)
    }

    @objc private func handleContextMenuCopyOnly() {
        guard let record = contextMenuRecord else { return }
        copyRecordWithoutPasting(record, plainTextOnly: false)
    }

    @objc private func handleContextMenuSaveAs() {
        guard let record = contextMenuRecord else { return }
        saveRecordAs(record)
    }

    @objc private func handleContextMenuPinDesktop() {
        guard let record = contextMenuRecord else { return }
        pinRecordToDesktop(record)
    }

    @objc private func handleContextMenuTogglePin() {
        guard let record = contextMenuRecord else { return }
        togglePin(on: record)
    }

    @objc private func handleContextMenuRevealFinder() {
        guard let record = contextMenuRecord,
              case .file(let summary) = semanticContent(for: record) else { return }
        revealFilesInFinder(summary)
    }

    @objc private func handleContextMenuOpenURL() {
        guard let record = contextMenuRecord,
              case .url(let summary) = semanticContent(for: record) else { return }
        openURLInBrowser(summary.url)
    }

    @objc private func handleContextMenuCopyHex() {
        guard let record = contextMenuRecord,
              case .color(let color) = semanticContent(for: record) else { return }
        copyLiteralValueToClipboard(color.hexString)
    }

    @objc private func handleContextMenuCopyTimestampLocal() {
        guard let record = contextMenuRecord,
              case .timestamp(let ts) = semanticContent(for: record) else { return }
        copyTransformedJSON(ts.localFormattedString, toastMessage: "已复制本地时间")
    }

    @objc private func handleContextMenuCopyTimestampISO() {
        guard let record = contextMenuRecord,
              case .timestamp(let ts) = semanticContent(for: record) else { return }
        copyTransformedJSON(ts.utcISO8601String, toastMessage: "已复制 ISO 8601")
    }

    @objc private func handleContextMenuCopyDecodedJWT() {
        guard let record = contextMenuRecord,
              case .jwt(let jwt) = semanticContent(for: record) else { return }
        copyTransformedJSON(jwt.combinedDecodedJSON, toastMessage: "已复制 JSON")
    }

    @objc private func handleContextMenuCopyOCR() {
        guard let record = contextMenuRecord else { return }
        copyOCRText(from: record)
    }

    @objc private func handleContextMenuTransformJSON() {
        guard let record = contextMenuRecord,
              let jsonInfo = ClipboardJSONFormatter.inspect(record.textContent ?? "") else { return }
        if jsonInfo.wasOriginallyMinified {
            copyTransformedJSON(jsonInfo.prettyPrinted, toastMessage: "已复制格式化 JSON")
        } else {
            copyTransformedJSON(jsonInfo.minified, toastMessage: "已复制压缩 JSON")
        }
    }

    @objc private func handleContextMenuDelete() {
        let row = contextMenuTargetRow ?? tableView?.selectedRow ?? -1
        deleteRecord(atRow: row)
    }

    @objc private func handleContextMenuOpenSettings() {
        openSettingsFromClipboard()
    }

    private func openSettingsFromClipboard() {
        closePanel()
        NotificationCenter.default.post(name: Self.openSettingsNotification, object: nil)
    }

    // MARK: - Event Monitors (Chinese IME Guard + LSUIElement Outside-Click Dismissal)

    private var shouldDismissOnOutsideInteraction: Bool {
        isVisible && demoRecordsOverride == nil && !isContextMenuOpen && !isDraggingSessionActive
    }

    private func installEventMonitors() {
        removeEventMonitors()

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, !self.isContextMenuOpen, let panel = self.panel,
                  panel.isVisible, event.window === panel else {
                return event
            }
            let composing = self.hasActiveIMEMarkedText
            self.lastKeyDownHadMarkedText = composing
            if composing {
                return event
            }
            return self.handleKeyEvent(event) ? nil : event
        }

        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        ) { [weak self] _ in
            guard let self, self.shouldDismissOnOutsideInteraction, let panel = self.panel else {
                return
            }
            let screenClickPoint = NSEvent.mouseLocation
            if !NSMouseInRect(screenClickPoint, panel.frame, false) {
                self.closePanel()
            }
        }

        localMouseMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        ) { [weak self] event in
            guard let self, self.shouldDismissOnOutsideInteraction, let panel = self.panel else {
                return event
            }
            if let eventWindow = event.window {
                if eventWindow !== panel && eventWindow.parent !== panel {
                    self.closePanel()
                }
            } else if !NSMouseInRect(NSEvent.mouseLocation, panel.frame, false) {
                self.closePanel()
            }
            return event
        }

        appActivateObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let self, self.shouldDismissOnOutsideInteraction else { return }
            if let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
               app.processIdentifier != ProcessInfo.processInfo.processIdentifier {
                self.closePanel()
            }
        }

        screenParamsObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self, self.isVisible else { return }
            self.updatePanelFrame(animated: false)
        }
    }

    private func removeEventMonitors() {
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
        if let monitor = globalMouseMonitor {
            NSEvent.removeMonitor(monitor)
            globalMouseMonitor = nil
        }
        if let monitor = localMouseMonitor {
            NSEvent.removeMonitor(monitor)
            localMouseMonitor = nil
        }
        if let observer = appActivateObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
            appActivateObserver = nil
        }
        if let observer = screenParamsObserver {
            NotificationCenter.default.removeObserver(observer)
            screenParamsObserver = nil
        }
    }

    private var hasActiveIMEMarkedText: Bool {
        if let fieldEditor = panel?.firstResponder as? NSTextView, fieldEditor.hasMarkedText() {
            return true
        }
        if let editor = searchBarView?.textField.currentEditor() as? NSTextView, editor.hasMarkedText() {
            return true
        }
        return false
    }

    private var isPreviewTextViewFocused: Bool {
        guard let responder = panel?.firstResponder as? NSTextView else { return false }
        guard let searchField = searchBarView?.textField else { return false }
        return responder.delegate as AnyObject? !== searchField
    }

    private var isSearchInputCompletelyEmpty: Bool {
        guard currentQuery.isEmpty else { return false }
        if let editor = searchBarView?.textField.currentEditor() as? NSTextView {
            return editor.string.isEmpty && !editor.hasMarkedText()
        }
        return true
    }

    private static let shortcuts = LocalShortcutScope.clipboard.actions

    static func shortcutAction(for event: NSEvent, settings: AppSettings = .shared) -> LocalShortcutAction? {
        shortcuts.first { settings.localShortcut(for: $0).matches(event) }
    }

    private func handleKeyEvent(_ event: NSEvent) -> Bool {
        if hasActiveIMEMarkedText {
            return false
        }

        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])

        if let action = Self.shortcutAction(for: event) {
            switch action {
            case .clipboardPaste: pasteSelectedRecord(plainTextOnly: false)
            case .clipboardPastePlain: pasteSelectedRecord(plainTextOnly: true)
            case .clipboardSave: saveSelectedRecordAs()
            case .clipboardPinDesktop: pinSelectedRecordToDesktop()
            case .clipboardTogglePin: togglePinOnSelectedRecord()
            default: return false
            }
            return true
        }

        // ⌘, closes Clipboard panel and opens Preferences
        if flags == .command && event.keyCode == 43 {
            openSettingsFromClipboard()
            return true
        }

        // ⇧⌘1 .. ⇧⌘9 quick paste row 1..9
        if flags == [.shift, .command], let index = Self.digitRowIndex(forKeyCode: event.keyCode) {
            guard index < records.count else { return true }
            pasteRecord(records[index], plainTextOnly: false)
            return true
        }

        // ⌘1 .. ⌘5 or ⌃1 .. ⌃5 switch filter categories
        if flags == .command || flags == .control,
           let index = Self.digitRowIndex(forKeyCode: event.keyCode),
           let category = ClipboardFilterCategory(rawValue: index) {
            selectFilterCategory(category)
            return true
        }

        // ⌘\ toggles right preview pane
        if flags == .command && event.keyCode == 42 {
            handleTogglePreviewPane()
            return true
        }

        // ⌘F focuses search field
        if flags == .command && event.keyCode == 3 {
            refocusSearchField()
            searchBarView?.textField.selectText(nil)
            return true
        }

        // ⌘C / ⌥⌘C copies selected record directly to pasteboard without auto-pasting (when no text selection is highlighted)
        if (flags == .command || flags == [.option, .command]) && event.keyCode == 8 {
            if flags == .command,
               let activeTextView = panel?.firstResponder as? NSTextView,
               activeTextView.selectedRange().length > 0 {
                return false
            }
            copySelectedRecordWithoutPasting(plainTextOnly: flags.contains(.option))
            return true
        }

        switch event.keyCode {
        case 53: // ESC: first press clears active search query; second press dismisses panel
            if clearSearchQueryIfNonEmpty() {
                return true
            }
            closePanel()
            return true

        case 48: // Tab / Shift+Tab cycles filter categories
            if flags.isEmpty {
                cycleFilterCategory(delta: 1)
                return true
            }
            if flags == .shift {
                cycleFilterCategory(delta: -1)
                return true
            }
            return false

        case 126: // Up arrow
            if isPreviewTextViewFocused { return false }
            if flags == .command {
                selectBoundaryRow(first: true)
                return true
            }
            if flags.isEmpty {
                moveSelection(delta: -1)
                return true
            }
            return false

        case 125: // Down arrow
            if isPreviewTextViewFocused { return false }
            if flags == .command {
                selectBoundaryRow(first: false)
                return true
            }
            if flags.isEmpty {
                moveSelection(delta: 1)
                return true
            }
            return false

        case 116: // PageUp
            if isPreviewTextViewFocused { return false }
            moveSelection(delta: -8)
            return true

        case 121: // PageDown
            if isPreviewTextViewFocused { return false }
            moveSelection(delta: 8)
            return true

        case 115: // Home
            if isPreviewTextViewFocused { return false }
            selectBoundaryRow(first: true)
            return true

        case 119: // End
            if isPreviewTextViewFocused { return false }
            selectBoundaryRow(first: false)
            return true

        case 36, 76: // Return / Keypad Enter
            if flags == .command {
                if performContextualPrimaryActionOnSelection() {
                    return true
                }
                pasteSelectedRecord(plainTextOnly: false)
                return true
            }
            return false

        case 51, 117: // Backspace / Forward Delete
            if flags == .option {
                deleteSelectedRecord()
                return true
            }
            if flags == .command && isSearchInputCompletelyEmpty {
                deleteSelectedRecord()
                return true
            }
            return false

        case 35: // P
            if flags == .control && !isPreviewTextViewFocused {
                moveSelection(delta: -1)
                return true
            }
            return false

        case 45: // N (⌃N moves down like native macOS Spotlight)
            if flags == .control && !isPreviewTextViewFocused {
                moveSelection(delta: 1)
                return true
            }
            return false

        default:
            return false
        }
    }

    private static func digitRowIndex(forKeyCode keyCode: UInt16) -> Int? {
        switch keyCode {
        case 18: return 0 // 1
        case 19: return 1 // 2
        case 20: return 2 // 3
        case 21: return 3 // 4
        case 23: return 4 // 5
        case 22: return 5 // 6
        case 26: return 6 // 7
        case 28: return 7 // 8
        case 25: return 8 // 9
        default: return nil
        }
    }
}

// MARK: - NSWindowDelegate & NSMenuDelegate

extension ClipboardPanelController: NSWindowDelegate, NSMenuDelegate {
    public func windowDidResignKey(_ notification: Notification) {
        guard shouldDismissOnOutsideInteraction else { return }
        closePanel()
    }

    public func windowDidMove(_ notification: Notification) {
        guard !isUpdatingFrameInternally, let panel, panel.isVisible else { return }
        pinnedTopLeft = NSPoint(x: panel.frame.minX, y: panel.frame.maxY)
    }

    public func menuWillOpen(_ menu: NSMenu) {
        isContextMenuOpen = true
    }

    public func menuDidClose(_ menu: NSMenu) {
        DispatchQueue.main.async { [weak self] in
            self?.isContextMenuOpen = false
        }
    }
}

// MARK: - NSTextFieldDelegate

extension ClipboardPanelController: NSTextFieldDelegate {
    public func controlTextDidChange(_ obj: Notification) {
        searchBarView?.updateClearVisibility()
        reloadRecords(keepingSelectionIndex: 0, adjustWindowHeight: true)
    }

    public func control(
        _ control: NSControl,
        textView: NSTextView,
        doCommandBy commandSelector: Selector
    ) -> Bool {
        if textView.hasMarkedText() || lastKeyDownHadMarkedText {
            lastKeyDownHadMarkedText = false
            if commandSelector == #selector(NSResponder.insertNewline(_:))
                || commandSelector == #selector(NSResponder.cancelOperation(_:)) {
                return true
            }
            return false
        }

        switch commandSelector {
        case #selector(NSResponder.insertNewline(_:)):
            // The key monitor already dispatched bound Return keys. An unbound Return
            // must not fall through the field editor and paste anyway.
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            if clearSearchQueryIfNonEmpty() {
                return true
            }
            closePanel()
            return true
        case #selector(NSResponder.moveUp(_:)):
            moveSelection(delta: -1)
            return true
        case #selector(NSResponder.moveDown(_:)):
            moveSelection(delta: 1)
            return true
        case #selector(NSResponder.insertTab(_:)):
            cycleFilterCategory(delta: 1)
            return true
        case #selector(NSResponder.insertBacktab(_:)):
            cycleFilterCategory(delta: -1)
            return true
        default:
            return false
        }
    }
}

// MARK: - NSTableViewDataSource & NSTableViewDelegate

extension ClipboardPanelController: NSTableViewDataSource, NSTableViewDelegate {
    public func numberOfRows(in tableView: NSTableView) -> Int {
        records.count
    }

    public func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        let identifier = NSUserInterfaceItemIdentifier("ClipboardRowView")
        let rowView: ClipboardTableRowView
        if let reused = tableView.makeView(withIdentifier: identifier, owner: self) as? ClipboardTableRowView {
            rowView = reused
        } else {
            rowView = ClipboardTableRowView()
            rowView.identifier = identifier
        }
        if let hoverTable = tableView as? ClipboardHoverTableView {
            rowView.isHovered = (hoverTable.hoveredRow == row)
        }
        return rowView
    }

    public func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        guard row >= 0 && row < records.count else { return ClipboardRowCellView.textRowHeight }
        return rowHeight(for: records[row])
    }

    public func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row >= 0 && row < records.count else { return nil }
        let identifier = NSUserInterfaceItemIdentifier("ClipboardCellView")
        let cell: ClipboardRowCellView
        if let reused = tableView.makeView(withIdentifier: identifier, owner: self) as? ClipboardRowCellView {
            cell = reused
        } else {
            cell = ClipboardRowCellView()
            cell.identifier = identifier
        }

        let record = records[row]
        let semantic = semanticContent(for: record)
        let filePreview = rowPreview(for: record)
        let thumb = (record.contentType == .image) ? thumbnail(for: record) : filePreview?.image
        loadRowPreviews()
        let sourceIcon = appIcon(for: record.sourceAppBundleID)
        let primaryFileIcon: NSImage?
        if case .file(let summary) = semantic {
            primaryFileIcon = fileIcon(for: summary.primaryEntry)
        } else {
            primaryFileIcon = nil
        }

        cell.configure(
            record: record,
            semantic: semantic,
            rowIndex: row,
            searchQuery: currentQuery,
            thumbnail: thumb,
            fileImageSize: filePreview?.size,
            sourceAppIcon: sourceIcon,
            fileIcon: primaryFileIcon,
            isSelected: tableView.selectedRow == row
        )
        return cell
    }

    public func tableViewSelectionDidChange(_ notification: Notification) {
        guard let tableView else { return }
        let selected = tableView.selectedRow
        tableView.enumerateAvailableRowViews { rowView, row in
            if let cell = rowView.view(atColumn: 0) as? ClipboardRowCellView {
                cell.applySelectionStyle(row == selected)
            }
        }
        refreshPreviewPane()
    }

    // MARK: - Native Drag-and-Drop Out

    public func tableView(
        _ tableView: NSTableView,
        pasteboardWriterForRow row: Int
    ) -> (any NSPasteboardWriting)? {
        guard row >= 0 && row < records.count else { return nil }
        let record = records[row]
        let semantic = semanticContent(for: record)

        switch semantic {
        case .file(let summary):
            if let firstExisting = summary.existingURLs.first {
                return firstExisting as NSURL
            }
            let item = NSPasteboardItem()
            item.setString(record.textContent ?? summary.primaryEntry.path, forType: .string)
            return item

        case .image:
            let item = NSPasteboardItem()
            var wroteAny = false

            if let existingURL = resolvedImageFileURL(for: record.imageRelPath),
               FileManager.default.fileExists(atPath: existingURL.path) {
                Self.writeFileURL(existingURL, to: item)
                if let pngData = try? Data(contentsOf: existingURL) {
                    item.setData(pngData, forType: .png)
                }
                wroteAny = true
            } else if let cgImage = ClipPinStorage.shared.loadCGImage(for: record),
                      let pngData = ImageCodec.encodePNGData(
                        from: cgImage,
                        dpiScale: CGFloat(max(1.0, record.dpiScale))
                      ) {
                if let tempURL = writeTempDragPNG(pngData, recordID: record.id) {
                    Self.writeFileURL(tempURL, to: item)
                }
                item.setData(pngData, forType: .png)
                wroteAny = true
            } else if let thumb = thumbnail(for: record), let tiff = thumb.tiffRepresentation {
                if let rep = NSBitmapImageRep(data: tiff),
                   let pngData = rep.representation(using: .png, properties: [:]) {
                    if let tempURL = writeTempDragPNG(pngData, recordID: record.id) {
                        Self.writeFileURL(tempURL, to: item)
                    }
                    item.setData(pngData, forType: .png)
                }
                item.setData(tiff, forType: .tiff)
                wroteAny = true
            }
            return wroteAny ? item : nil

        case .url(let urlSummary):
            let item = NSPasteboardItem()
            item.setString(urlSummary.url.absoluteString, forType: .URL)
            item.setString(urlSummary.rawString, forType: .string)
            return item

        case .color(let color):
            let item = NSPasteboardItem()
            item.setString(color.rawText, forType: .string)
            return item

        case .timestamp(let ts):
            let item = NSPasteboardItem()
            item.setString(ts.rawText, forType: .string)
            return item

        case .jwt(let jwt):
            let item = NSPasteboardItem()
            item.setString(jwt.rawText, forType: .string)
            return item

        case .text:
            guard let text = record.textContent, !text.isEmpty else { return nil }
            let item = NSPasteboardItem()
            item.setString(text, forType: .string)
            return item
        }
    }

    public func tableView(
        _ tableView: NSTableView,
        draggingSession session: NSDraggingSession,
        willBeginAt screenPoint: NSPoint,
        forRowIndexes rowIndexes: IndexSet
    ) {
        isDraggingSessionActive = true
    }

    public func tableView(
        _ tableView: NSTableView,
        draggingSession session: NSDraggingSession,
        endedAt screenPoint: NSPoint,
        operation: NSDragOperation
    ) {
        DispatchQueue.main.async { [weak self] in
            self?.isDraggingSessionActive = false
        }
    }

    private static func writeFileURL(_ url: URL, to item: NSPasteboardItem) {
        if let plist = (url as NSURL).pasteboardPropertyList(forType: .fileURL) {
            item.setPropertyList(plist, forType: .fileURL)
        } else {
            item.setData(url.dataRepresentation, forType: .fileURL)
        }
    }

    private func writeTempDragPNG(_ pngData: Data, recordID: Int64) -> URL? {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ClipPinDrag-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let fileURL = dir.appendingPathComponent("ClipPin_\(recordID).png")
        do {
            try pngData.write(to: fileURL, options: .atomic)
            if !tempDragFileURLs.contains(fileURL) {
                tempDragFileURLs.append(fileURL)
            }
            return fileURL
        } catch {
            return nil
        }
    }
}
