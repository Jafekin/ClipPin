import AppKit
import ApplicationServices
import ClipPinCapture
import ClipPinClipboard
import ClipPinCore
import ClipPinPinning
import Combine
import Darwin
import Foundation

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private static let reopenNotification = Notification.Name("com.jafekin.ClipPin.reopen")
    private static let openSettingsNotification = Notification.Name("com.jafekin.ClipPin.openSettings")

    private var statusItem: NSStatusItem?
    private var statusConflictDotView: StatusItemConflictDotView?
    private let statusMenu = NSMenu()
    private var settingsController: SettingsWindowController?
    private var cancellables: Set<AnyCancellable> = []
    private var sigtermSource: DispatchSourceSignal?

    private var isDemoPreview = false
    private var snapshotSuiteOutputDir: String?
    private var isSelfTest = false
    private var selfTestExitAfter: TimeInterval?

    private var isIsolatedMode: Bool {
        isDemoPreview || (snapshotSuiteOutputDir != nil)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        parseCommandLineArguments()
        installStandardMainMenu()

        if isIsolatedMode {
            ClipPinStorage.shared.isIsolatedPreviewMode = true
        } else if !isSelfTest {
            if handleExistingInstanceIfRunning() {
                NSApp.terminate(nil)
                return
            }
            registerDistributedReopenObserver()
        }

        setupStatusItem()
        observeIconPreferences()
        observeConflictUpdates()

        if let outputDir = snapshotSuiteOutputDir {
            updateStatusIconAppearance()
            DemoPreviewHelper.runSnapshotSuite(
                outputDirectoryPath: outputDir,
                settingsController: ensureSettingsController()
            )
            return
        }

        if isDemoPreview {
            // Isolated preview: never touch real user db.sqlite3 or hijack global hotkeys.
            updateStatusIconAppearance()
            DemoPreviewHelper.launch(settingsController: ensureSettingsController())
            return
        }

        wireCoreServices()
        PasteboardService.shared.startMonitoring()
        HotkeyManager.shared.registerAllFromSettings()
        updateStatusIconAppearance()

        if isSelfTest {
            startSelfTestMode()
        } else {
            AppUpdater.shared.start()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        if !isIsolatedMode {
            PasteboardService.shared.stopMonitoring()
            HotkeyManager.shared.unregisterAll()
            ClipPinStorage.shared.checkpointAndOptimize()
        }
        DemoPreviewHelper.cleanupTemporaryAssets()
        DistributedNotificationCenter.default().removeObserver(self)
    }

    // MARK: - CLI Parsing

    private func parseCommandLineArguments() {
        let args = CommandLine.arguments
        isDemoPreview = args.contains("--demo-preview")
        isSelfTest = args.contains("--self-test")

        if let idx = args.firstIndex(of: "--snapshot-suite"), idx + 1 < args.count {
            let dir = args[idx + 1].trimmingCharacters(in: .whitespacesAndNewlines)
            if !dir.isEmpty {
                snapshotSuiteOutputDir = dir
            }
        }

        if let idx = args.firstIndex(of: "--self-test-exit-after"), idx + 1 < args.count,
           let seconds = Double(args[idx + 1]), seconds >= 0 {
            selfTestExitAfter = seconds
            isSelfTest = true
        }
    }

    // MARK: - Single Instance

    private func handleExistingInstanceIfRunning() -> Bool {
        guard let bundleID = Bundle.main.bundleIdentifier else { return false }
        let myPID = ProcessInfo.processInfo.processIdentifier
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .filter { $0.processIdentifier != myPID && !$0.isTerminated }
        guard !others.isEmpty else { return false }

        DistributedNotificationCenter.default().postNotificationName(
            Self.reopenNotification,
            object: nil,
            userInfo: nil,
            deliverImmediately: true
        )
        return true
    }

    private func registerDistributedReopenObserver() {
        DistributedNotificationCenter.default().addObserver(
            self,
            selector: #selector(handleReopenNotification),
            name: Self.reopenNotification,
            object: nil
        )
    }

    @objc private func handleReopenNotification() {
        DispatchQueue.main.async { [weak self] in
            self?.openSettings(tab: .hotkeys)
        }
    }

    // MARK: - Service Wiring

    private func wireCoreServices() {
        FrontmostAppTracker.shared.startObserving()

        if !isSelfTest {
            // QQ builds its accessibility tree asynchronously. Prepare it before
            // the first hotkey, without switching unrelated apps to screen-reader mode.
            let workspace = NSWorkspace.shared
            workspace.notificationCenter.publisher(for: NSWorkspace.didActivateApplicationNotification)
                .map { $0.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication }
                .prepend(workspace.frontmostApplication)
                .combineLatest(AppSettings.shared.$clipboardPanelFollowsCaret.removeDuplicates())
                .compactMap { app, enabled -> pid_t? in
                    guard enabled, app?.bundleIdentifier == "com.tencent.qq" else { return nil }
                    return app?.processIdentifier
                }
                .receive(on: DispatchQueue.global(qos: .userInitiated))
                .sink { ClipboardCaret.prepareEditor(in: $0) }
                .store(in: &cancellables)
        }

        PasteboardService.shared.onItemsChanged = {
            ClipboardPanelController.shared.refreshIfVisible()
        }

        ClipboardPanelController.shared.onRequestPinRecord = { record in
            PinWindowManager.shared.pinClipboardRecord(record)
        }

        ScreenCaptureCoordinator.shared.pinWindowSourcesProvider = {
            PinWindowManager.shared.visiblePinWindowSources()
        }

        ScreenCaptureCoordinator.shared.onRequestCreatePin = { payload in
            PinWindowManager.shared.pinImage(
                baseImage: payload.baseImage,
                dpiScale: payload.dpiScale,
                document: payload.document,
                initialScreenFrame: payload.screenFrame,
                sourceApp: payload.sourceApp
            )
        }

        HotkeyManager.shared.onTrigger = { action in
            switch action {
            case .screenshotEdit:
                ScreenCaptureCoordinator.shared.startCapture(immediateCopy: false)
            case .screenshotCopy:
                ScreenCaptureCoordinator.shared.startCapture(immediateCopy: true)
            case .pinFromClipboard:
                PinWindowManager.shared.pinFromCurrentPasteboard()
            case .toggleClipboard:
                ClipboardPanelController.shared.togglePanel()
            case .toggleAllPins:
                PinWindowManager.shared.toggleAllPinsVisibility()
            }
        }

        NotificationCenter.default.publisher(for: Self.openSettingsNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] note in
                guard let self, !self.isIsolatedMode else { return }
                let requestedTab = (note.userInfo?["tab"] as? String)
                    .flatMap(SettingsTab.init(rawValue:)) ?? .clipboard
                self.openSettings(tab: requestedTab)
            }
            .store(in: &cancellables)
    }

    // MARK: - Standard Main Menu (App / File / Edit / Window for LSUIElement windows)

    private func installStandardMainMenu() {
        let mainMenu = NSMenu()

        // 1. Application Menu
        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu(title: "ClipPin")
        let aboutItem = NSMenuItem(
            title: "关于 ClipPin",
            action: #selector(handleOpenAboutMenu),
            keyEquivalent: ""
        )
        aboutItem.target = self
        appMenu.addItem(aboutItem)
        appMenu.addItem(.separator())

        let prefsItem = NSMenuItem(
            title: "设置…",
            action: #selector(handleOpenSettingsMenu),
            keyEquivalent: ","
        )
        prefsItem.target = self
        appMenu.addItem(prefsItem)
        appMenu.addItem(.separator())

        appMenu.addItem(
            withTitle: "隐藏 ClipPin",
            action: #selector(NSApplication.hide(_:)),
            keyEquivalent: "h"
        )
        let quitItem = NSMenuItem(
            title: "退出 ClipPin",
            action: #selector(handleQuit),
            keyEquivalent: "q"
        )
        quitItem.target = self
        appMenu.addItem(quitItem)
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        // 2. File Menu (enables native ⌘W performClose: without error beep in LSUIElement mode!)
        let fileMenuItem = NSMenuItem()
        let fileMenu = NSMenu(title: "文件")
        fileMenu.addItem(
            withTitle: "关闭窗口",
            action: #selector(NSWindow.performClose(_:)),
            keyEquivalent: "w"
        )
        fileMenuItem.submenu = fileMenu
        mainMenu.addItem(fileMenuItem)

        // 3. Edit Menu (enables Undo/Redo/Cut/Copy/Paste/SelectAll in TextFields)
        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "编辑")
        editMenu.addItem(withTitle: "撤销", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "重做", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "复制", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        // 4. Window Menu
        let windowMenuItem = NSMenuItem()
        let windowMenu = NSMenu(title: "窗口")
        windowMenu.addItem(
            withTitle: "最小化",
            action: #selector(NSWindow.performMiniaturize(_:)),
            keyEquivalent: "m"
        )
        windowMenu.addItem(
            withTitle: "前置全部窗口",
            action: #selector(NSApplication.arrangeInFront(_:)),
            keyEquivalent: ""
        )
        windowMenuItem.submenu = windowMenu
        mainMenu.addItem(windowMenuItem)

        NSApp.mainMenu = mainMenu
        NSApp.windowsMenu = windowMenu
    }

    // MARK: - Menu Bar Status Item

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusMenu.delegate = self
        statusMenu.autoenablesItems = false
        item.menu = statusMenu
        self.statusItem = item
        updateStatusIconAppearance()
    }

    private func observeIconPreferences() {
        let settings = AppSettings.shared
        settings.$appIconStyle.removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { style in
                NSApp.applicationIconImage = AppBrandIcon.image(for: style)
            }
            .store(in: &cancellables)

        settings.$colorMenuBarIcon.combineLatest(settings.$appIconStyle)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.updateStatusIconAppearance() }
            .store(in: &cancellables)
    }

    private func observeConflictUpdates() {
        HotkeyManager.shared.$states
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.updateStatusIconAppearance()
            }
            .store(in: &cancellables)

        let wsCenter = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            wsCenter.publisher(for: name)
                .receive(on: RunLoop.main)
                .sink { [weak self] note in
                    guard let self else { return }
                    let bid = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
                    if let bid, !HotkeyManager.monitoredConflictBundleIDs.contains(bid) {
                        return
                    }
                    if self.isIsolatedMode {
                        self.settingsController?.viewModel.demoStates = HotkeyPresentation.previewStates(for: AppSettings.shared)
                    }
                    self.updateStatusIconAppearance()
                }
                .store(in: &cancellables)
        }
    }

    private var currentHasConflicts: Bool {
        if isIsolatedMode {
            return HotkeyPresentation.previewStates().values.contains {
                if case .conflict = $0 { return true }
                return false
            }
        }
        return HotkeyManager.shared.hasConflicts
    }

    private func updateStatusIconAppearance() {
        guard let button = statusItem?.button else { return }
        let hasConflicts = currentHasConflicts
        let settings = AppSettings.shared
        button.image = AppBrandIcon.renderStatusBarIcon(
            showConflictBadge: hasConflicts,
            colorStyle: settings.colorMenuBarIcon ? settings.appIconStyle : nil
        )
        button.imagePosition = .imageOnly

        if hasConflicts {
            let dotView: StatusItemConflictDotView
            if let existing = statusConflictDotView {
                dotView = existing
            } else {
                let created = StatusItemConflictDotView(frame: button.bounds)
                created.autoresizingMask = [.width, .height]
                button.addSubview(created)
                statusConflictDotView = created
                dotView = created
            }
            dotView.frame = button.bounds
            dotView.isHidden = false
            dotView.needsDisplay = true
        } else {
            statusConflictDotView?.isHidden = true
        }

        button.toolTip = hasConflicts
            ? "ClipPin（检测到快捷键冲突，点击查看）"
            : "ClipPin — 剪贴板 · 截图 · 贴图"
    }

    // MARK: - Dynamic NSMenu with Crisp 13.5pt SF Symbols

    func menuWillOpen(_ menu: NSMenu) {
        AppUpdater.shared.setMenuOpen(true)
        rebuildStatusMenu()
    }

    func menuDidClose(_ menu: NSMenu) {
        AppUpdater.shared.setMenuOpen(false)
    }

    @MainActor private func rebuildStatusMenu() {
        statusMenu.removeAllItems()

        let settings = AppSettings.shared

        statusMenu.addItem(makeActionItem(
            title: "打开剪贴板历史",
            symbol: "doc.on.clipboard",
            combo: settings.hotkey(for: .toggleClipboard),
            action: #selector(handleToggleClipboard)
        ))
        statusMenu.addItem(makeActionItem(
            title: "截图并编辑",
            symbol: "viewfinder",
            combo: settings.hotkey(for: .screenshotEdit),
            action: #selector(handleScreenshotEdit)
        ))
        statusMenu.addItem(makeActionItem(
            title: "截图并直接复制",
            symbol: "camera.on.rectangle",
            combo: settings.hotkey(for: .screenshotCopy),
            action: #selector(handleScreenshotCopy)
        ))
        statusMenu.addItem(makeActionItem(
            title: "从剪贴板贴图",
            symbol: "pin",
            combo: settings.hotkey(for: .pinFromClipboard),
            action: #selector(handlePinFromClipboard)
        ))

        statusMenu.addItem(.separator())
        statusMenu.addItem(.sectionHeader(title: "贴图管理"))

        let pinCount = PinWindowManager.shared.activePinCount
        let areHidden = PinWindowManager.shared.arePinsHidden
        let lockedCount = PinWindowManager.shared.lockedClickThroughCount
        let closedCount = isIsolatedMode ? 0 : ClipPinStorage.shared.closedPinsCount()

        let toggleTitle: String
        let toggleSymbol: String
        if pinCount > 0 {
            toggleTitle = areHidden ? "显示全部贴图（\(pinCount)）" : "隐藏全部贴图（\(pinCount)）"
            toggleSymbol = areHidden ? "eye" : "eye.slash"
        } else {
            toggleTitle = "显示/隐藏全部贴图"
            toggleSymbol = "eye"
        }
        let togglePinsItem = makeActionItem(
            title: toggleTitle,
            symbol: toggleSymbol,
            combo: settings.hotkey(for: .toggleAllPins),
            action: #selector(handleToggleAllPins)
        )
        togglePinsItem.isEnabled = pinCount > 0
        statusMenu.addItem(togglePinsItem)

        let restoreTitle = closedCount > 0 ? "恢复最近关闭的贴图（\(closedCount)）" : "恢复最近关闭的贴图"
        let restoreItem = makeSimpleItem(
            title: restoreTitle,
            symbol: "arrow.uturn.backward",
            action: #selector(handleRestoreLastClosedPin),
            enabled: closedCount > 0
        )
        statusMenu.addItem(restoreItem)

        if closedCount > 0 {
            let archivedItem = NSMenuItem(
                title: "最近归档贴图（\(closedCount)）",
                action: nil,
                keyEquivalent: ""
            )
            archivedItem.image = menuSymbolImage("clock.arrow.circlepath")
            archivedItem.submenu = buildArchivedPinsSubmenu(totalClosedCount: closedCount)
            statusMenu.addItem(archivedItem)
        }

        let unlockTitle = lockedCount > 0 ? "解锁全部鼠标穿透贴图（\(lockedCount)）" : "解锁全部鼠标穿透贴图"
        let unlockItem = makeSimpleItem(
            title: unlockTitle,
            symbol: "lock.open",
            action: #selector(handleUnlockAllClickThrough),
            enabled: lockedCount > 0
        )
        statusMenu.addItem(unlockItem)

        let closeAllItem = makeSimpleItem(
            title: "关闭全部贴图",
            symbol: "xmark.circle",
            action: #selector(handleCloseAllPins),
            enabled: pinCount > 0
        )
        statusMenu.addItem(closeAllItem)

        statusMenu.addItem(.separator())

        let unpinnedCount = isIsolatedMode ? 0 : ClipPinStorage.shared.unpinnedItemsCount()
        let clearHistoryTitle = unpinnedCount > 0
            ? "清空未固定剪贴板历史…（\(unpinnedCount)）"
            : "清空未固定剪贴板历史…"
        let clearHistoryItem = makeSimpleItem(
            title: clearHistoryTitle,
            symbol: "trash",
            action: #selector(handleClearUnpinnedHistoryMenu),
            enabled: unpinnedCount > 0
        )
        statusMenu.addItem(clearHistoryItem)

        statusMenu.addItem(.separator())

        if currentHasConflicts {
            let warnItem = NSMenuItem(
                title: "快捷键冲突（点击调整）",
                action: #selector(handleOpenHotkeyConflicts),
                keyEquivalent: ""
            )
            warnItem.target = self
            warnItem.image = menuSymbolImage("exclamationmark.triangle.fill", tint: .systemOrange)
            warnItem.attributedTitle = NSAttributedString(
                string: "快捷键冲突（点击去设置调整）",
                attributes: [
                    .foregroundColor: NSColor.systemOrange,
                    .font: NSFont.menuFont(ofSize: 0)
                ]
            )
            statusMenu.addItem(warnItem)
        }

        let settingsItem = makeSimpleItem(
            title: "设置…",
            symbol: "gearshape",
            keyEquivalent: ",",
            action: #selector(handleOpenSettingsMenu)
        )
        statusMenu.addItem(settingsItem)

        let aboutItem = makeSimpleItem(
            title: "关于 ClipPin",
            symbol: "info.circle",
            action: #selector(handleOpenAboutMenu)
        )
        statusMenu.addItem(aboutItem)

        let updater = AppUpdater.shared
        if updater.isAvailable {
            statusMenu.addItem(makeSimpleItem(
                title: updater.menuTitle,
                symbol: "arrow.triangle.2.circlepath",
                action: #selector(handleCheckForUpdates),
                enabled: updater.canCheck
            ))
        }

        statusMenu.addItem(.separator())

        let quitItem = makeSimpleItem(
            title: "退出 ClipPin",
            symbol: "power",
            keyEquivalent: "q",
            action: #selector(handleQuit)
        )
        statusMenu.addItem(quitItem)
    }

    private func makeActionItem(
        title: String,
        symbol: String,
        combo: KeyCombo,
        action: Selector
    ) -> NSMenuItem {
        let keyEq = combo.isDisabled ? "" : combo.menuKeyEquivalent
        let item = NSMenuItem(title: title, action: action, keyEquivalent: keyEq)
        item.target = self
        item.image = menuSymbolImage(symbol)
        if !keyEq.isEmpty {
            item.keyEquivalentModifierMask = combo.nsEventModifierFlags
        }
        return item
    }

    private func makeSimpleItem(
        title: String,
        symbol: String,
        keyEquivalent: String = "",
        action: Selector,
        enabled: Bool = true
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: keyEquivalent)
        item.target = self
        item.isEnabled = enabled
        item.image = menuSymbolImage(symbol)
        return item
    }

    private func menuSymbolImage(_ symbolName: String, tint: NSColor? = nil) -> NSImage? {
        guard let base = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil) else {
            return nil
        }
        var config = NSImage.SymbolConfiguration(pointSize: 13.5, weight: .regular)
        if let tint {
            config = config.applying(.init(paletteColors: [tint]))
            let img = base.withSymbolConfiguration(config) ?? base
            img.isTemplate = false
            return img
        }
        let img = base.withSymbolConfiguration(config) ?? base
        img.isTemplate = true
        return img
    }

    // MARK: - Actions

    @objc private func handleToggleClipboard() {
        ClipboardPanelController.shared.togglePanel()
    }

    @objc private func handleScreenshotEdit() {
        ScreenCaptureCoordinator.shared.startCapture(immediateCopy: false)
    }

    @objc private func handleScreenshotCopy() {
        ScreenCaptureCoordinator.shared.startCapture(immediateCopy: true)
    }

    @objc private func handlePinFromClipboard() {
        PinWindowManager.shared.pinFromCurrentPasteboard()
    }

    @objc private func handleToggleAllPins() {
        PinWindowManager.shared.toggleAllPinsVisibility()
    }

    @objc private func handleRestoreLastClosedPin() {
        PinWindowManager.shared.restoreLastClosedPin()
    }

    @objc private func handleRestoreArchivedPin(_ sender: NSMenuItem) {
        guard !isIsolatedMode else { return }
        guard let idNumber = sender.representedObject as? NSNumber else { return }
        let pinID = idNumber.int64Value
        guard ClipPinStorage.shared.promoteClosedPinToMostRecent(id: pinID) else { return }
        PinWindowManager.shared.restoreLastClosedPin()
    }

    @objc private func handleClearClosedPins() {
        guard !isIsolatedMode else { return }
        ClipPinStorage.shared.clearClosedPins()
        settingsController?.viewModel.refreshRuntimeMetrics()
    }

    private func buildArchivedPinsSubmenu(totalClosedCount: Int) -> NSMenu {
        let submenu = NSMenu(title: "最近归档贴图")
        submenu.autoenablesItems = false

        let archivedPins = ClipPinStorage.shared.fetchClosedPins(limit: 8)
        let now = Date()

        for pin in archivedPins {
            let title = formattedArchivedPinTitle(pin, now: now)
            let symbol = pin.isTextPin ? "doc.text" : "photo"
            let item = NSMenuItem(
                title: title,
                action: #selector(handleRestoreArchivedPin(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.isEnabled = true
            item.image = menuSymbolImage(symbol)
            item.representedObject = NSNumber(value: pin.id)
            item.toolTip = formattedArchivedPinTooltip(pin)
            submenu.addItem(item)
        }

        if totalClosedCount > archivedPins.count {
            let moreItem = NSMenuItem(
                title: "仅显示最近 \(archivedPins.count) 条（共 \(totalClosedCount) 条归档）",
                action: nil,
                keyEquivalent: ""
            )
            moreItem.isEnabled = false
            submenu.addItem(moreItem)
        }

        submenu.addItem(.separator())

        let clearItem = makeSimpleItem(
            title: "清空归档记录",
            symbol: "trash",
            action: #selector(handleClearClosedPins),
            enabled: true
        )
        submenu.addItem(clearItem)
        return submenu
    }

    private func formattedArchivedPinTitle(_ pin: ClosedPinRecord, now: Date) -> String {
        let relTime = Self.relativeClosedTimeDescription(from: pin.closedAt, relativeTo: now)
        if pin.isTextPin {
            let collapsed = (pin.textContent ?? "")
                .components(separatedBy: .whitespacesAndNewlines)
                .filter { !$0.isEmpty }
                .joined(separator: " ")
            let snippet: String
            if collapsed.isEmpty {
                snippet = "空白文本贴图"
            } else if collapsed.count > 26 {
                snippet = String(collapsed.prefix(26)) + "…"
            } else {
                snippet = collapsed
            }
            return "\(snippet) · \(relTime)"
        }

        let dimensionSummary: String
        if let px = ClipPinStorage.shared.closedPinImagePixelSize(pin) {
            dimensionSummary = "图片 \(px.width)×\(px.height) px"
        } else if pin.frameWidth > 0, pin.frameHeight > 0 {
            let fw = max(1, Int(pin.frameWidth.rounded()))
            let fh = max(1, Int(pin.frameHeight.rounded()))
            dimensionSummary = "图片 \(fw)×\(fh) pt"
        } else {
            dimensionSummary = "图片贴图"
        }

        let hasAnnotations = (pin.annotationJSON?.isEmpty == false)
        if hasAnnotations {
            return "\(dimensionSummary) · 含标注 · \(relTime)"
        }
        return "\(dimensionSummary) · \(relTime)"
    }

    private func formattedArchivedPinTooltip(_ pin: ClosedPinRecord) -> String {
        if pin.isTextPin {
            let trimmed = (pin.textContent ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return "点击恢复该文本贴图" }
            if trimmed.count > 220 {
                return String(trimmed.prefix(220)) + "…"
            }
            return trimmed
        }
        let fw = max(1, Int(pin.frameWidth.rounded()))
        let fh = max(1, Int(pin.frameHeight.rounded()))
        let zoomPercent = Int((pin.zoomScale * 100.0).rounded())
        let opacityPercent = Int((pin.opacity * 100.0).rounded())
        return "窗口尺寸 \(fw)×\(fh) pt · 缩放 \(zoomPercent)% · 不透明度 \(opacityPercent)%"
    }

    private static func relativeClosedTimeDescription(from date: Date, relativeTo now: Date) -> String {
        let elapsed = max(0, now.timeIntervalSince(date))
        if elapsed < 45 {
            return "刚刚"
        }
        if elapsed < 3600 {
            return "\(max(1, Int(elapsed / 60))) 分钟前"
        }
        if elapsed < 86_400 {
            return "\(max(1, Int(elapsed / 3600))) 小时前"
        }
        if elapsed < 86_400 * 7 {
            return "\(max(1, Int(elapsed / 86_400))) 天前"
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "MM-dd HH:mm"
        return formatter.string(from: date)
    }

    @objc private func handleUnlockAllClickThrough() {
        PinWindowManager.shared.unlockAllClickThroughPins()
    }

    @objc private func handleCloseAllPins() {
        PinWindowManager.shared.closeAllPins()
    }

    @objc private func handleClearUnpinnedHistoryMenu() {
        guard !isIsolatedMode else { return }
        let count = ClipPinStorage.shared.unpinnedItemsCount()
        guard count > 0 else { return }

        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.icon = AppBrandIcon.appIcon
        alert.messageText = "确定清空 \(count) 条未固定的剪贴板历史？"
        alert.informativeText = "已固定的剪贴板条目以及最近关闭的贴图归档将被完整保留，此操作不可撤销。"
        let clearButton = alert.addButton(withTitle: "清空历史")
        clearButton.hasDestructiveAction = true
        alert.addButton(withTitle: "取消")
        alert.window.level = .floating

        if alert.runModal() == .alertFirstButtonReturn {
            ClipPinStorage.shared.clearUnpinnedHistory()
            PasteboardService.shared.onItemsChanged?()
            settingsController?.viewModel.refreshRuntimeMetrics()
        }
    }

    @objc private func handleOpenHotkeyConflicts() {
        ensureSettingsController().viewModel.shortcutScope = nil
        openSettings(tab: .hotkeys)
    }

    @objc private func handleOpenSettingsMenu() {
        openSettings(tab: nil)
    }

    @objc private func handleOpenAboutMenu() {
        openSettings(tab: .about)
    }

    @MainActor @objc private func handleCheckForUpdates() {
        AppUpdater.shared.checkForUpdates()
    }

    private func ensureSettingsController() -> SettingsWindowController {
        if let existing = settingsController {
            return existing
        }
        let created = SettingsWindowController(isDemoPreview: isIsolatedMode)
        settingsController = created
        return created
    }

    private func openSettings(tab: SettingsTab?) {
        ensureSettingsController().showWindow(tab: tab, animated: false)
    }

    @objc private func handleQuit() {
        NSApp.terminate(nil)
    }

    // MARK: - Self-Test Mode

    private func startSelfTestMode() {
        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler {
            NSApp.terminate(nil)
        }
        source.resume()
        self.sigtermSource = source

        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) { [weak self] in
            self?.emitSelfTestSummaryJSON()
            if let exitAfter = self?.selfTestExitAfter {
                let remaining = max(0, exitAfter - 3.0)
                DispatchQueue.main.asyncAfter(deadline: .now() + remaining) {
                    NSApp.terminate(nil)
                }
            }
        }
    }

    private func emitSelfTestSummaryJSON() {
        var statesDict: [String: String] = [:]
        for action in HotkeyAction.allCases {
            let state = HotkeyManager.shared.states[action] ?? .disabled
            statesDict[action.rawValue] = HotkeyPresentation.statusSummary(for: state)
        }

        let physFootprint = ProcessMetrics.currentPhysFootprintBytes()
        let residentBytes = ProcessMetrics.currentResidentBytes()

        let payload: [String: Any] = [
            "pid": ProcessInfo.processInfo.processIdentifier,
            "physFootprintBytes": physFootprint,
            "physFootprintMB": Double(physFootprint) / (1024.0 * 1024.0),
            "residentMemoryBytes": residentBytes,
            "hotkeyStates": statesDict,
            "hasConflicts": HotkeyManager.shared.hasConflicts,
            "totalDiskUsageBytes": ClipPinStorage.shared.totalDiskUsageBytes(),
            "activePinCount": PinWindowManager.shared.activePinCount,
            "closedPinsCount": ClipPinStorage.shared.closedPinsCount(),
            "screenRecordingPermission": CGPreflightScreenCaptureAccess(),
            "accessibilityPermission": AXIsProcessTrusted(),
            "statusItemReady": (statusItem != nil)
        ]

        if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]),
           let json = String(data: data, encoding: .utf8) {
            print(json)
            fflush(stdout)
        }
    }
}
