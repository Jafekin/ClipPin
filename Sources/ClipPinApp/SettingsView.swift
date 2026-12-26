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
    @Published var recordingAction: HotkeyAction?
    @Published var demoStates: [HotkeyAction: HotkeyRegistrationState] = [:]
    @Published var diskUsageBytes: Int64 = 0
    @Published var physFootprintBytes: Int64 = 0
    @Published var newIgnoredBundleID: String = ""
    @Published var showManualBundleIDField: Bool = false
    @Published var newIgnoredPasteboardType: String = ""
    @Published var showCustomPasteboardTypeField: Bool = false
    @Published var screenRecordingGranted: Bool = false
    @Published var accessibilityGranted: Bool = false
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

    var hasConflicts: Bool {
        effectiveHotkeyStates.values.contains { state in
            if case .conflict = state { return true }
            return false
        }
    }

    var conflictCount: Int {
        effectiveHotkeyStates.values.filter { state in
            if case .conflict = state { return true }
            return false
        }.count
    }

    var appVersionDisplay: String {
        let shortVersion = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "1.0.0"
        let buildVersion = (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String) ?? "1"
        return "v\(shortVersion) (\(buildVersion))"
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
        if isDemoPreview {
            demoStates = HotkeyPresentation.previewStates(for: AppSettings.shared)
        } else {
            HotkeyManager.shared.registerAllFromSettings()
        }
    }

    func restoreDefaultHotkeys() {
        recordingAction = nil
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
                    AboutSettingsTab(viewModel: viewModel)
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

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            statusBanner

            VStack(alignment: .leading, spacing: 6) {
                sectionHeader("全局快捷键")

                VStack(spacing: 0) {
                    ForEach(Array(HotkeyAction.allCases.enumerated()), id: \.element) { index, action in
                        hotkeyRow(for: action)
                        if index < HotkeyAction.allCases.count - 1 {
                            insetDivider
                        }
                    }
                }
                .modifier(InsetGroupedCardModifier())
            }

            HStack(spacing: 8) {
                Image(systemName: "keyboard.badge.ellipsis")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                Text("点击键帽框可直接录制新组合键 · Esc 取消 · ⌫ 或悬停点击 × 停用")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("重新检测") {
                    viewModel.refreshHotkeyStates()
                }
                .controlSize(.small)

                Button("恢复默认") {
                    viewModel.restoreDefaultHotkeys()
                }
                .controlSize(.small)
            }
            .padding(.horizontal, 2)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
    }

    private var statusBanner: some View {
        HStack(spacing: 11) {
            ZStack {
                Circle()
                    .fill((viewModel.hasConflicts ? Color.orange : Color.green).opacity(0.16))
                    .frame(width: 32, height: 32)
                Image(systemName: viewModel.hasConflicts ? "exclamationmark.triangle.fill" : "checkmark.seal.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(viewModel.hasConflicts ? .orange : .green)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(
                    viewModel.hasConflicts
                        ? "检测到 \(viewModel.conflictCount) 项默认快捷键冲突"
                        : "全部全局快捷键已就绪"
                )
                .font(.system(size: 13, weight: .semibold))

                Text(
                    viewModel.hasConflicts
                        ? "可直接在下方点击键帽框改绑，无需关闭正在运行的 Maccy 或 PixPin。"
                        : "当前未检测到与系统或其他常驻菜单栏工具的快捷键冲突。"
                )
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(viewModel.hasConflicts ? Color.orange.opacity(0.10) : Color.green.opacity(0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(
                    viewModel.hasConflicts ? Color.orange.opacity(0.32) : Color.green.opacity(0.24),
                    lineWidth: 0.85
                )
        )
    }

    private func hotkeyRow(for action: HotkeyAction) -> some View {
        let state = viewModel.effectiveHotkeyStates[action] ?? .disabled
        let combo = settings.hotkey(for: action)
        let conflictReason: String? = {
            if case .conflict(let reason) = state { return reason }
            return nil
        }()
        let isRecordingBinding = Binding<Bool>(
            get: { viewModel.recordingAction == action },
            set: { newValue in
                if newValue {
                    viewModel.recordingAction = action
                } else if viewModel.recordingAction == action {
                    viewModel.recordingAction = nil
                }
            }
        )

        return HStack(alignment: .center, spacing: 11) {
            ZStack {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.accentColor.opacity(0.11))
                    .frame(width: 26, height: 26)
                Image(systemName: actionIconName(for: action))
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(Color.accentColor)
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(action.localizedTitle)
                        .font(.system(size: 13, weight: .medium))
                    statusPill(for: state)
                }

                if let reason = conflictReason {
                    HStack(spacing: 4) {
                        Image(systemName: "exclamationmark.circle.fill")
                            .font(.system(size: 10.5))
                        Text(reason)
                            .font(.system(size: 11.5))
                            .lineLimit(1)
                    }
                    .foregroundStyle(.orange)
                } else {
                    Text(action.localizedDescription)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 8)

            ShortcutRecorderView(
                actionTitle: action.localizedTitle,
                combo: combo,
                isRecording: isRecordingBinding,
                conflictReason: conflictReason,
                onComboChanged: { newCombo in
                    viewModel.updateHotkey(newCombo, for: action)
                }
            )
            .frame(width: 120, height: 28)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .help(action.localizedDescription)
    }

    private func actionIconName(for action: HotkeyAction) -> String {
        switch action {
        case .screenshotEdit:
            return "viewfinder"
        case .screenshotCopy:
            return "camera.on.rectangle"
        case .pinFromClipboard:
            return "pin"
        case .toggleClipboard:
            return "doc.on.clipboard"
        case .toggleAllPins:
            return "eye"
        }
    }

    @ViewBuilder
    private func statusPill(for state: HotkeyRegistrationState) -> some View {
        switch state {
        case .registered:
            Text("已就绪")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.green)
                .padding(.horizontal, 6.5)
                .padding(.vertical, 1.5)
                .background(Capsule().fill(Color.green.opacity(0.14)))
        case .conflict:
            Text("冲突")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.orange)
                .padding(.horizontal, 6.5)
                .padding(.vertical, 1.5)
                .background(Capsule().fill(Color.orange.opacity(0.16)))
        case .disabled:
            Text("未绑定")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6.5)
                .padding(.vertical, 1.5)
                .background(Capsule().fill(Color.secondary.opacity(0.14)))
        }
    }
}

// MARK: - Tab 2: Clipboard & Storage

private struct ClipboardStorageSettingsTab: View {
    @ObservedObject var viewModel: SettingsViewModel
    @ObservedObject var settings: AppSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            // Section 1: History & Privacy
            VStack(alignment: .leading, spacing: 6) {
                sectionHeader("历史记录与隐私保护")

                VStack(spacing: 0) {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("最大历史保留条数")
                                .font(.system(size: 13, weight: .medium))
                            Text("已固定条目永久保留，超出上限的旧记录按时间自动清理")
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
                        title: "自动过滤密码与敏感剪贴板内容",
                        subtitle: "忽略 ConcealedType / TransientType / AutoGeneratedType 等隐私标记",
                        isOn: $settings.filterConcealedPasswords
                    )

                    insetDivider

                    switchRow(
                        title: "图片与截图自动离线 OCR 索引",
                        subtitle: "后台提取中英文文字写入本地索引，支持在剪贴板直接搜索图中文字",
                        isOn: $settings.autoOCRClipboardImages
                    )
                }
                .modifier(InsetGroupedCardModifier())
            }

            // Section 2: Visual App Picker for Ignored Apps
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .center, spacing: 8) {
                    sectionHeader("忽略的应用（不记录其复制内容）")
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
                            Text("当前运行中的应用均已在忽略列表中")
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
                        Label("从运行中应用添加", systemImage: "macwindow.badge.plus")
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
                            Text("暂无忽略的应用，点击右上角“选择应用…”或从运行中应用添加")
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
                        .frame(height: viewModel.showManualBundleIDField ? 140 : 172)
                    }
                }
                .modifier(InsetGroupedCardModifier())
            }

            // Section 3: Advanced Pasteboard Types & Local Storage
            VStack(alignment: .leading, spacing: 6) {
                sectionHeader("高级过滤与本地存储")

                VStack(spacing: 0) {
                    // Pasteboard UTI filter row
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            Text("忽略的剪贴板类型")
                                .font(.system(size: 12.5, weight: .medium))

                            if settings.ignoredPasteboardTypes.isEmpty {
                                Text("未设置额外类型")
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
                                Text("本地数据库与缩略图缓存")
                                    .font(.system(size: 12.5, weight: .medium))
                                Text(viewModel.isDemoPreview ? "隔离预览模式" : viewModel.formattedBytes(viewModel.diskUsageBytes))
                                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 6.5)
                                    .padding(.vertical, 1.5)
                                    .background(Capsule().fill(Color.secondary.opacity(0.13)))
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
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(Capsule().fill(Color.secondary.opacity(0.12)))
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
                        title: "截图复制到剪贴板时同时保存 PNG 文件",
                        subtitle: "按 ClipPin_yyyy-MM-dd_HH-mm-ss.png 命名并完整保留 Retina 144 DPI 元数据",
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
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .fill(Color.secondary.opacity(0.10))
                            )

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
                            Text("放大镜默认颜色格式")
                                .font(.system(size: 13, weight: .medium))
                            Text("区域截图悬停取色时按 Shift 可实时切换 HEX 与 RGB")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Picker("", selection: $settings.colorFormatIsRGB) {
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

            // Section 2: Startup
            VStack(alignment: .leading, spacing: 6) {
                sectionHeader("启动与菜单栏")

                VStack(alignment: .leading, spacing: 0) {
                    switchRow(
                        title: "登录 macOS 时自动启动 ClipPin",
                        subtitle: "通过系统 SMAppService 常驻右上角菜单栏，无 Dock 图标打扰",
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
                    sectionHeader("系统权限状态")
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
                        detail: "用于多屏区域截图、智能窗口吸附、像素取色与滚动长截图拼接",
                        granted: viewModel.screenRecordingGranted,
                        requiredBadge: "必需",
                        action: viewModel.openScreenRecordingSettings
                    )

                    insetDivider

                    permissionRow(
                        icon: "accessibility",
                        title: "辅助功能",
                        detail: "用于剪贴板历史按 ↩ 后自动向目标应用发送 ⌘V 粘贴（未授权时自动降级为仅复制）",
                        granted: viewModel.accessibilityGranted,
                        requiredBadge: "推荐",
                        action: viewModel.openAccessibilitySettings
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
        requiredBadge: String,
        action: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 11) {
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill((granted ? Color.green : Color.orange).opacity(0.13))
                    .frame(width: 28, height: 28)
                Image(systemName: icon)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(granted ? .green : .orange)
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(title)
                        .font(.system(size: 13, weight: .medium))
                    Text(granted ? "已授权" : "未授权 · \(requiredBadge)")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(granted ? .green : .orange)
                        .padding(.horizontal, 6.5)
                        .padding(.vertical, 1.5)
                        .background(Capsule().fill((granted ? Color.green : Color.orange).opacity(0.15)))
                }
                Text(detail)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            Button(granted ? "系统设置…" : "前往授权…") {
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

    private var footprintUnderTarget: Bool {
        viewModel.physFootprintBytes < 35 * 1024 * 1024
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Brand hero card
            HStack(alignment: .center, spacing: 16) {
                Image(nsImage: AppBrandIcon.appIcon)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 68, height: 68)

                VStack(alignment: .leading, spacing: 5) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("ClipPin")
                            .font(.system(size: 20, weight: .bold))
                        Text(viewModel.appVersionDisplay)
                            .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 1.5)
                            .background(Capsule().fill(Color.secondary.opacity(0.13)))
                        Text("macOS 14+ 原生")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 1.5)
                            .background(Capsule().fill(Color.accentColor.opacity(0.13)))
                    }

                    Text("纯原生 Swift 菜单栏工具 · 双栏剪贴板历史、区域/滚动截图、向量标注与桌面贴图")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    HStack(spacing: 6) {
                        techPill("Swift 6 + AppKit")
                        techPill("Vision 离线中文 OCR")
                        techPill("SQLite WAL")
                        techPill("零遥测 · 无第三方依赖")
                    }
                    .padding(.top, 2)
                }
                Spacer(minLength: 0)
            }
            .padding(15)
            .modifier(InsetGroupedCardModifier())

            // Live Runtime & Storage metrics card
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    sectionHeader("实时资源与数据目录")
                    Spacer()
                    Button("刷新指标") {
                        viewModel.refreshRuntimeMetrics()
                    }
                    .controlSize(.small)

                    Button {
                        viewModel.openStorageDirectoryInFinder()
                    } label: {
                        Label("在访达中打开数据目录", systemImage: "folder")
                            .font(.system(size: 11.5))
                    }
                    .controlSize(.small)
                }

                HStack(spacing: 0) {
                    HStack(spacing: 10) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(Color.green.opacity(0.13))
                                .frame(width: 30, height: 30)
                            Image(systemName: "memorychip")
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(.green)
                        }
                        VStack(alignment: .leading, spacing: 1.5) {
                            HStack(spacing: 6) {
                                Text("常驻物理内存")
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(.secondary)
                                if footprintUnderTarget {
                                    Text("< 35 MB 目标")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(.green)
                                        .padding(.horizontal, 5.5)
                                        .padding(.vertical, 1)
                                        .background(Capsule().fill(Color.green.opacity(0.14)))
                                }
                            }
                            Text(ProcessMetrics.formattedMegabytes(viewModel.physFootprintBytes))
                                .font(.system(size: 15, weight: .bold).monospacedDigit())
                        }
                        Spacer()
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 11)
                    .frame(maxWidth: .infinity)

                    Divider()
                        .frame(height: 36)
                        .opacity(0.55)

                    HStack(spacing: 10) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(Color.accentColor.opacity(0.13))
                                .frame(width: 30, height: 30)
                            Image(systemName: "cylinder.split.1x2")
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(Color.accentColor)
                        }
                        VStack(alignment: .leading, spacing: 1.5) {
                            HStack(spacing: 6) {
                                Text("本地数据库与缓存")
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(.secondary)
                                if viewModel.isDemoPreview {
                                    Text("只读预览")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(Color.accentColor)
                                        .padding(.horizontal, 5.5)
                                        .padding(.vertical, 1)
                                        .background(Capsule().fill(Color.accentColor.opacity(0.14)))
                                }
                            }
                            Text(
                                viewModel.isDemoPreview
                                    ? "0 KB"
                                    : viewModel.formattedBytes(viewModel.diskUsageBytes)
                            )
                            .font(.system(size: 15, weight: .bold).monospacedDigit())
                        }
                        Spacer()
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 11)
                    .frame(maxWidth: .infinity)
                }
                .modifier(InsetGroupedCardModifier())
            }

            // Concise Shortcut Reference Card
            VStack(alignment: .leading, spacing: 6) {
                sectionHeader("常用交互速查")

                VStack(spacing: 0) {
                    shortcutReferenceRow(
                        icon: "doc.on.clipboard",
                        domain: "剪贴板面板",
                        summary: "↵ 粘贴  ·  ⌘C 仅复制  ·  ⌥↵ 纯文本  ·  ⌥D 贴图  ·  ⌥P 固定  ·  ⌘, 设置  ·  ⇧⌘1–9"
                    )
                    insetDivider
                    shortcutReferenceRow(
                        icon: "viewfinder",
                        domain: "截图与标注",
                        summary: "方向键 1px 微调  ·  ⌥拖拽复制  ·  ⌘[/] 图层  ·  Shift 等比/色值  ·  ⌘T 贴图"
                    )
                    insetDivider
                    shortcutReferenceRow(
                        icon: "pin",
                        domain: "桌面悬浮贴图",
                        summary: "双指捏合/滚轮缩放  ·  ⌥滚轮透明度  ·  ⌘拖拽导出  ·  双击折叠  ·  ⌘E 标注  ·  ⌘L 穿透"
                    )
                }
                .modifier(InsetGroupedCardModifier())
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
    }

    private func techPill(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 7.5)
            .padding(.vertical, 2)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(Color.secondary.opacity(0.11))
            )
    }

    private func shortcutReferenceRow(icon: String, domain: String, summary: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.accentColor)
                .frame(width: 18)
            Text(domain)
                .font(.system(size: 12.5, weight: .semibold))
                .frame(width: 82, alignment: .leading)
            Text(summary)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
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
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(Color(nsColor: .separatorColor).opacity(0.65), lineWidth: 0.75)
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

@ViewBuilder
private func switchRow(title: String, subtitle: String, isOn: Binding<Bool>) -> some View {
    HStack(spacing: 12) {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 13, weight: .medium))
            Text(subtitle)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        Spacer()
        Toggle("", isOn: isOn)
            .labelsHidden()
            .toggleStyle(MacOSSwitchToggleStyle())
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 9.5)
}

private struct MacOSSwitchToggleStyle: ToggleStyle {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        Button {
            if reduceMotion || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                configuration.isOn.toggle()
            } else {
                withAnimation(.easeInOut(duration: 0.14)) {
                    configuration.isOn.toggle()
                }
            }
        } label: {
            ZStack(alignment: configuration.isOn ? .trailing : .leading) {
                Capsule(style: .continuous)
                    .fill(
                        configuration.isOn
                            ? Color.accentColor
                            : (colorScheme == .dark
                                ? Color.white.opacity(0.20)
                                : Color.black.opacity(0.17))
                    )
                    .overlay(
                        Capsule(style: .continuous)
                            .stroke(
                                configuration.isOn
                                    ? Color.white.opacity(0.14)
                                    : (colorScheme == .dark
                                        ? Color.white.opacity(0.12)
                                        : Color.black.opacity(0.13)),
                                lineWidth: 0.6
                            )
                    )
                    .frame(width: 32, height: 18.5)

                Circle()
                    .fill(Color.white)
                    .overlay(
                        Circle()
                            .stroke(
                                Color.black.opacity(configuration.isOn ? 0.08 : 0.15),
                                lineWidth: 0.5
                            )
                    )
                    .shadow(
                        color: .black.opacity(colorScheme == .dark ? 0.28 : 0.20),
                        radius: 1.25,
                        x: 0,
                        y: 0.8
                    )
                    .frame(width: 15.5, height: 15.5)
                    .padding(.horizontal, 1.5)
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(.isButton)
        .accessibilityValue(configuration.isOn ? "已开启" : "已关闭")
    }
}
