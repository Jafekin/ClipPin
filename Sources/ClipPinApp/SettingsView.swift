import AppKit
import ApplicationServices
import ClipPinCore
import ServiceManagement
import SwiftUI

enum SettingsTab: Hashable {
    case hotkeys
    case clipboard
    case general
}

final class SettingsViewModel: ObservableObject {
    @Published var selectedTab: SettingsTab = .hotkeys
    @Published var recordingAction: HotkeyAction?
    @Published var demoStates: [HotkeyAction: HotkeyRegistrationState] = [:]
    @Published var diskUsageBytes: Int64 = 0
    @Published var newIgnoredBundleID: String = ""
    @Published var newIgnoredPasteboardType: String = ""
    @Published var screenRecordingGranted: Bool = false
    @Published var accessibilityGranted: Bool = false
    @Published var launchAtLoginEnabled: Bool = false
    @Published var launchAtLoginError: String?
    @Published var showClearConfirmation: Bool = false
    @Published var lastActionNotice: String?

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

    func refreshAll() {
        refreshPermissions()
        refreshLaunchAtLoginStatus()
        if isDemoPreview {
            demoStates = HotkeyPresentation.previewStates(for: AppSettings.shared)
            diskUsageBytes = 0
        } else {
            diskUsageBytes = ClipPinStorage.shared.totalDiskUsageBytes()
        }
    }

    func refreshHotkeyStates() {
        if isDemoPreview {
            demoStates = HotkeyPresentation.previewStates(for: AppSettings.shared)
        } else {
            HotkeyManager.shared.registerAllFromSettings()
        }
    }

    func updateHotkey(_ combo: KeyCombo, for action: HotkeyAction) {
        AppSettings.shared.setHotkey(combo, for: action)
        refreshHotkeyStates()
    }

    func restoreDefaultHotkeys() {
        recordingAction = nil
        for action in HotkeyAction.allCases {
            AppSettings.shared.setHotkey(AppSettings.defaultHotkey(for: action), for: action)
        }
        refreshHotkeyStates()
        showNotice("已恢复默认快捷键")
    }

    func refreshDiskUsage() {
        if isDemoPreview {
            diskUsageBytes = 0
        } else {
            diskUsageBytes = ClipPinStorage.shared.totalDiskUsageBytes()
        }
    }

    func clearUnpinnedHistory() {
        guard !isDemoPreview else {
            showNotice("预览模式下不会修改真实历史数据")
            return
        }
        ClipPinStorage.shared.clearUnpinnedHistory()
        PasteboardService.shared.onItemsChanged?()
        refreshDiskUsage()
        showNotice("已清空未固定的剪贴板历史")
    }

    func addIgnoredBundleID() {
        let trimmed = newIgnoredBundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if !AppSettings.shared.ignoredBundleIDs.contains(trimmed) {
            AppSettings.shared.ignoredBundleIDs.append(trimmed)
        }
        newIgnoredBundleID = ""
    }

    func removeIgnoredBundleID(_ id: String) {
        AppSettings.shared.ignoredBundleIDs.removeAll { $0 == id }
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
        panel.title = "选择截图保存目录"
        panel.prompt = "选择"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        let current = NSString(string: AppSettings.shared.autoSaveDirectoryPath).expandingTildeInPath
        panel.directoryURL = URL(fileURLWithPath: current, isDirectory: true)
        if panel.runModal() == .OK, let url = panel.url {
            let home = FileManager.default.homeDirectoryForCurrentUser.path
            if url.path.hasPrefix(home) {
                let relative = "~" + url.path.dropFirst(home.count)
                AppSettings.shared.autoSaveDirectoryPath = relative
            } else {
                AppSettings.shared.autoSaveDirectoryPath = url.path
            }
        }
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
            launchAtLoginError = "无法更新开机自启动：当前为本地未签名/临时签名应用（\(error.localizedDescription)）。"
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

struct SettingsView: View {
    @ObservedObject var viewModel: SettingsViewModel
    @ObservedObject var settings = AppSettings.shared
    @ObservedObject var hotkeyManager = HotkeyManager.shared

    var body: some View {
        VStack(spacing: 0) {
            // Modern macOS-style top segmented tab bar
            HStack(spacing: 6) {
                tabButton(tab: .hotkeys, title: "快捷键", icon: "keyboard", badgeCount: viewModel.conflictCount)
                tabButton(tab: .clipboard, title: "剪贴板与存储", icon: "doc.on.clipboard", badgeCount: 0)
                tabButton(tab: .general, title: "截图与通用", icon: "camera.viewfinder", badgeCount: 0)
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, 10)

            Divider()
                .opacity(0.6)

            Group {
                switch viewModel.selectedTab {
                case .hotkeys:
                    HotkeysSettingsTab(viewModel: viewModel, settings: settings, hotkeyManager: hotkeyManager)
                case .clipboard:
                    ClipboardStorageSettingsTab(viewModel: viewModel, settings: settings)
                case .general:
                    GeneralCaptureSettingsTab(viewModel: viewModel, settings: settings)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if let notice = viewModel.lastActionNotice {
                Divider()
                    .opacity(0.5)
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                        .font(.system(size: 12))
                    Text(notice)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 8)
            }
        }
        .frame(width: 680, height: 520)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear {
            viewModel.refreshAll()
        }
    }

    private func tabButton(tab: SettingsTab, title: String, icon: String, badgeCount: Int) -> some View {
        let selected = viewModel.selectedTab == tab
        return Button {
            viewModel.selectedTab = tab
        } label: {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: selected ? .semibold : .regular))
                Text(title)
                    .font(.system(size: 12.5, weight: selected ? .semibold : .medium))
                if badgeCount > 0 {
                    Text("\(badgeCount)")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Color.orange))
                }
            }
            .foregroundStyle(selected ? Color.accentColor : Color.secondary)
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(selected ? Color.accentColor.opacity(0.12) : Color.clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Tab 1: Hotkeys

private struct HotkeysSettingsTab: View {
    @ObservedObject var viewModel: SettingsViewModel
    @ObservedObject var settings: AppSettings
    @ObservedObject var hotkeyManager: HotkeyManager

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                statusBanner

                VStack(spacing: 0) {
                    ForEach(Array(HotkeyAction.allCases.enumerated()), id: \.element) { index, action in
                        hotkeyRow(for: action)
                        if index < HotkeyAction.allCases.count - 1 {
                            Divider()
                                .padding(.leading, 14)
                        }
                    }
                }
                .background(cardBackground)
                .overlay(cardBorder)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                HStack {
                    Text("录制提示：点击快捷键框或“重新绑定”后按下新组合键；Esc 取消，Backspace 清除。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("重新检测") {
                        viewModel.refreshHotkeyStates()
                    }
                    Button("恢复默认") {
                        viewModel.restoreDefaultHotkeys()
                    }
                }
                .padding(.top, 2)
            }
            .padding(10)
        }
    }

    private var statusBanner: some View {
        HStack(spacing: 10) {
            if viewModel.hasConflicts {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 16))
                    .foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text("检测到 \(viewModel.conflictCount) 项快捷键冲突")
                        .font(.system(size: 13, weight: .semibold))
                    Text("可直接在下方重新绑定，无需退出正在运行的 PixPin 或 Maccy。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else {
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 16))
                    .foregroundStyle(.green)
                VStack(alignment: .leading, spacing: 2) {
                    Text("全部全局快捷键已就绪")
                        .font(.system(size: 13, weight: .semibold))
                    Text("当前未检测到与系统或其他常驻应用的冲突。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(viewModel.hasConflicts ? Color.orange.opacity(0.11) : Color.green.opacity(0.09))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(viewModel.hasConflicts ? Color.orange.opacity(0.32) : Color.green.opacity(0.25), lineWidth: 1)
        )
    }

    private func hotkeyRow(for action: HotkeyAction) -> some View {
        let state = viewModel.effectiveHotkeyStates[action] ?? .disabled
        let combo = settings.hotkey(for: action)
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

        return VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(action.localizedTitle)
                            .font(.system(size: 13, weight: .medium))
                        statusPill(for: state)
                    }
                    Text(action.localizedDescription)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                ShortcutRecorderView(
                    combo: combo,
                    isRecording: isRecordingBinding,
                    onComboChanged: { newCombo in
                        viewModel.updateHotkey(newCombo, for: action)
                    }
                )
                .frame(width: 118, height: 28)

                Button(viewModel.recordingAction == action ? "取消" : "重新绑定") {
                    viewModel.recordingAction = (viewModel.recordingAction == action) ? nil : action
                }
                .controlSize(.small)
                .frame(width: 72)
            }

            if case .conflict(let reason) = state {
                HStack(spacing: 4) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                    Text("冲突：\(reason)")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
                .padding(.leading, 2)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    @ViewBuilder
    private func statusPill(for state: HotkeyRegistrationState) -> some View {
        switch state {
        case .registered:
            Text("已就绪")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.green)
                .padding(.horizontal, 6)
                .padding(.vertical, 1.5)
                .background(Capsule().fill(Color.green.opacity(0.14)))
        case .conflict:
            Text("冲突")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.orange)
                .padding(.horizontal, 6)
                .padding(.vertical, 1.5)
                .background(Capsule().fill(Color.orange.opacity(0.16)))
        case .disabled:
            Text("未绑定")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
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
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                // History & Privacy toggles
                VStack(spacing: 12) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("最大历史条数")
                                .font(.system(size: 13, weight: .medium))
                            Text("已固定条目不受上限影响，超出部分按时间自动清理")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Slider(
                            value: Binding(
                                get: { Double(min(1000, max(50, settings.maxHistoryItems))) },
                                set: { settings.maxHistoryItems = Int($0.rounded() / 10) * 10 }
                            ),
                            in: 50...1000,
                            step: 10
                        )
                        .frame(width: 140)
                        Stepper(
                            "\(settings.maxHistoryItems) 条",
                            value: Binding(
                                get: { settings.maxHistoryItems },
                                set: { settings.maxHistoryItems = min(1000, max(50, $0)) }
                            ),
                            in: 50...1000,
                            step: 10
                        )
                        .frame(width: 100)
                    }

                    Divider()

                    Toggle(isOn: $settings.filterConcealedPasswords) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("自动过滤密码与敏感剪贴板内容")
                                .font(.system(size: 13, weight: .medium))
                            Text("忽略 ConcealedType / TransientType / AutoGeneratedType 等临时隐私数据")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    Divider()

                    Toggle(isOn: $settings.autoOCRClipboardImages) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("截图与图片自动 OCR 索引")
                                .font(.system(size: 13, weight: .medium))
                            Text("后台按需提取文字写入本地索引，支持在剪贴板搜索图片内文字")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(14)
                .background(cardBackground)
                .overlay(cardBorder)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                // Ignore lists
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("忽略的应用 Bundle ID")
                            .font(.system(size: 12.5, weight: .semibold))
                        HStack(spacing: 6) {
                            TextField("例如 com.agilebits.onepassword7", text: $viewModel.newIgnoredBundleID)
                                .textFieldStyle(.roundedBorder)
                                .controlSize(.small)
                                .onSubmit { viewModel.addIgnoredBundleID() }
                            Button("添加") {
                                viewModel.addIgnoredBundleID()
                            }
                            .controlSize(.small)
                        }
                        ignoreChipList(
                            items: settings.ignoredBundleIDs,
                            emptyText: "无忽略应用",
                            onRemove: viewModel.removeIgnoredBundleID
                        )
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(cardBackground)
                    .overlay(cardBorder)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("忽略的 Pasteboard 类型")
                                .font(.system(size: 12.5, weight: .semibold))
                            Spacer()
                            Button("+ PixPin 元数据") {
                                viewModel.addIgnoredPasteboardType("com.depthpicture.pixpin.metadata")
                            }
                            .controlSize(.mini)
                        }
                        HStack(spacing: 6) {
                            TextField("例如 com.depthpicture.pixpin.metadata", text: $viewModel.newIgnoredPasteboardType)
                                .textFieldStyle(.roundedBorder)
                                .controlSize(.small)
                                .onSubmit { viewModel.addIgnoredPasteboardType() }
                            Button("添加") {
                                viewModel.addIgnoredPasteboardType()
                            }
                            .controlSize(.small)
                        }
                        ignoreChipList(
                            items: settings.ignoredPasteboardTypes,
                            emptyText: "可一键添加 PixPin 元数据过滤以防止共存重复记录",
                            onRemove: viewModel.removeIgnoredPasteboardType
                        )
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(cardBackground)
                    .overlay(cardBorder)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }

                // Storage card
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("本地存储占用：\(viewModel.formattedBytes(viewModel.diskUsageBytes))")
                            .font(.system(size: 13, weight: .semibold))
                        Text("~/Library/Application Support/ClipPin")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("刷新") {
                        viewModel.refreshDiskUsage()
                    }
                    .controlSize(.small)
                    Button("清空未固定历史", role: .destructive) {
                        viewModel.showClearConfirmation = true
                    }
                    .controlSize(.small)
                }
                .padding(14)
                .background(cardBackground)
                .overlay(cardBorder)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .padding(10)
        }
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

    @ViewBuilder
    private func ignoreChipList(items: [String], emptyText: String, onRemove: @escaping (String) -> Void) -> some View {
        if items.isEmpty {
            Text(emptyText)
                .font(.caption)
                .foregroundStyle(.tertiary)
                .frame(maxWidth: .infinity, minHeight: 82, alignment: .topLeading)
                .padding(.top, 4)
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(items, id: \.self) { item in
                        HStack {
                            Text(item)
                                .font(.system(size: 11, design: .monospaced))
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer()
                            Button {
                                onRemove(item)
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.secondary)
                                    .font(.system(size: 11))
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(RoundedRectangle(cornerRadius: 5).fill(Color.secondary.opacity(0.08)))
                    }
                }
            }
            .frame(height: 86)
        }
    }
}

// MARK: - Tab 3: General & Capture

private struct GeneralCaptureSettingsTab: View {
    @ObservedObject var viewModel: SettingsViewModel
    @ObservedObject var settings: AppSettings

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                // Capture settings
                VStack(spacing: 12) {
                    Toggle(isOn: $settings.autoSaveScreenshots) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("截图复制到剪贴板时同时保存 PNG 文件")
                                .font(.system(size: 13, weight: .medium))
                            Text("按 ClipPin_yyyy-MM-dd_HH-mm-ss.png 命名并保留 Retina 144 DPI 信息")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    HStack(spacing: 8) {
                        Text("保存目录：")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(settings.autoSaveDirectoryPath)
                            .font(.system(size: 11.5, design: .monospaced))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                        Button("选择目录…") {
                            viewModel.chooseAutoSaveDirectory()
                        }
                        .controlSize(.small)
                    }

                    Divider()

                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("取色器默认颜色格式")
                                .font(.system(size: 13, weight: .medium))
                            Text("截图时按 Shift 可实时切换 HEX 与 RGB")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Picker("", selection: $settings.colorFormatIsRGB) {
                            Text("HEX (#RRGGBB)").tag(false)
                            Text("RGB (r,g,b)").tag(true)
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 220)
                    }

                    Divider()

                    VStack(alignment: .leading, spacing: 4) {
                        Toggle(isOn: Binding(
                            get: { viewModel.launchAtLoginEnabled },
                            set: { viewModel.setLaunchAtLogin($0) }
                        )) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("登录 macOS 时自动启动 ClipPin")
                                    .font(.system(size: 13, weight: .medium))
                                Text("通过系统 SMAppService 注册，常驻菜单栏无 Dock 图标")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        if let error = viewModel.launchAtLoginError {
                            Text(error)
                                .font(.caption)
                                .foregroundStyle(.orange)
                        }
                    }
                }
                .padding(14)
                .background(cardBackground)
                .overlay(cardBorder)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                // Permissions card
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("系统权限状态")
                            .font(.system(size: 13, weight: .semibold))
                        Spacer()
                        Button("刷新状态") {
                            viewModel.refreshPermissions()
                        }
                        .controlSize(.small)
                    }

                    permissionRow(
                        icon: "rectangle.dashed.badge.record",
                        title: "屏幕录制",
                        detail: "用于区域截图、窗口吸附、取色器与滚动长截图",
                        granted: viewModel.screenRecordingGranted,
                        action: viewModel.openScreenRecordingSettings
                    )

                    Divider()

                    permissionRow(
                        icon: "accessibility",
                        title: "辅助功能",
                        detail: "用于从剪贴板面板回车后自动发送 ⌘V 粘贴到原应用",
                        granted: viewModel.accessibilityGranted,
                        action: viewModel.openAccessibilitySettings
                    )
                }
                .padding(14)
                .background(cardBackground)
                .overlay(cardBorder)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                // About footer
                HStack(spacing: 12) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .frame(width: 36, height: 36)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text("ClipPin")
                                .font(.system(size: 13, weight: .semibold))
                            Text("v1.0.0 (1)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Text("纯原生 Swift / AppKit / Vision 打造 · 零遥测 · 零第三方重型依赖")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .padding(12)
                .background(cardBackground)
                .overlay(cardBorder)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .padding(10)
        }
    }

    private func permissionRow(
        icon: String,
        title: String,
        detail: String,
        granted: Bool,
        action: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 16))
                .foregroundStyle(granted ? .green : .orange)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(title)
                        .font(.system(size: 13, weight: .medium))
                    Text(granted ? "已授权" : "未授权")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(granted ? .green : .orange)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(Capsule().fill((granted ? Color.green : Color.orange).opacity(0.14)))
                }
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("前往设置") {
                action()
            }
            .controlSize(.small)
        }
    }
}

// MARK: - Shared Card Styling

private var cardBackground: some View {
    RoundedRectangle(cornerRadius: 12, style: .continuous)
        .fill(Color(nsColor: .controlBackgroundColor).opacity(0.85))
}

private var cardBorder: some View {
    RoundedRectangle(cornerRadius: 12, style: .continuous)
        .stroke(Color(nsColor: .separatorColor).opacity(0.5), lineWidth: 0.75)
}
