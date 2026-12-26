import AppKit
import ClipPinCore
import Foundation

public final class ClipboardPanelController: NSObject {
    public static let shared = ClipboardPanelController()

    public var onRequestPinRecord: ((ClipboardItemRecord) -> Void)?

    public var isVisible: Bool {
        panel?.isVisible ?? false
    }

    private static let collapsedWidth: CGFloat = 416
    private static let expandedWidth: CGFloat = 856
    private static let minCollapsedHeight: CGFloat = 148
    private static let minExpandedHeight: CGFloat = 440
    private static let maxPanelHeight: CGFloat = 590
    private static let headerChromeHeight: CGFloat = 46
    private static let listVerticalPadding: CGFloat = 12

    private var panel: ClipboardFloatingPanel?
    private var searchBarView: ClipboardSearchBarView?
    private var previewToggleButton: ClipboardIconButton?
    private var tableView: ClipboardHoverTableView?
    private var previewPane: ClipboardPreviewPaneView?
    private var toastView: ClipboardInlineToastView?
    private var emptyListLabel: NSTextField?

    private var records: [ClipboardItemRecord] = []
    private var demoRecordsOverride: [ClipboardItemRecord]?
    private var previewExpanded: Bool = false
    private var previousFrontmostApp: NSRunningApplication?
    private var keyMonitor: Any?

    // Ephemeral caches cleared completely whenever closePanel() runs.
    private var thumbnailCache: [Int64: NSImage] = [:]
    private var appIconCache: [String: NSImage] = [:]
    private var lastLoadedPreviewItemID: Int64?
    private var lastLoadedPreviewImage: NSImage?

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
        if let frontApp = NSWorkspace.shared.frontmostApplication,
           frontApp.bundleIdentifier != Bundle.main.bundleIdentifier {
            previousFrontmostApp = frontApp
        }

        demoRecordsOverride = recordsOverride
        previewExpanded = forcePreviewExpanded ?? AppSettings.shared.clipboardPreviewExpanded

        ensurePanelBuilt()
        guard let panel else { return }

        searchBarView?.textField.stringValue = ""
        searchBarView?.updateClearVisibility()
        toastView?.hideImmediately()
        previewToggleButton?.isActiveAccent = previewExpanded
        previewPane?.isHidden = !previewExpanded

        reloadRecords(keepingSelectionIndex: 0, adjustWindowHeight: false)
        positionPanelOnActiveScreen(panel)
        installKeyMonitor()

        panel.alphaValue = 0
        panel.makeKeyAndOrderFront(nil)
        if let searchField = searchBarView?.textField {
            panel.makeFirstResponder(searchField)
        }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.09
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
        }
    }

    public func closePanel() {
        removeKeyMonitor()
        toastView?.hideImmediately()

        if let panel, panel.isVisible {
            panel.orderOut(nil)
        }

        // Strict idle memory hygiene: release full-res preview, row thumbnails, icons, and records.
        lastLoadedPreviewItemID = nil
        lastLoadedPreviewImage = nil
        thumbnailCache.removeAll(keepingCapacity: false)
        appIconCache.removeAll(keepingCapacity: false)
        previewPane?.clearForIdle()
        records.removeAll(keepingCapacity: false)
        demoRecordsOverride = nil
        tableView?.reloadData()

        ClipPinStorage.shared.purgeThumbnailMemoryCache()
    }

    public func refreshIfVisible() {
        guard isVisible else { return }
        let previousSelectedID = selectedRecord?.id
        reloadRecords(keepingSelectionID: previousSelectedID, adjustWindowHeight: true)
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

        // Left pane
        let leftPane = NSView()
        leftPane.translatesAutoresizingMaskIntoConstraints = false
        vibrancy.addSubview(leftPane)

        let searchBar = ClipboardSearchBarView()
        searchBar.translatesAutoresizingMaskIntoConstraints = false
        searchBar.textField.delegate = self
        searchBar.onClear = { [weak self] in
            guard let self else { return }
            self.searchBarView?.textField.stringValue = ""
            self.searchBarView?.updateClearVisibility()
            self.reloadRecords(keepingSelectionIndex: 0, adjustWindowHeight: true)
            if let field = self.searchBarView?.textField {
                self.panel?.makeFirstResponder(field)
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
        table.intercellSpacing = NSSize(width: 0, height: 1)
        table.rowSizeStyle = .custom
        table.selectionHighlightStyle = .regular
        table.allowsEmptySelection = true
        table.allowsMultipleSelection = false
        table.focusRingType = .none
        table.refusesFirstResponder = true
        table.usesAutomaticRowHeights = false
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.target = self
        table.action = #selector(handleTableSingleClick)
        table.doubleAction = #selector(handleTableDoubleClick)
        table.dataSource = self
        table.delegate = self
        table.onHoverRowChanged = { [weak self] hoveredRow in
            guard let self, let tv = self.tableView, hoveredRow != tv.selectedRow else { return }
            tv.selectRowIndexes(IndexSet(integer: hoveredRow), byExtendingSelection: false)
            self.refreshPreviewPane()
        }

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("ClipboardColumn"))
        column.width = Self.collapsedWidth
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.sizeLastColumnToFit()
        scrollView.documentView = table
        leftPane.addSubview(scrollView)

        let emptyLabel = NSTextField(labelWithString: "复制内容后将自动显示在这里")
        emptyLabel.font = NSFont.systemFont(ofSize: 13, weight: .regular)
        emptyLabel.textColor = .tertiaryLabelColor
        emptyLabel.alignment = .center
        emptyLabel.isHidden = true
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        leftPane.addSubview(emptyLabel)

        // Right preview pane
        let rightPane = ClipboardPreviewPaneView()
        rightPane.translatesAutoresizingMaskIntoConstraints = false
        rightPane.onPinToDesktop = { [weak self] in self?.pinSelectedRecordToDesktop() }
        rightPane.onTogglePinList = { [weak self] in self?.togglePinOnSelectedRecord() }
        rightPane.onPaste = { [weak self] in self?.pasteSelectedRecord(plainTextOnly: false) }
        rightPane.onDelete = { [weak self] in self?.deleteSelectedRecord() }
        rightPane.onCopyOCRText = { [weak self] in self?.copySelectedOCRText() }
        vibrancy.addSubview(rightPane)

        // Inline toast overlay
        let toast = ClipboardInlineToastView()
        toast.translatesAutoresizingMaskIntoConstraints = false
        vibrancy.addSubview(toast)

        NSLayoutConstraint.activate([
            leftPane.leadingAnchor.constraint(equalTo: vibrancy.leadingAnchor),
            leftPane.topAnchor.constraint(equalTo: vibrancy.topAnchor),
            leftPane.bottomAnchor.constraint(equalTo: vibrancy.bottomAnchor),
            leftPane.widthAnchor.constraint(equalToConstant: Self.collapsedWidth),

            searchBar.leadingAnchor.constraint(equalTo: leftPane.leadingAnchor, constant: 10),
            searchBar.topAnchor.constraint(equalTo: leftPane.topAnchor, constant: 10),
            searchBar.heightAnchor.constraint(equalToConstant: 30),
            searchBar.trailingAnchor.constraint(equalTo: toggleBtn.leadingAnchor, constant: -6),

            toggleBtn.trailingAnchor.constraint(equalTo: leftPane.trailingAnchor, constant: -9),
            toggleBtn.centerYAnchor.constraint(equalTo: searchBar.centerYAnchor),
            toggleBtn.widthAnchor.constraint(equalToConstant: 28),
            toggleBtn.heightAnchor.constraint(equalToConstant: 28),

            scrollView.leadingAnchor.constraint(equalTo: leftPane.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: leftPane.trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: searchBar.bottomAnchor, constant: 6),
            scrollView.bottomAnchor.constraint(equalTo: leftPane.bottomAnchor),

            emptyLabel.centerXAnchor.constraint(equalTo: scrollView.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: scrollView.centerYAnchor, constant: -6),

            rightPane.leadingAnchor.constraint(equalTo: leftPane.trailingAnchor),
            rightPane.widthAnchor.constraint(equalToConstant: Self.expandedWidth - Self.collapsedWidth),
            rightPane.topAnchor.constraint(equalTo: vibrancy.topAnchor),
            rightPane.bottomAnchor.constraint(equalTo: vibrancy.bottomAnchor),

            toast.centerXAnchor.constraint(equalTo: vibrancy.centerXAnchor),
            toast.bottomAnchor.constraint(equalTo: vibrancy.bottomAnchor, constant: -14),
        ])

        panel = newPanel
        searchBarView = searchBar
        previewToggleButton = toggleBtn
        tableView = table
        previewPane = rightPane
        toastView = toast
        emptyListLabel = emptyLabel
    }

    // MARK: - Dynamic Sizing & Placement

    private func desiredPanelHeight() -> CGFloat {
        let minHeight = previewExpanded ? Self.minExpandedHeight : Self.minCollapsedHeight
        if records.isEmpty {
            return minHeight
        }

        var rowsHeight: CGFloat = 0
        for record in records {
            let thumb = (record.contentType == .image) ? thumbnail(for: record) : nil
            rowsHeight += ClipboardFormatting.rowHeight(
                for: record,
                thumbnail: thumb,
                maxWidth: ClipboardRowCellView.imageMaxWidth,
                maxHeight: ClipboardRowCellView.imageMaxHeight
            ) + 1
            if rowsHeight + Self.headerChromeHeight + Self.listVerticalPadding >= Self.maxPanelHeight {
                return Self.maxPanelHeight
            }
        }
        let natural = Self.headerChromeHeight + rowsHeight + Self.listVerticalPadding
        return round(max(minHeight, min(natural, Self.maxPanelHeight)))
    }

    private func positionPanelOnActiveScreen(_ panel: NSPanel) {
        let mouseLocation = NSEvent.mouseLocation
        let activeScreen = NSScreen.screens.first(where: { NSMouseInRect(mouseLocation, $0.frame, false) })
            ?? NSScreen.main
            ?? NSScreen.screens.first

        let targetWidth = previewExpanded ? Self.expandedWidth : Self.collapsedWidth
        let targetHeight = desiredPanelHeight()
        let size = NSSize(width: targetWidth, height: targetHeight)

        guard let visible = activeScreen?.visibleFrame else {
            panel.setContentSize(size)
            panel.center()
            return
        }

        let x = round(visible.midX - size.width / 2)
        // Anchor the top edge cleanly around upper-third like Spotlight / Maccy so resizing stays steady.
        let topAnchor = round(visible.maxY - visible.height * 0.14)
        let idealY = topAnchor - size.height
        let clampedY = max(visible.minY + 16, min(idealY, visible.maxY - size.height - 16))
        let clampedX = max(visible.minX + 12, min(x, visible.maxX - size.width - 12))
        panel.setFrame(NSRect(origin: NSPoint(x: clampedX, y: clampedY), size: size), display: true)
        panel.invalidateShadow()
    }

    private func updatePanelFrame(animated: Bool) {
        guard let panel else { return }
        let targetWidth = previewExpanded ? Self.expandedWidth : Self.collapsedWidth
        let targetHeight = desiredPanelHeight()
        var frame = panel.frame

        guard abs(frame.width - targetWidth) > 0.5 || abs(frame.height - targetHeight) > 0.5 else {
            return
        }

        // Keep the top-left corner pinned so the search bar never bounces vertically while typing!
        let pinnedMaxY = frame.maxY
        frame.size.width = targetWidth
        frame.size.height = targetHeight
        frame.origin.y = round(pinnedMaxY - targetHeight)

        if let screen = panel.screen ?? NSScreen.main {
            let visible = screen.visibleFrame
            if frame.maxX > visible.maxX - 12 {
                frame.origin.x = max(visible.minX + 12, visible.maxX - targetWidth - 12)
            }
            if frame.minY < visible.minY + 12 {
                frame.origin.y = visible.minY + 12
            }
        }

        if animated {
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.14
                ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                panel.animator().setFrame(frame, display: true)
            }, completionHandler: { [weak panel] in
                panel?.invalidateShadow()
            })
        } else {
            panel.setFrame(frame, display: true)
            panel.invalidateShadow()
        }
    }

    private func updatePreviewPaneVisibility(animated: Bool) {
        previewToggleButton?.isActiveAccent = previewExpanded
        previewPane?.isHidden = !previewExpanded
        updatePanelFrame(animated: animated)
    }

    // MARK: - Data Loading

    private var selectedRecord: ClipboardItemRecord? {
        guard let row = tableView?.selectedRow, row >= 0, row < records.count else {
            return nil
        }
        return records[row]
    }

    private var currentQuery: String {
        searchBarView?.textField.stringValue ?? ""
    }

    private func reloadRecords(
        keepingSelectionIndex preferredIndex: Int? = nil,
        keepingSelectionID: Int64? = nil,
        adjustWindowHeight: Bool = true
    ) {
        let query = currentQuery
        let fetched: [ClipboardItemRecord]
        if let override = demoRecordsOverride {
            fetched = override.filter { ClipboardFormatting.matchesQuery($0, query: query) }
        } else {
            let limit = max(AppSettings.shared.maxHistoryItems, 200)
            fetched = ClipPinStorage.shared.fetchItems(query: query, limit: limit)
        }

        records = fetched
        let activeIDs = Set(fetched.map(\.id))
        thumbnailCache = thumbnailCache.filter { activeIDs.contains($0.key) }

        emptyListLabel?.isHidden = !records.isEmpty
        emptyListLabel?.stringValue = query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "复制内容后将自动显示在这里"
            : "没有匹配项"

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

    private func thumbnail(for record: ClipboardItemRecord) -> NSImage? {
        guard record.contentType == .image else { return nil }
        if let cached = thumbnailCache[record.id] {
            return cached
        }
        if let loaded = ClipPinStorage.shared.loadThumbnail(for: record) {
            thumbnailCache[record.id] = loaded
            return loaded
        }
        return nil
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

    private func refreshPreviewPane() {
        guard let previewPane else { return }
        guard let record = selectedRecord else {
            lastLoadedPreviewItemID = nil
            lastLoadedPreviewImage = nil
            let emptyMsg = currentQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? "暂无剪贴板记录"
                : "没有匹配项"
            previewPane.showEmpty(message: emptyMsg)
            return
        }

        let icon = appIcon(for: record.sourceAppBundleID)
        let fullImage: NSImage?
        if record.contentType == .image {
            if lastLoadedPreviewItemID == record.id, let cached = lastLoadedPreviewImage {
                fullImage = cached
            } else {
                let loaded = ClipPinStorage.shared.loadFullImage(for: record)
                    ?? thumbnail(for: record)
                lastLoadedPreviewItemID = record.id
                lastLoadedPreviewImage = loaded
                fullImage = loaded
            }
        } else {
            lastLoadedPreviewItemID = nil
            lastLoadedPreviewImage = nil
            fullImage = nil
        }

        previewPane.update(record: record, fullImage: fullImage, appIcon: icon)
    }

    // MARK: - Actions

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
        guard let row = tableView?.clickedRow, row >= 0, row < records.count else { return }
        // Single-click directly pastes like Maccy (hovering already previews in the right pane).
        // Hold Option while clicking for plain-text paste.
        let plainOnly = NSEvent.modifierFlags.contains(.option)
        pasteRecord(records[row], plainTextOnly: plainOnly)
    }

    @objc private func handleTableDoubleClick() {
        guard let row = tableView?.clickedRow, row >= 0, row < records.count else { return }
        pasteRecord(records[row], plainTextOnly: false)
    }

    private func pasteSelectedRecord(plainTextOnly: Bool) {
        guard let record = selectedRecord else { return }
        pasteRecord(record, plainTextOnly: plainTextOnly)
    }

    private func pasteRecord(_ record: ClipboardItemRecord, plainTextOnly: Bool) {
        let targetApp = previousFrontmostApp
        let anchorScreen = panel?.screen ?? NSScreen.main

        closePanel()
        let didAutoPaste = PasteboardService.shared.activateItemForPaste(
            record,
            plainTextOnly: plainTextOnly,
            targetApp: targetApp
        )
        if !didAutoPaste {
            ClipboardFloatingToastHUD.shared.show(
                message: "已复制，授予辅助功能权限可自动粘贴",
                anchorScreen: anchorScreen
            )
        }
    }

    private func deleteSelectedRecord() {
        guard let row = tableView?.selectedRow, row >= 0, row < records.count else { return }
        let record = records[row]

        if let override = demoRecordsOverride {
            demoRecordsOverride = override.filter { $0.id != record.id }
        } else {
            ClipPinStorage.shared.deleteItem(id: record.id)
        }
        thumbnailCache.removeValue(forKey: record.id)
        if lastLoadedPreviewItemID == record.id {
            lastLoadedPreviewItemID = nil
            lastLoadedPreviewImage = nil
        }

        let nextIndex = min(row, max(0, records.count - 2))
        reloadRecords(keepingSelectionIndex: nextIndex, adjustWindowHeight: true)
        toastView?.show(message: "已删除记录", duration: 1.1)
    }

    private func togglePinOnSelectedRecord() {
        guard let record = selectedRecord else { return }
        let newState = !record.isPinned

        if let override = demoRecordsOverride {
            demoRecordsOverride = override.map { item in
                guard item.id == record.id else { return item }
                return ClipboardItemRecord(
                    id: item.id,
                    contentType: item.contentType,
                    textContent: item.textContent,
                    ocrText: item.ocrText,
                    contentHash: item.contentHash,
                    imageRelPath: item.imageRelPath,
                    thumbRelPath: item.thumbRelPath,
                    imageWidth: item.imageWidth,
                    imageHeight: item.imageHeight,
                    byteSize: item.byteSize,
                    dpiScale: item.dpiScale,
                    sourceAppBundleID: item.sourceAppBundleID,
                    sourceAppName: item.sourceAppName,
                    firstCopiedAt: item.firstCopiedAt,
                    lastCopiedAt: item.lastCopiedAt,
                    copyCount: item.copyCount,
                    isPinned: newState
                )
            }
        } else {
            ClipPinStorage.shared.setPinned(newState, itemID: record.id)
        }

        reloadRecords(keepingSelectionID: record.id, adjustWindowHeight: true)
        toastView?.show(message: newState ? "已固定到列表顶部" : "已取消固定", duration: 1.2)
    }

    private func pinSelectedRecordToDesktop() {
        guard let record = selectedRecord else { return }
        let handler = onRequestPinRecord
        closePanel()
        handler?(record)
    }

    private func copySelectedOCRText() {
        guard let record = selectedRecord,
              let ocr = record.ocrText?.trimmingCharacters(in: .whitespacesAndNewlines),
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

    // MARK: - Keyboard Event Interception

    private func installKeyMonitor() {
        removeKeyMonitor()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let panel = self.panel, panel.isVisible, event.window === panel else {
                return event
            }
            return self.handleKeyEvent(event) ? nil : event
        }
    }

    private func removeKeyMonitor() {
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
    }

    private var isSearchComposingMarkedText: Bool {
        guard let fieldEditor = panel?.firstResponder as? NSTextView else { return false }
        return fieldEditor.hasMarkedText()
    }

    private var isPreviewTextViewFocused: Bool {
        guard let responder = panel?.firstResponder as? NSTextView else { return false }
        guard let searchField = searchBarView?.textField else { return false }
        return responder.delegate as AnyObject? !== searchField
    }

    private func handleKeyEvent(_ event: NSEvent) -> Bool {
        if isSearchComposingMarkedText {
            return false
        }

        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])

        // ⇧⌘1 .. ⇧⌘9 quick paste row 1..9
        if flags == [.shift, .command], let index = Self.digitRowIndex(forKeyCode: event.keyCode) {
            guard index < records.count else { return true }
            pasteRecord(records[index], plainTextOnly: false)
            return true
        }

        // ⌘\ toggles right preview pane
        if flags == .command && event.keyCode == 42 {
            handleTogglePreviewPane()
            return true
        }

        switch event.keyCode {
        case 53: // ESC
            closePanel()
            return true

        case 126: // Up arrow
            if isPreviewTextViewFocused { return false }
            moveSelection(delta: -1)
            return true

        case 125: // Down arrow
            if isPreviewTextViewFocused { return false }
            moveSelection(delta: 1)
            return true

        case 36, 76: // Return / Enter
            if flags == .option {
                pasteSelectedRecord(plainTextOnly: true)
                return true
            }
            if flags.isEmpty {
                pasteSelectedRecord(plainTextOnly: false)
                return true
            }
            return false

        case 51: // Backspace / Delete
            if flags == .option {
                deleteSelectedRecord()
                return true
            }
            return false

        case 35: // P
            if flags == .option {
                togglePinOnSelectedRecord()
                return true
            }
            return false

        case 2: // D
            if flags == .option {
                pinSelectedRecordToDesktop()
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

// MARK: - NSWindowDelegate

extension ClipboardPanelController: NSWindowDelegate {
    public func windowDidResignKey(_ notification: Notification) {
        guard demoRecordsOverride == nil, isVisible else { return }
        closePanel()
    }
}

// MARK: - NSTextFieldDelegate

extension ClipboardPanelController: NSTextFieldDelegate {
    public func controlTextDidChange(_ obj: Notification) {
        searchBarView?.updateClearVisibility()
        reloadRecords(keepingSelectionIndex: 0, adjustWindowHeight: true)
    }
}

// MARK: - NSTableViewDataSource & NSTableViewDelegate

extension ClipboardPanelController: NSTableViewDataSource, NSTableViewDelegate {
    public func numberOfRows(in tableView: NSTableView) -> Int {
        records.count
    }

    public func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        let identifier = NSUserInterfaceItemIdentifier("ClipboardRowView")
        if let reused = tableView.makeView(withIdentifier: identifier, owner: self) as? ClipboardTableRowView {
            return reused
        }
        let rowView = ClipboardTableRowView()
        rowView.identifier = identifier
        return rowView
    }

    public func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        guard row >= 0 && row < records.count else { return ClipboardRowCellView.textRowHeight }
        let record = records[row]
        let thumb = (record.contentType == .image) ? thumbnail(for: record) : nil
        return ClipboardFormatting.rowHeight(
            for: record,
            thumbnail: thumb,
            maxWidth: ClipboardRowCellView.imageMaxWidth,
            maxHeight: ClipboardRowCellView.imageMaxHeight
        )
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
        let thumb = thumbnail(for: record)
        cell.configure(
            record: record,
            rowIndex: row,
            thumbnail: thumb,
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
}
