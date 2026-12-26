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

    private var statusItem: NSStatusItem?
    private let statusMenu = NSMenu()
    private var settingsController: SettingsWindowController?
    private var cancellables: Set<AnyCancellable> = []
    private var sigtermSource: DispatchSourceSignal?

    private var isDemoPreview = false
    private var isSelfTest = false
    private var selfTestExitAfter: TimeInterval?

    func applicationDidFinishLaunching(_ notification: Notification) {
        parseCommandLineArguments()
        installStandardEditMenu()

        if !isDemoPreview && !isSelfTest {
            if handleExistingInstanceIfRunning() {
                NSApp.terminate(nil)
                return
            }
            registerDistributedReopenObserver()
        }

        let settingsCtrl = SettingsWindowController(isDemoPreview: isDemoPreview)
        self.settingsController = settingsCtrl

        setupStatusItem()
        observeConflictUpdates()

        if isDemoPreview {
            // Isolated preview: never touch real user db.sqlite3 or hijack global hotkeys.
            updateStatusIconAppearance()
            DemoPreviewHelper.launch(settingsController: settingsCtrl)
            return
        }

        wireCoreServices()
        PasteboardService.shared.startMonitoring()
        HotkeyManager.shared.registerAllFromSettings()
        updateStatusIconAppearance()

        if isSelfTest {
            startSelfTestMode()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        if !isDemoPreview {
            PasteboardService.shared.stopMonitoring()
            HotkeyManager.shared.unregisterAll()
        }
        DistributedNotificationCenter.default().removeObserver(self)
    }

    // MARK: - CLI Parsing

    private func parseCommandLineArguments() {
        let args = CommandLine.arguments
        isDemoPreview = args.contains("--demo-preview")
        isSelfTest = args.contains("--self-test")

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
        PasteboardService.shared.onItemsChanged = {
            ClipboardPanelController.shared.refreshIfVisible()
        }

        ClipboardPanelController.shared.onRequestPinRecord = { record in
            PinWindowManager.shared.pinClipboardRecord(record)
        }

        ScreenCaptureCoordinator.shared.onRequestCreatePin = { payload in
            PinWindowManager.shared.pinImage(
                baseImage: payload.baseImage,
                dpiScale: payload.dpiScale,
                document: payload.document,
                initialScreenFrame: payload.screenFrame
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
    }

    // MARK: - Standard Edit Menu (for TextField copy/paste in Settings)

    private func installStandardEditMenu() {
        let mainMenu = NSMenu()
        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "设置…", action: #selector(handleOpenSettingsMenu), keyEquivalent: ",")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "退出 ClipPin", action: #selector(handleQuit), keyEquivalent: "q")
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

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

        NSApp.mainMenu = mainMenu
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

    private func observeConflictUpdates() {
        HotkeyManager.shared.$states
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.updateStatusIconAppearance()
            }
            .store(in: &cancellables)
    }

    private var currentHasConflicts: Bool {
        if isDemoPreview {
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
        button.image = renderStatusBarIcon(showConflictBadge: hasConflicts)
        button.imagePosition = .imageOnly
        button.toolTip = hasConflicts
            ? "ClipPin（检测到快捷键冲突，点击查看）"
            : "ClipPin — 剪贴板 · 截图 · 贴图"
    }

    private func renderStatusBarIcon(showConflictBadge: Bool) -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: false) { _ in
            // Clean monochrome vector glyph: layered clipboard + subtle pin/crosshair mark.
            let bodyRect = NSRect(x: 3.0, y: 2.0, width: 11.0, height: 13.0)
            let body = NSBezierPath(roundedRect: bodyRect, xRadius: 2.2, yRadius: 2.2)
            body.lineWidth = 1.4
            NSColor.labelColor.setStroke()
            body.stroke()

            // Top clip bar
            let clipRect = NSRect(x: 6.0, y: 13.5, width: 5.0, height: 2.6)
            let clip = NSBezierPath(roundedRect: clipRect, xRadius: 1.0, yRadius: 1.0)
            NSColor.labelColor.setFill()
            clip.fill()

            // Subtle content lines
            let line1 = NSBezierPath()
            line1.move(to: NSPoint(x: 5.7, y: 10.2))
            line1.line(to: NSPoint(x: 11.3, y: 10.2))
            line1.move(to: NSPoint(x: 5.7, y: 7.4))
            line1.line(to: NSPoint(x: 9.8, y: 7.4))
            line1.lineWidth = 1.25
            line1.lineCapStyle = .round
            line1.stroke()

            // Bottom-right capture crosshair dot accent
            let dotRect = NSRect(x: 11.5, y: 1.8, width: 5.0, height: 5.0)
            if showConflictBadge {
                NSColor.controlBackgroundColor.setFill()
                NSBezierPath(ovalIn: dotRect.insetBy(dx: -1.0, dy: -1.0)).fill()
                NSColor.systemOrange.setFill()
                NSBezierPath(ovalIn: dotRect).fill()
            } else {
                let plus = NSBezierPath()
                plus.move(to: NSPoint(x: 14.0, y: 1.6))
                plus.line(to: NSPoint(x: 14.0, y: 6.2))
                plus.move(to: NSPoint(x: 11.7, y: 3.9))
                plus.line(to: NSPoint(x: 16.3, y: 3.9))
                plus.lineWidth = 1.35
                plus.lineCapStyle = .round
                NSColor.labelColor.setStroke()
                plus.stroke()
            }
            return true
        }
        // Keep template when no amber warning dot so macOS handles Light/Dark automatically.
        image.isTemplate = !showConflictBadge
        return image
    }

    // MARK: - Dynamic NSMenu

    func menuWillOpen(_ menu: NSMenu) {
        rebuildStatusMenu()
    }

    private func rebuildStatusMenu() {
        statusMenu.removeAllItems()

        let settings = AppSettings.shared

        statusMenu.addItem(makeActionItem(
            title: "打开剪贴板历史",
            combo: settings.hotkey(for: .toggleClipboard),
            action: #selector(handleToggleClipboard)
        ))
        statusMenu.addItem(makeActionItem(
            title: "截图并编辑",
            combo: settings.hotkey(for: .screenshotEdit),
            action: #selector(handleScreenshotEdit)
        ))
        statusMenu.addItem(makeActionItem(
            title: "截图并直接复制",
            combo: settings.hotkey(for: .screenshotCopy),
            action: #selector(handleScreenshotCopy)
        ))
        statusMenu.addItem(makeActionItem(
            title: "从剪贴板贴图",
            combo: settings.hotkey(for: .pinFromClipboard),
            action: #selector(handlePinFromClipboard)
        ))

        statusMenu.addItem(.separator())

        let headerItem = NSMenuItem(title: "贴图管理", action: nil, keyEquivalent: "")
        headerItem.isEnabled = false
        statusMenu.addItem(headerItem)

        let pinCount = PinWindowManager.shared.activePinCount
        let areHidden = PinWindowManager.shared.arePinsHidden
        let lockedCount = PinWindowManager.shared.lockedClickThroughCount
        let closedCount = isDemoPreview ? 0 : ClipPinStorage.shared.closedPinsCount()

        let toggleTitle: String
        if pinCount > 0 {
            toggleTitle = areHidden ? "显示全部贴图（\(pinCount)）" : "隐藏全部贴图（\(pinCount)）"
        } else {
            toggleTitle = "显示/隐藏全部贴图"
        }
        let togglePinsItem = makeActionItem(
            title: toggleTitle,
            combo: settings.hotkey(for: .toggleAllPins),
            action: #selector(handleToggleAllPins)
        )
        togglePinsItem.isEnabled = pinCount > 0
        statusMenu.addItem(togglePinsItem)

        let restoreTitle = closedCount > 0 ? "恢复最近关闭的贴图（\(closedCount)）" : "恢复最近关闭的贴图"
        let restoreItem = NSMenuItem(title: restoreTitle, action: #selector(handleRestoreLastClosedPin), keyEquivalent: "")
        restoreItem.target = self
        restoreItem.isEnabled = closedCount > 0
        statusMenu.addItem(restoreItem)

        let unlockTitle = lockedCount > 0 ? "解锁全部鼠标穿透贴图（\(lockedCount)）" : "解锁全部鼠标穿透贴图"
        let unlockItem = NSMenuItem(title: unlockTitle, action: #selector(handleUnlockAllClickThrough), keyEquivalent: "")
        unlockItem.target = self
        unlockItem.isEnabled = lockedCount > 0
        statusMenu.addItem(unlockItem)

        let closeAllItem = NSMenuItem(title: "关闭全部贴图", action: #selector(handleCloseAllPins), keyEquivalent: "")
        closeAllItem.target = self
        closeAllItem.isEnabled = pinCount > 0
        statusMenu.addItem(closeAllItem)

        statusMenu.addItem(.separator())

        if currentHasConflicts {
            let warnItem = NSMenuItem(title: "", action: #selector(handleOpenHotkeyConflicts), keyEquivalent: "")
            warnItem.target = self
            warnItem.attributedTitle = NSAttributedString(
                string: "⚠ 快捷键冲突（点击去设置调整）",
                attributes: [
                    .foregroundColor: NSColor.systemOrange,
                    .font: NSFont.menuFont(ofSize: 0)
                ]
            )
            statusMenu.addItem(warnItem)
        }

        let settingsItem = NSMenuItem(title: "设置…", action: #selector(handleOpenSettingsMenu), keyEquivalent: ",")
        settingsItem.target = self
        statusMenu.addItem(settingsItem)

        let quitItem = NSMenuItem(title: "退出 ClipPin", action: #selector(handleQuit), keyEquivalent: "q")
        quitItem.target = self
        statusMenu.addItem(quitItem)
    }

    private func makeActionItem(title: String, combo: KeyCombo, action: Selector) -> NSMenuItem {
        let keyEq = combo.isDisabled ? "" : combo.menuKeyEquivalent
        let item = NSMenuItem(title: title, action: action, keyEquivalent: keyEq)
        item.target = self
        if !keyEq.isEmpty {
            item.keyEquivalentModifierMask = combo.nsEventModifierFlags
        }
        return item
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

    @objc private func handleUnlockAllClickThrough() {
        PinWindowManager.shared.unlockAllClickThroughPins()
    }

    @objc private func handleCloseAllPins() {
        PinWindowManager.shared.closeAllPins()
    }

    @objc private func handleOpenHotkeyConflicts() {
        openSettings(tab: .hotkeys)
    }

    @objc private func handleOpenSettingsMenu() {
        openSettings(tab: nil)
    }

    private func openSettings(tab: SettingsTab?) {
        settingsController?.showWindow(tab: tab)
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

        let payload: [String: Any] = [
            "pid": ProcessInfo.processInfo.processIdentifier,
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
