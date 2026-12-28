import AppKit
import ClipPinCore

enum HotkeyPresentation {
    static func previewStates(for settings: AppSettings = .shared) -> [HotkeyAction: HotkeyRegistrationState] {
        let runningBundleIDs = Set(
            NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier)
        )
        var result: [HotkeyAction: HotkeyRegistrationState] = [:]
        for action in HotkeyAction.allCases {
            let combo = settings.hotkey(for: action)
            if combo.isDisabled {
                result[action] = .disabled
            } else if let conflict = HotkeyManager.detectRunningAppConflict(
                for: combo,
                runningBundleIDs: runningBundleIDs
            ) {
                result[action] = .conflict(reason: conflict)
            } else {
                result[action] = .registered
            }
        }
        return result
    }

    static func statusSummary(for state: HotkeyRegistrationState) -> String {
        switch state {
        case .registered:
            return "registered"
        case .conflict(let reason):
            return "conflict: \(reason)"
        case .disabled:
            return "disabled"
        }
    }
}

extension HotkeyAction {
    var localizedDescription: String {
        switch self {
        case .screenshotEdit:
            return "选取区域或窗口后添加标注"
        case .screenshotCopy:
            return "直接将所选区域或窗口复制到剪贴板"
        case .pinFromClipboard:
            return "将刚复制的图片或文字置于其他窗口上方"
        case .toggleClipboard:
            return "搜索和粘贴之前复制的内容"
        case .toggleAllPins:
            return "暂时隐藏贴图，再按一次恢复"
        }
    }
}

extension LocalShortcutScope {
    var title: String {
        switch self {
        case .clipboard: return "剪贴板面板"
        case .capture: return "截图与标注"
        case .pin: return "桌面悬浮贴图"
        }
    }

    var icon: String {
        switch self {
        case .clipboard: return "doc.on.clipboard"
        case .capture: return "viewfinder"
        case .pin: return "pin"
        }
    }
}

enum ShortcutTarget: Hashable {
    case global(HotkeyAction)
    case local(LocalShortcutAction)

    var isGlobal: Bool {
        if case .global = self { return true }
        return false
    }

    func recordingError(for combo: KeyCombo, in settings: AppSettings) -> String? {
        switch self {
        case .local(let action):
            return settings.localShortcutError(combo, for: action)
        case .global(let action):
            if let other = HotkeyAction.allCases.first(where: {
                $0 != action && settings.hotkey(for: $0).hasSameKeys(as: combo)
            }) {
                return "与全局快捷键「\(other.localizedTitle)」冲突。"
            }
            if let other = LocalShortcutAction.allCases.first(where: {
                settings.localShortcut(for: $0).hasSameKeys(as: combo)
            }) {
                return "与「\(other.scope.title)」的「\(other.localizedTitle)」冲突。"
            }
            return nil
        }
    }

    var title: String {
        switch self {
        case .global(let action): return action.localizedTitle
        case .local(let action): return action.localizedTitle
        }
    }

    var icon: String {
        switch self {
        case .global(.screenshotEdit): return "viewfinder"
        case .global(.screenshotCopy): return "camera.on.rectangle"
        case .global(.pinFromClipboard), .local(.clipboardTogglePin): return "pin"
        case .global(.toggleClipboard), .local(.clipboardPaste): return "doc.on.clipboard"
        case .global(.toggleAllPins): return "eye"
        case .local(.clipboardPastePlain): return "text.alignleft"
        case .local(.clipboardSave): return "square.and.arrow.down"
        case .local(.clipboardPinDesktop), .local(.capturePin): return "rectangle.on.rectangle"
        case .local(.captureFullScreen): return "arrow.up.left.and.arrow.down.right"
        case .local(.captureMoveSelection): return "arrow.up.and.down.and.arrow.left.and.right"
        case .local(.duplicateAnnotation): return "plus.square.on.square"
        case .local(.pinOriginalSize): return "1.magnifyingglass"
        case .local(.pinRotate): return "rotate.right"
        case .local(.pinAnnotate): return "pencil.tip"
        case .local(.pinDragExport): return "square.and.arrow.up"
        }
    }

    var detail: String {
        switch self {
        case .global(let action): return action.localizedDescription
        case .local(.clipboardPaste): return "将选中的记录粘贴到上一个应用"
        case .local(.clipboardPastePlain): return "去除文本格式，或粘贴从图片识别出的文字"
        case .local(.clipboardSave): return "将选中的记录保存为文件"
        case .local(.clipboardPinDesktop): return "将选中的记录贴到桌面"
        case .local(.clipboardTogglePin): return "将记录固定到列表顶部，或取消固定"
        case .local(.captureFullScreen): return "选中当前显示器的整个画面"
        case .local(.captureMoveSelection): return "按住快捷键并拖动，保持选区大小不变"
        case .local(.duplicateAnnotation): return "在截图或贴图中创建所选标注的副本"
        case .local(.capturePin): return "将选区和标注一起贴到桌面"
        case .local(.pinOriginalSize): return "将贴图缩放比例恢复为 100%"
        case .local(.pinRotate): return "将图片顺时针旋转 90°"
        case .local(.pinAnnotate): return "在图片贴图上开始或结束标注"
        case .local(.pinDragExport): return "按住修饰键拖出贴图，录制时按下并松开修饰键"
        }
    }
}
