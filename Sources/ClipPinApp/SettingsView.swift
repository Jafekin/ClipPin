import AppKit
import ApplicationServices
import ClipPinCore
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Ignored App Metadata Resolution

struct ResolvedAppDisplayInfo: Identifiable {
    let bundleID: String
    let displayName: String
    let icon: NSImage
    let isInstalled: Bool

    var id: String { bundleID }
}

enum IgnoredAppCatalog {
    private static var cache: [String: ResolvedAppDisplayInfo] = [:]

    private static let fallbackNames: [String: (name: String, symbol: String, hue: CGFloat)] = [
        "com.1password.1password": ("1Password 8", "key.fill", 0.58),
        "com.agilebits.onepassword7": ("1Password 7", "key.fill", 0.56),
        "com.bitwarden.desktop": ("Bitwarden", "lock.shield.fill", 0.60),
        "com.apple.keychainaccess": ("钥匙串访问", "key.horizontal.fill", 0.11),
        "com.apple.Passwords": ("密码", "key.viewfinder", 0.54),
        "com.lastpass.LastPass": ("LastPass", "lock.fill", 0.98),
        "org.keepassxc.keepassxc": ("KeePassXC", "checkmark.shield.fill", 0.36)
    ]

    static func resolve(bundleID: String) -> ResolvedAppDisplayInfo {
        if let cached = cache[bundleID] {
            return cached
        }

        if let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            let rawIcon = NSWorkspace.shared.icon(forFile: appURL.path)
            let icon = (rawIcon.copy() as? NSImage) ?? rawIcon
            icon.size = NSSize(width: 20, height: 20)

            var displayName = FileManager.default.displayName(atPath: appURL.path)
            if displayName.lowercased().hasSuffix(".app") {
                displayName = String(displayName.dropLast(4))
            }
            if displayName.isEmpty {
                let bundle = Bundle(url: appURL)
                displayName = (bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                    ?? (bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String)
                    ?? bundleID
            }

            let info = ResolvedAppDisplayInfo(
                bundleID: bundleID,
                displayName: displayName,
                icon: icon,
                isInstalled: true
            )
            cache[bundleID] = info
            return info
        }

        let preset = fallbackNames[bundleID]
        let fallbackName = preset?.name ?? humanizeBundleID(bundleID)
        let symbol = preset?.symbol ?? "app.badge.checkmark"
        let hue = preset?.hue ?? 0.58
        let icon = renderFallbackAppTile(symbolName: symbol, hue: hue)

        let info = ResolvedAppDisplayInfo(
            bundleID: bundleID,
            displayName: fallbackName,
            icon: icon,
            isInstalled: false
        )
        cache[bundleID] = info
        return info
    }

    static func runningCandidateApps(excluding existing: Set<String>) -> [ResolvedAppDisplayInfo] {
        let myBundleID = Bundle.main.bundleIdentifier
        var seen = Set<String>()
        var results: [ResolvedAppDisplayInfo] = []

        for app in NSWorkspace.shared.runningApplications {
            guard app.activationPolicy == .regular,
                  let bid = app.bundleIdentifier,
                  !bid.isEmpty,
                  bid != myBundleID,
                  !existing.contains(bid),
                  seen.insert(bid).inserted else {
                continue
            }
            if let icon = app.icon {
                let sized = (icon.copy() as? NSImage) ?? icon
                sized.size = NSSize(width: 16, height: 16)
                let name = app.localizedName ?? resolve(bundleID: bid).displayName
                results.append(
                    ResolvedAppDisplayInfo(
                        bundleID: bid,
                        displayName: name,
                        icon: sized,
                        isInstalled: true
                    )
                )
            } else {
                results.append(resolve(bundleID: bid))
            }
        }

        return results.sorted {
            $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending
        }
    }

    private static func humanizeBundleID(_ bundleID: String) -> String {
        let last = bundleID.split(separator: ".").last.map(String.init) ?? bundleID
        guard !last.isEmpty else { return bundleID }
        return last.prefix(1).uppercased() + last.dropFirst()
    }

    private static func renderFallbackAppTile(symbolName: String, hue: CGFloat) -> NSImage {
        let size = NSSize(width: 20, height: 20)
        return NSImage(size: size, flipped: false) { rect in
            let tileRect = rect.insetBy(dx: 0.75, dy: 0.75)
            let path = NSBezierPath(roundedRect: tileRect, xRadius: 5, yRadius: 5)
            let topColor = NSColor(hue: hue, saturation: 0.62, brightness: 0.88, alpha: 1.0)
            let bottomColor = NSColor(hue: hue, saturation: 0.74, brightness: 0.66, alpha: 1.0)
            if let gradient = NSGradient(starting: topColor, ending: bottomColor) {
                gradient.draw(in: path, angle: -90)
            } else {
                topColor.setFill()
                path.fill()
            }

            NSColor(white: 1.0, alpha: 0.24).setStroke()
            path.lineWidth = 0.75
            path.stroke()

            if let symbol = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil) {
                let config = NSImage.SymbolConfiguration(pointSize: 10.5, weight: .semibold)
                    .applying(.init(paletteColors: [.white]))
                let configured = symbol.withSymbolConfiguration(config) ?? symbol
                let symSize = configured.size
                let drawRect = NSRect(
                    x: rect.midX - symSize.width / 2,
                    y: rect.midY - symSize.height / 2,
                    width: symSize.width,
                    height: symSize.height
                )
                configured.draw(in: drawRect)
            }
            return true
        }
    }
}

// MARK: - ViewModel

final class SettingsViewModel: ObservableObject {
    @Published var selectedTab: SettingsTab = .hotkeys
    @Published var shortcutScope: LocalShortcutScope? {
        didSet { recordingAction = nil }
    }
    @Published var recordingError: String?
    @Published var recordingAction: ShortcutTarget? {
        didSet {
            guard oldValue != recordingAction else { return }
            recordingError = nil
            guard !isDemoPreview else { return }
            // Let the recorder see combinations currently claimed by our Carbon registrations.
            if recordingAction == nil {
                HotkeyManager.shared.registerAllFromSettings()
            } else if oldValue == nil {
                HotkeyManager.shared.unregisterAll()
            }
        }
    }
    @Published var demoStates: [HotkeyAction: HotkeyRegistrationState] = [:]
    @Published var diskUsageBytes: Int64 = 0
    @Published var physFootprintBytes: Int64 = 0
    @Published var newIgnoredBundleID: String = ""
    @Published var showManualBundleIDField: Bool = false
    @Published var newIgnoredPasteboardType: String = ""
    @Published var showCustomPasteboardTypeField: Bool = false
    @Published var screenRecordingGranted: Bool = false
    @Published var accessibilityGranted: Bool = false
    @Published var fullDiskAccessGranted: Bool = false
    @Published var launchAtLoginEnabled: Bool = false
    @Published var launchAtLoginError: String?
    @Published var showClearConfirmation: Bool = false
    @Published var lastActionNotice: String?

    weak var hostWindow: NSWindow?
    let isDemoPreview: Bool

    init(isDemoPreview: Bool) {
        self.isDemoPreview = isDemoPreview
        refreshAll()
    }

    var effectiveHotkeyStates: [HotkeyAction: HotkeyRegistrationState] {
        isDemoPreview ? demoStates : HotkeyManager.shared.states
    }

    var conflictCount: Int {
        effectiveHotkeyStates.values.filter { state in
            if case .conflict = state { return true }
            return false
        }.count
    }

    var appVersionDisplay: String {
        guard let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String else {
            return "开发版"
        }
        return "v\(version)"
    }

    func refreshAll() {
        refreshPermissions()
        refreshLaunchAtLoginStatus()
        refreshRuntimeMetrics()
        if isDemoPreview {
            demoStates = HotkeyPresentation.previewStates(for: AppSettings.shared)
        }
    }

    func refreshRuntimeMetrics() {
        physFootprintBytes = ProcessMetrics.currentPhysFootprintBytes()
        diskUsageBytes = isDemoPreview ? 0 : ClipPinStorage.shared.totalDiskUsageBytes()
    }

    func refreshHotkeyStates() {
        if isDemoPreview {
            demoStates = HotkeyPresentation.previewStates(for: AppSettings.shared)
        } else {
            HotkeyManager.shared.registerAllFromSettings()
        }
        showNotice("已重新检测全局快捷键状态")
    }

    func updateHotkey(_ combo: KeyCombo, for action: HotkeyAction) {
        AppSettings.shared.setHotkey(combo, for: action)
        guard recordingAction == nil || isDemoPreview else { return }
        if isDemoPreview {
            demoStates = HotkeyPresentation.previewStates(for: AppSettings.shared)
        } else {
            HotkeyManager.shared.registerAllFromSettings()
        }
    }

    func restoreDefaultHotkeys() {
        recordingAction = nil
        if let scope = shortcutScope {
            for action in scope.actions {
                AppSettings.shared.setLocalShortcut(action.defaultCombo, for: action)
            }
            showNotice("已恢复「\(scope.title)」的默认快捷键")
            return
        }
        for action in HotkeyAction.allCases {
            AppSettings.shared.setHotkey(AppSettings.defaultHotkey(for: action), for: action)
        }
        if isDemoPreview {
            demoStates = HotkeyPresentation.previewStates(for: AppSettings.shared)
        } else {
            HotkeyManager.shared.registerAllFromSettings()
        }
        showNotice("已恢复默认快捷键")
    }

    func refreshDiskUsage() {
        refreshRuntimeMetrics()
    }

    func clearUnpinnedHistory() {
        guard !isDemoPreview else {
            showNotice("预览模式下不会修改真实历史数据")
            return
        }
        ClipPinStorage.shared.clearUnpinnedHistory()
        PasteboardService.shared.onItemsChanged?()
        refreshRuntimeMetrics()
        showNotice("已清空未固定的剪贴板历史")
    }

    func addIgnoredBundleID(_ explicit: String? = nil) {
        let raw = explicit ?? newIgnoredBundleID
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if !AppSettings.shared.ignoredBundleIDs.contains(trimmed) {
            AppSettings.shared.ignoredBundleIDs.append(trimmed)
            let resolved = IgnoredAppCatalog.resolve(bundleID: trimmed)
            showNotice("已忽略 \(resolved.displayName)")
        }
        if explicit == nil {
            newIgnoredBundleID = ""
        }
    }

    func removeIgnoredBundleID(_ id: String) {
        AppSettings.shared.ignoredBundleIDs.removeAll { $0 == id }
    }

    func chooseIgnoredApplications() {
        let panel = NSOpenPanel()
        panel.title = "选择不记录剪贴板内容的应用"
        panel.message = "选中应用在最前台复制的内容将被 ClipPin 自动跳过"
        panel.prompt = "添加忽略"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.treatsFilePackagesAsDirectories = false
        panel.allowedContentTypes = [.applicationBundle, .application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.level = .floating

        let handleSelection: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard let self, response == .OK else { return }
            var addedCount = 0
            for url in panel.urls {
                if let bid = Bundle(url: url)?.bundleIdentifier, !bid.isEmpty {
                    if !AppSettings.shared.ignoredBundleIDs.contains(bid) {
                        AppSettings.shared.ignoredBundleIDs.append(bid)
                        addedCount += 1
                    }
                }
            }
            if addedCount > 0 {
                self.showNotice("已添加 \(addedCount) 个忽略应用")
            }
        }

        if let window = hostWindow, window.isVisible {
            panel.beginSheetModal(for: window, completionHandler: handleSelection)
        } else {
            NSApp.activate(ignoringOtherApps: true)
            handleSelection(panel.runModal())
        }
    }

    func addIgnoredPasteboardType(_ explicit: String? = nil) {
        let raw = explicit ?? newIgnoredPasteboardType
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if !AppSettings.shared.ignoredPasteboardTypes.contains(trimmed) {
            AppSettings.shared.ignoredPasteboardTypes.append(trimmed)
        }
        if explicit == nil {
            newIgnoredPasteboardType = ""
        }
    }

    func removeIgnoredPasteboardType(_ type: String) {
        AppSettings.shared.ignoredPasteboardTypes.removeAll { $0 == type }
    }

    func chooseAutoSaveDirectory() {
        let panel = NSOpenPanel()
        panel.title = "选择截图自动保存目录"
        panel.prompt = "选择目录"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.level = .floating
        let current = NSString(string: AppSettings.shared.autoSaveDirectoryPath).expandingTildeInPath
        panel.directoryURL = URL(fileURLWithPath: current, isDirectory: true)

        let handleSelection: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let url = panel.url else { return }
            let home = FileManager.default.homeDirectoryForCurrentUser.path
            if url.path.hasPrefix(home) {
                let relative = "~" + url.path.dropFirst(home.count)
                AppSettings.shared.autoSaveDirectoryPath = relative
            } else {
                AppSettings.shared.autoSaveDirectoryPath = url.path
            }
        }

        if let window = hostWindow, window.isVisible {
            panel.beginSheetModal(for: window, completionHandler: handleSelection)
        } else {
            NSApp.activate(ignoringOtherApps: true)
            handleSelection(panel.runModal())
        }
    }

    func revealAutoSaveDirectoryInFinder() {
        let expanded = NSString(string: AppSettings.shared.autoSaveDirectoryPath).expandingTildeInPath
        let url = URL(fileURLWithPath: expanded, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        NSWorkspace.shared.open(url)
    }

    func openStorageDirectoryInFinder() {
        NSWorkspace.shared.open(ClipPinStorage.shared.baseDirectoryURL)
    }

    func refreshPermissions() {
        screenRecordingGranted = CGPreflightScreenCaptureAccess()
        accessibilityGranted = AXIsProcessTrusted()
        fullDiskAccessGranted = FullDiskAccess.isGranted
    }

    func openScreenRecordingSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    func refreshLaunchAtLoginStatus() {
        let status = SMAppService.mainApp.status
        launchAtLoginEnabled = (status == .enabled)
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        launchAtLoginError = nil
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            refreshLaunchAtLoginStatus()
        } catch {
            launchAtLoginEnabled = (SMAppService.mainApp.status == .enabled)
            launchAtLoginError = "当前签名状态下无法注册开机自启动（\(error.localizedDescription)）。"
        }
    }

    func formattedBytes(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useBytes, .useKB, .useMB, .useGB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: max(0, bytes))
    }

    private func showNotice(_ message: String) {
        lastActionNotice = message
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.4) { [weak self] in
            if self?.lastActionNotice == message {
                self?.lastActionNotice = nil
            }
        }
    }
}

// MARK: - Root Settings View

struct SettingsView: View {
    @ObservedObject var viewModel: SettingsViewModel
    @ObservedObject var settings = AppSettings.shared
    @ObservedObject var hotkeyManager = HotkeyManager.shared

    var body: some View {
        ZStack(alignment: .bottom) {
            Group {
                switch viewModel.selectedTab {
                case .hotkeys:
                    HotkeysSettingsTab(viewModel: viewModel, settings: settings, hotkeyManager: hotkeyManager)
                case .clipboard:
                    ClipboardStorageSettingsTab(viewModel: viewModel, settings: settings)
                case .general:
                    GeneralCaptureSettingsTab(viewModel: viewModel, settings: settings)
                case .about:
                    AboutSettingsTab(viewModel: viewModel, settings: settings)
                }
            }
            .frame(width: SettingsWindowController.contentWidth, alignment: .top)
            .frame(maxHeight: .infinity, alignment: .top)

            if let notice = viewModel.lastActionNotice {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                        .font(.system(size: 12, weight: .semibold))
                    Text(notice)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.primary)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background(
                    Capsule()
                        .fill(.regularMaterial)
                        .shadow(color: .black.opacity(0.14), radius: 8, y: 2)
                )
                .overlay(
                    Capsule()
                        .stroke(Color(nsColor: .separatorColor).opacity(0.5), lineWidth: 0.75)
                )
                .padding(.bottom, 12)
                .transition(.opacity)
            }
        }
        .frame(width: SettingsWindowController.contentWidth)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear {
            viewModel.refreshAll()
        }
    }
}

// MARK: - Tab 1: Hotkeys

private struct HotkeysSettingsTab: View {
    @ObservedObject var viewModel: SettingsViewModel
    @ObservedObject var settings: AppSettings
    @ObservedObject var hotkeyManager: HotkeyManager

    private var targets: [ShortcutTarget] {
        if let scope = viewModel.shortcutScope {
            return scope.actions.map(ShortcutTarget.local)
        }
        return HotkeyAction.allCases.map(ShortcutTarget.global)
    }

    private var helpText: String {
        switch viewModel.recordingAction {
        case nil: return "点按键位可重新录制，录制时按 ⌫ 停用。"
        case .local(.pinDragExport): return "按下并松开修饰键，按 Esc 取消，按 ⌫ 停用。"
        default: return "按下新快捷键，按 Esc 取消，按 ⌫ 停用。"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Picker("快捷键范围", selection: $viewModel.shortcutScope) {
                    Text("全局快捷键").tag(nil as LocalShortcutScope?)
                    ForEach(LocalShortcutScope.allCases, id: \.self) { scope in
                        Text(scope.title).tag(Optional(scope))
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)

                if viewModel.shortcutScope == nil && viewModel.conflictCount > 0 {
                    Spacer()
                    Text("\(viewModel.conflictCount) 个快捷键可能冲突")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }

            let rows = targets
            VStack(spacing: 0) {
                ForEach(rows, id: \.self) { target in
                    hotkeyRow(for: target)
                    if target != rows.last { insetDivider }
                }
            }
            .modifier(InsetGroupedCardModifier())

            HStack(spacing: 8) {
                Text(helpText)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Spacer()
                if viewModel.shortcutScope == nil {
                    Button("重新检测") { viewModel.refreshHotkeyStates() }
                        .controlSize(.small)
                }
                Button("恢复本组默认") { viewModel.restoreDefaultHotkeys() }
                    .controlSize(.small)
            }
            .padding(.horizontal, 2)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
    }

    private func conflictReason(for target: ShortcutTarget, combo: KeyCombo) -> String? {
        if viewModel.recordingAction == target, let error = viewModel.recordingError { return error }
        switch target {
        case .global(let action):
            if case .conflict(let reason) = viewModel.effectiveHotkeyStates[action] { return reason }
            return nil
        case .local(let action):
            return settings.localShortcutError(combo, for: action)
        }
    }

    private func hotkeyRow(for target: ShortcutTarget) -> some View {
        let combo = switch target {
        case .global(let action): settings.hotkey(for: action)
        case .local(let action): settings.localShortcut(for: action)
        }
        let reason = conflictReason(for: target, combo: combo)
        let recording = Binding<Bool>(
            get: { viewModel.recordingAction == target },
            set: { newValue in
                if newValue {
                    viewModel.recordingAction = target
                } else if viewModel.recordingAction == target {
                    viewModel.recordingAction = nil
                }
            }
        )
        return HStack(alignment: .center, spacing: 11) {
            Image(systemName: target.icon)
                .font(.system(size: 15))
                .foregroundStyle(.secondary)
                .frame(width: 22)

            VStack(alignment: .leading, spacing: 2) {
                Text(target.title)
                if let reason {
                    Label(reason, systemImage: "exclamationmark.triangle.fill")
                        .font(.callout)
                        .foregroundStyle(.orange)
                        .lineLimit(1)
                } else {
                    Text(target.detail)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 8)
            ShortcutRecorderView(
                target: target,
                combo: combo,
                isRecording: recording,
                conflictReason: reason,
                validate: { candidate in
                    viewModel.recordingError = target.recordingError(for: candidate, in: settings)
                    return viewModel.recordingError == nil
                },
                onComboChanged: { newCombo in
                    switch target {
                    case .global(let action): viewModel.updateHotkey(newCombo, for: action)
                    case .local(let action): settings.setLocalShortcut(newCombo, for: action)
                    }
                }
            )
            .frame(width: 120, height: 28)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .help(reason ?? target.detail)
    }
}

// MARK: - Tab 2: Clipboard & Storage

private struct ClipboardStorageSettingsTab: View {
    @ObservedObject var viewModel: SettingsViewModel
    @ObservedObject var settings: AppSettings

    private var ignoredAppsListHeight: CGFloat {
        // Keep storage actions visible when either optional input row is open.
        172 - (viewModel.showManualBundleIDField ? 32 : 0) - (viewModel.showCustomPasteboardTypeField ? 32 : 0)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            // Section 1: History & Privacy
            VStack(alignment: .leading, spacing: 6) {
                sectionHeader("剪贴板历史")

                VStack(spacing: 0) {
                    switchRow(
                        title: "在鼠标指针旁打开剪贴板",
                        isOn: $settings.clipboardOpensAtMouse
                    )

                    insetDivider

                    switchRow(
                        title: "输入时在文字光标旁打开剪贴板",
                        subtitle: settings.clipboardPanelFollowsCaret && !viewModel.accessibilityGranted
                            ? "暂时无法定位光标。请在「截图与通用」中为 ClipPin 授予辅助功能权限。"
                            : "优先于鼠标位置。需要辅助功能权限，无法定位时沿用原位置设置。",
                        isOn: $settings.clipboardPanelFollowsCaret
                    )

                    insetDivider

                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("保留记录上限")
                                .font(.system(size: 13, weight: .medium))
                            Text("超出上限时移除最早的记录，已固定的记录除外。")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Slider(
                            value: Binding(
                                get: { Double(min(1000, max(50, settings.maxHistoryItems))) },
                                set: { newValue in
                                    let stepped = Int((newValue / 10.0).rounded()) * 10
                                    settings.maxHistoryItems = min(1000, max(50, stepped))
                                }
                            ),
                            in: 50...1000
                        )
                        .frame(width: 132)

                        Text("\(settings.maxHistoryItems) 条")
                            .font(.system(size: 12, weight: .semibold).monospacedDigit())
                            .frame(width: 48, alignment: .trailing)

                        Stepper(
                            "",
                            value: Binding(
                                get: { settings.maxHistoryItems },
                                set: { settings.maxHistoryItems = min(1000, max(50, $0)) }
                            ),
                            in: 50...1000,
                            step: 10
                        )
                        .labelsHidden()
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)

                    insetDivider

                    switchRow(
                        title: "跳过敏感内容",
                        subtitle: "不记录应用标记为敏感、临时或自动生成的内容。",
                        isOn: $settings.filterConcealedPasswords
                    )

                    insetDivider

                    switchRow(
                        title: "识别图片中的文字",
                        subtitle: "在本机识别，搜索时也能找到图片里的文字。",
                        isOn: $settings.autoOCRClipboardImages
                    )
                }
                .modifier(InsetGroupedCardModifier())
            }

            // Section 2: Visual App Picker for Ignored Apps
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .center, spacing: 8) {
                    sectionHeader("不记录以下应用的复制内容")
                    Spacer()

                    Button {
                        viewModel.chooseIgnoredApplications()
                    } label: {
                        Label("选择应用…", systemImage: "plus.app")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .controlSize(.small)

                    Menu {
                        let candidates = IgnoredAppCatalog.runningCandidateApps(
                            excluding: Set(settings.ignoredBundleIDs)
                        )
                        if candidates.isEmpty {
                            Text("没有可添加的应用")
                        } else {
                            ForEach(candidates) { app in
                                Button {
                                    viewModel.addIgnoredBundleID(app.bundleID)
                                } label: {
                                    Label {
                                        Text(app.displayName)
                                    } icon: {
                                        Image(nsImage: app.icon)
                                    }
                                }
                            }
                        }
                        Divider()
                        Button {
                            if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                                viewModel.showManualBundleIDField.toggle()
                            } else {
                                withAnimation(.easeInOut(duration: 0.15)) {
                                    viewModel.showManualBundleIDField.toggle()
                                }
                            }
                        } label: {
                            Label(
                                viewModel.showManualBundleIDField ? "隐藏手动输入 Bundle ID" : "手动输入 Bundle ID…",
                                systemImage: "pencil.and.ellipsis.rectangle"
                            )
                        }
                    } label: {
                        Label("从已打开的应用添加", systemImage: "macwindow.badge.plus")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .controlSize(.small)
                    .fixedSize()
                }

                VStack(spacing: 0) {
                    if viewModel.showManualBundleIDField {
                        HStack(spacing: 8) {
                            TextField("输入应用 Bundle ID，例如 com.apple.Terminal", text: $viewModel.newIgnoredBundleID)
                                .textFieldStyle(.roundedBorder)
                                .controlSize(.small)
                                .onSubmit { viewModel.addIgnoredBundleID() }
                            Button("添加") {
                                viewModel.addIgnoredBundleID()
                            }
                            .controlSize(.small)
                            .disabled(viewModel.newIgnoredBundleID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            Button("收起") {
                                if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                                    viewModel.showManualBundleIDField = false
                                } else {
                                    withAnimation(.easeInOut(duration: 0.15)) {
                                        viewModel.showManualBundleIDField = false
                                    }
                                }
                            }
                            .controlSize(.small)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        insetDivider
                    }

                    if settings.ignoredBundleIDs.isEmpty {
                        HStack {
                            Image(systemName: "app.dashed")
                                .foregroundStyle(.tertiary)
                            Text("尚未添加应用")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                            Spacer()
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 18)
                    } else {
                        ScrollView {
                            LazyVStack(spacing: 0) {
                                let resolvedApps = settings.ignoredBundleIDs.map(IgnoredAppCatalog.resolve(bundleID:))
                                ForEach(Array(resolvedApps.enumerated()), id: \.element.id) { idx, app in
                                    ignoredAppRow(app)
                                    if idx < resolvedApps.count - 1 {
                                        Divider()
                                            .opacity(0.45)
                                            .padding(.leading, 44)
                                    }
                                }
                            }
                        }
                        .frame(height: ignoredAppsListHeight)
                    }
                }
                .modifier(InsetGroupedCardModifier())
            }

            // Section 3: Advanced Pasteboard Types & Local Storage
            VStack(alignment: .leading, spacing: 6) {
                sectionHeader("过滤与存储")

                VStack(spacing: 0) {
                    // Pasteboard UTI filter row
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            Text("忽略的剪贴板类型")
                                .font(.system(size: 12.5, weight: .medium))

                            if settings.ignoredPasteboardTypes.isEmpty {
                                Text("无")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.tertiary)
                            } else {
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 5) {
                                        ForEach(settings.ignoredPasteboardTypes, id: \.self) { ptype in
                                            HStack(spacing: 4) {
                                                Text(ptype)
                                                    .font(.system(size: 10.5, design: .monospaced))
                                                    .lineLimit(1)
                                                Button {
                                                    viewModel.removeIgnoredPasteboardType(ptype)
                                                } label: {
                                                    Image(systemName: "xmark.circle.fill")
                                                        .font(.system(size: 10.5))
                                                        .foregroundStyle(.secondary)
                                                }
                                                .buttonStyle(.plain)
                                            }
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 2.5)
                                            .background(
                                                Capsule().fill(Color.secondary.opacity(0.12))
                                            )
                                        }
                                    }
                                }
                            }

                            Spacer()

                            if !settings.ignoredPasteboardTypes.contains("com.depthpicture.pixpin.metadata") {
                                Button("+ PixPin 元数据") {
                                    viewModel.addIgnoredPasteboardType("com.depthpicture.pixpin.metadata")
                                }
                                .controlSize(.small)
                            }

                            Button(viewModel.showCustomPasteboardTypeField ? "收起" : "自定义…") {
                                if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                                    viewModel.showCustomPasteboardTypeField.toggle()
                                } else {
                                    withAnimation(.easeInOut(duration: 0.14)) {
                                        viewModel.showCustomPasteboardTypeField.toggle()
                                    }
                                }
                            }
                            .controlSize(.small)
                        }

                        if viewModel.showCustomPasteboardTypeField {
                            HStack(spacing: 6) {
                                TextField("输入 UTI，例如 com.depthpicture.pixpin.metadata", text: $viewModel.newIgnoredPasteboardType)
                                    .textFieldStyle(.roundedBorder)
                                    .controlSize(.small)
                                    .onSubmit { viewModel.addIgnoredPasteboardType() }
                                Button("添加") {
                                    viewModel.addIgnoredPasteboardType()
                                }
                                .controlSize(.small)
                            }
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)

                    insetDivider

                    // Storage usage row
                    HStack(spacing: 10) {
                        Image(systemName: "internaldrive")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(Color.accentColor)
                            .frame(width: 20)

                        VStack(alignment: .leading, spacing: 1.5) {
                            HStack(spacing: 6) {
                                Text("本地数据")
                                    .font(.system(size: 12.5, weight: .medium))
                                Text(viewModel.isDemoPreview ? "隔离预览模式" : viewModel.formattedBytes(viewModel.diskUsageBytes))
                                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            Text("~/Library/Application Support/ClipPin")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }

                        Spacer()

                        Button("在访达中打开") {
                            viewModel.openStorageDirectoryInFinder()
                        }
                        .controlSize(.small)

                        Button("清空未固定历史…", role: .destructive) {
                            viewModel.showClearConfirmation = true
                        }
                        .controlSize(.small)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                }
                .modifier(InsetGroupedCardModifier())
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .confirmationDialog(
            "确定清空全部未固定的剪贴板历史？",
            isPresented: $viewModel.showClearConfirmation,
            titleVisibility: .visible
        ) {
            Button("清空未固定历史", role: .destructive) {
                viewModel.clearUnpinnedHistory()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("已固定的条目以及仍在最近关闭贴图栈中的图片会被保留。")
        }
    }

    private func ignoredAppRow(_ app: ResolvedAppDisplayInfo) -> some View {
        HStack(spacing: 10) {
            Image(nsImage: app.icon)
                .resizable()
                .interpolation(.high)
                .frame(width: 20, height: 20)
                .clipShape(RoundedRectangle(cornerRadius: 4.5, style: .continuous))

            Text(app.displayName)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.primary)

            if !app.isInstalled {
                Text("预设")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            Text(app.bundleID)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Button {
                viewModel.removeIgnoredBundleID(app.bundleID)
            } label: {
                Image(systemName: "minus.circle.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary.opacity(0.8))
            }
            .buttonStyle(.plain)
            .help("从忽略列表移除 \(app.displayName)")
        }
        .padding(.horizontal, 14)
        .frame(height: 34)
    }
}

// MARK: - Tab 3: General & Capture

private struct GeneralCaptureSettingsTab: View {
    @ObservedObject var viewModel: SettingsViewModel
    @ObservedObject var settings: AppSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Section 1: Capture & Color Picker
            VStack(alignment: .leading, spacing: 6) {
                sectionHeader("截图与取色")

                VStack(spacing: 0) {
                    switchRow(
                        title: "复制截图时同时保存 PNG 文件",
                        isOn: $settings.autoSaveScreenshots
                    )

                    insetDivider

                    HStack(spacing: 10) {
                        Image(systemName: "folder")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.secondary)
                        Text("自动保存目录")
                            .font(.system(size: 13, weight: .medium))
                        Spacer()
                        Text(settings.autoSaveDirectoryPath)
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)

                        Button {
                            viewModel.revealAutoSaveDirectoryInFinder()
                        } label: {
                            Image(systemName: "arrow.up.forward.app")
                        }
                        .controlSize(.small)
                        .help("在访达中打开保存目录")

                        Button("选择目录…") {
                            viewModel.chooseAutoSaveDirectory()
                        }
                        .controlSize(.small)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)

                    insetDivider

                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("取色格式")
                                .font(.system(size: 13, weight: .medium))
                            Text("截图时按 Shift 切换格式。")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Picker("取色格式", selection: $settings.colorFormatIsRGB) {
                            Text("HEX (#RRGGBB)").tag(false)
                            Text("RGB (r, g, b)").tag(true)
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .frame(width: 224)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                }
                .modifier(InsetGroupedCardModifier())
            }

            // Section 2: Appearance & Startup
            VStack(alignment: .leading, spacing: 6) {
                sectionHeader("外观与启动")

                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("应用图标")
                                .font(.system(size: 13, weight: .medium))
                            Text("访达中的图标会在下次构建安装时更新。")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        ForEach(AppIconStyle.allCases, id: \.self) { style in
                            let selected = style == settings.appIconStyle
                            Button {
                                settings.appIconStyle = style
                            } label: {
                                VStack(spacing: 3) {
                                    Image(nsImage: AppBrandIcon.image(for: style, pointSize: 46))
                                        .overlay {
                                            if selected {
                                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                    .stroke(Color.accentColor, lineWidth: 2)
                                            }
                                        }
                                    Text(style.displayName)
                                        .font(.system(size: 11.5, weight: selected ? .medium : .regular))
                                        .foregroundStyle(selected ? .primary : .secondary)
                                }
                                .frame(width: 60)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(style.displayName)
                            .accessibilityAddTraits(selected ? .isSelected : [])
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)

                    insetDivider
                    switchRow(
                        title: "在菜单栏使用彩色图标",
                        isOn: $settings.colorMenuBarIcon
                    )

                    insetDivider
                    switchRow(
                        title: "登录时打开 ClipPin",
                        isOn: Binding(
                            get: { viewModel.launchAtLoginEnabled },
                            set: { viewModel.setLaunchAtLogin($0) }
                        )
                    )
                    if let error = viewModel.launchAtLoginError {
                        Text(error)
                            .font(.system(size: 11))
                            .foregroundStyle(.orange)
                            .padding(.horizontal, 14)
                            .padding(.bottom, 8)
                    }
                }
                .modifier(InsetGroupedCardModifier())
            }

            // Section 3: Permissions
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    sectionHeader("系统权限")
                    Spacer()
                    Button("刷新状态") {
                        viewModel.refreshPermissions()
                    }
                    .controlSize(.small)
                }

                VStack(spacing: 0) {
                    permissionRow(
                        icon: "rectangle.dashed.badge.record",
                        title: "屏幕录制",
                        detail: "截图、取色和滚动截图需要此权限。",
                        granted: viewModel.screenRecordingGranted,
                        action: viewModel.openScreenRecordingSettings
                    )

                    insetDivider

                    permissionRow(
                        icon: "accessibility",
                        title: "辅助功能",
                        detail: "用于自动粘贴和定位文字光标。未授权时只复制。",
                        granted: viewModel.accessibilityGranted,
                        action: viewModel.openAccessibilitySettings
                    )

                    insetDivider

                    permissionRow(
                        icon: "externaldrive",
                        title: "完全磁盘访问",
                        detail: FullDiskAccess.canAllowSingleFolders
                            ? "粘贴 QQ、微信等 App 里的文件时需要，也可只允许单个文件夹。"
                            : "粘贴 QQ、微信等 App 里的文件时需要。",
                        granted: viewModel.fullDiskAccessGranted,
                        action: FullDiskAccess.openSettings
                    )
                }
                .modifier(InsetGroupedCardModifier())
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
    }

    private func permissionRow(
        icon: String,
        title: String,
        detail: String,
        granted: Bool,
        action: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 11) {
            Image(systemName: icon)
                .font(.system(size: 15))
                .foregroundStyle(.secondary)
                .frame(width: 22)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            Text(granted ? "已授权" : "未授权")
                .font(.callout)
                .foregroundStyle(.secondary)
            Button("系统设置…") {
                action()
            }
            .controlSize(.small)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

// MARK: - Tab 4: About

private struct AboutSettingsTab: View {
    @ObservedObject var viewModel: SettingsViewModel
    @ObservedObject var settings: AppSettings
    @ObservedObject private var updater = AppUpdater.shared

    private var updateDetail: String {
        if let version = updater.readyVersion {
            return "v\(version) 已下载。请结束截图并关闭贴图，空闲时或退出后安装。"
        }
        if !updater.isAvailable && !viewModel.isDemoPreview { return "请使用打包的 ClipPin.app 检查更新。" }
        switch updater.mode {
        case .automatic: return "每 6 小时检查 GitHub。没有贴图和截图任务时，空闲后自动重启。"
        case .notify: return "每 6 小时检查 GitHub，有新版本时提醒。"
        case .manual: return "只在点击「检查更新」时连接 GitHub。"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                Image(nsImage: AppBrandIcon.appIcon)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 64, height: 64)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("ClipPin")
                            .font(.title2.bold())
                        Text(viewModel.appVersionDisplay)
                            .font(.callout.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Text("剪贴板历史、截图标注与桌面贴图")
                        .foregroundStyle(.secondary)
                }
            }

            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("软件更新")
                    Text(updateDetail)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Picker("更新方式", selection: Binding(get: { updater.mode }, set: updater.setMode)) {
                    ForEach(AppUpdater.Mode.allCases, id: \.self) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .labelsHidden()
                .frame(width: 134)
                .disabled(!updater.isAvailable)
                Button("检查更新…") { updater.checkForUpdates() }
                    .disabled(!updater.canCheck)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .modifier(InsetGroupedCardModifier())

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    sectionHeader("资源占用")
                    Spacer()
                    Button("刷新") { viewModel.refreshRuntimeMetrics() }
                        .controlSize(.small)
                    Button("在访达中显示数据目录") { viewModel.openStorageDirectoryInFinder() }
                        .controlSize(.small)
                }
                HStack {
                    Text("内存")
                    Text(ProcessMetrics.formattedMegabytes(viewModel.physFootprintBytes))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("本地存储")
                    Text(viewModel.isDemoPreview ? "预览模式" : viewModel.formattedBytes(viewModel.diskUsageBytes))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .modifier(InsetGroupedCardModifier())
            }

            // Concise Shortcut Reference Card
            VStack(alignment: .leading, spacing: 6) {
                sectionHeader("常用快捷键")

                VStack(spacing: 0) {
                    ForEach(LocalShortcutScope.allCases, id: \.self) { scope in
                        if scope != .clipboard { insetDivider }
                        shortcutReferenceRow(scope)
                    }
                }
                .modifier(InsetGroupedCardModifier())
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
    }

    private func shortcutReferenceRow(_ scope: LocalShortcutScope) -> some View {
        let summary = scope.actions.compactMap { action -> String? in
            let combo = settings.localShortcut(for: action)
            guard !combo.isDisabled else { return nil }
            if action == .captureMoveSelection {
                let key = combo == action.defaultCombo ? "空格" : combo.displayString
                return "按住\(key)移动选区"
            }
            return "\(combo.displayString) \(action.localizedTitle)"
        }.joined(separator: "　")

        return Button {
            viewModel.shortcutScope = scope
            viewModel.selectedTab = .hotkeys
        } label: {
            HStack(spacing: 10) {
                Image(systemName: scope.icon)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .frame(width: 18)
                Text(scope.title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .frame(width: 82, alignment: .leading)
                Text(summary.isEmpty ? "未绑定快捷键" : summary)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.88)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("编辑\(scope.title)快捷键")
    }
}

// MARK: - Shared Sonoma Inset Grouped Styling

private struct InsetGroupedCardModifier: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor))
            )
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

@ViewBuilder
private func sectionHeader(_ title: String) -> some View {
    Text(title)
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(.secondary)
        .padding(.leading, 4)
}

private var insetDivider: some View {
    Divider()
        .opacity(0.55)
        .padding(.leading, 14)
}

private func switchRow(title: String, subtitle: String? = nil, isOn: Binding<Bool>) -> some View {
    Toggle(isOn: isOn) {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            if let subtitle {
                Text(subtitle)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    .toggleStyle(.switch)
    .padding(.horizontal, 14)
    .padding(.vertical, 9)
}
