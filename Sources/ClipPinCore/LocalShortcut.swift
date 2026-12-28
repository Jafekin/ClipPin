import AppKit
import Carbon.HIToolbox

public enum LocalShortcutScope: CaseIterable, Sendable {
    case clipboard, capture, pin

    public var actions: [LocalShortcutAction] {
        LocalShortcutAction.allCases.filter { $0.scope == self }
    }
}

/// These bindings are dispatched by the active panel or canvas, never registered with Carbon.
public enum LocalShortcutAction: String, CaseIterable, Sendable {
    case clipboardPaste, clipboardPastePlain, clipboardSave, clipboardPinDesktop, clipboardTogglePin
    case captureFullScreen, captureMoveSelection, duplicateAnnotation, capturePin
    case pinOriginalSize, pinRotate, pinAnnotate, pinDragExport

    public var scope: LocalShortcutScope {
        switch self {
        case .clipboardPaste, .clipboardPastePlain, .clipboardSave, .clipboardPinDesktop, .clipboardTogglePin:
            return .clipboard
        case .captureFullScreen, .captureMoveSelection, .duplicateAnnotation, .capturePin:
            return .capture
        case .pinOriginalSize, .pinRotate, .pinAnnotate, .pinDragExport:
            return .pin
        }
    }

    public var localizedTitle: String {
        switch self {
        case .clipboardPaste: return "粘贴"
        case .clipboardPastePlain: return "粘贴纯文本"
        case .clipboardSave: return "另存为"
        case .clipboardPinDesktop, .capturePin: return "贴图"
        case .clipboardTogglePin: return "固定"
        case .captureFullScreen: return "全屏"
        case .captureMoveSelection: return "移动选区"
        case .duplicateAnnotation: return "复制标注"
        case .pinOriginalSize: return "原始大小"
        case .pinRotate: return "旋转"
        case .pinAnnotate: return "标注"
        case .pinDragExport: return "拖动导出"
        }
    }

    public var defaultCombo: KeyCombo {
        func key(_ code: Int, _ flags: NSEvent.ModifierFlags = .command) -> KeyCombo {
            KeyCombo(keyCode: UInt32(code), carbonModifiers: KeyCombo.carbonModifiers(from: flags))
        }
        switch self {
        case .clipboardPaste: return key(kVK_Return, [])
        case .clipboardPastePlain: return key(kVK_Return, .option)
        case .clipboardSave: return key(kVK_ANSI_S)
        case .clipboardPinDesktop: return key(kVK_ANSI_D, .option)
        case .clipboardTogglePin: return key(kVK_ANSI_P, .option)
        case .captureFullScreen: return key(kVK_ANSI_A)
        case .captureMoveSelection: return key(kVK_Space, [])
        case .duplicateAnnotation: return key(kVK_ANSI_D)
        case .capturePin: return key(kVK_ANSI_T)
        case .pinOriginalSize: return key(kVK_ANSI_0)
        case .pinRotate: return key(kVK_ANSI_R)
        case .pinAnnotate: return key(kVK_ANSI_E)
        case .pinDragExport: return .modifiersOnly(.command)
        }
    }

    // The annotation canvas is shared by screenshot editing and existing image pins.
    func overlaps(_ other: LocalShortcutAction) -> Bool {
        scope == other.scope || (self == .duplicateAnnotation && other.scope == .pin)
            || (other == .duplicateAnnotation && scope == .pin)
    }

    func validationError(for combo: KeyCombo) -> String? {
        if combo.isDisabled { return nil }
        let flags = combo.nsEventModifierFlags
        if self == .pinDragExport {
            guard combo.isModifiersOnly, !flags.isEmpty, flags != .control else {
                return "请使用 ⌘、⌥、⇧ 或组合修饰键，单独按 ⌃ 会打开右键菜单。"
            }
            return nil
        }
        let code = Int(KeyCombo.canonicalKeyCode(combo.keyCode))
        guard !combo.isModifiersOnly, !combo.menuKeyEquivalent.isEmpty else { return "暂不支持此按键。" }
        if code == kVK_Escape { return "Esc 用于退出，请换一个按键。" }
        let typing = flags.isSubset(of: .shift) && !KeyCombo.isFunctionKey(combo.keyCode)
        let arrows = [kVK_LeftArrow, kVK_RightArrow, kVK_UpArrow, kVK_DownArrow]
        let reserved = "该组合已有固定操作，请换一个快捷键。"
        if flags == .command && [kVK_ANSI_Q, kVK_ANSI_H, kVK_ANSI_Comma, kVK_ANSI_W, kVK_ANSI_M].contains(code) {
            return reserved
        }
        if scope == .clipboard {
            if typing && code != kVK_Return {
                return "为保留搜索输入，请加上 ⌘、⌥ 或 ⌃，或使用回车、F1–F12。"
            }
            let digits = [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5,
                          kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9]
            if flags == [.command, .shift] && digits.contains(code) { return reserved }
            if (flags == .command || flags == .control) && digits.prefix(5).contains(code) { return reserved }
            if flags == .command && [kVK_ANSI_Backslash, kVK_ANSI_F, kVK_ANSI_C,
                                     kVK_Return, kVK_UpArrow, kVK_DownArrow, kVK_ANSI_X,
                                     kVK_ANSI_A, kVK_ANSI_Z].contains(code) { return reserved }
            if flags == .control && [kVK_ANSI_N, kVK_ANSI_P].contains(code) { return reserved }
            if flags == [.command, .option] && code == kVK_ANSI_C { return reserved }
            if (flags == .command || flags == .option) && [kVK_Delete, kVK_ForwardDelete].contains(code) { return reserved }
        } else {
            let canvasKeys = ["v", "r", "o", "s", "a", "l", "b", "h", "m", "t", "n", "x", "w", "e", "[", "]"]
            if typing && canvasKeys.contains(combo.menuKeyEquivalent) {
                return "此键用于切换标注工具或调整样式，请添加修饰键。"
            }
            if typing && (arrows.contains(code) || [kVK_Tab, kVK_Delete, kVK_ForwardDelete].contains(code)) { return reserved }
            if flags == .command && [kVK_ANSI_C, kVK_ANSI_S].contains(code) { return reserved }
            if flags.contains(.command) && code == kVK_ANSI_Z { return reserved }
            if (flags == .command || flags == [.command, .option]) &&
                [kVK_ANSI_LeftBracket, kVK_ANSI_RightBracket].contains(code) { return reserved }
            if scope == .capture && self != .captureMoveSelection && flags.isEmpty && code == kVK_Space {
                return "空格用于确认窗口或移动选区。"
            }
            if scope == .capture && (code == kVK_Return || (flags.isEmpty && code == kVK_ANSI_C)) { return reserved }
            if scope == .pin || self == .duplicateAnnotation {
                if flags.isEmpty && code == kVK_Space { return reserved }
                if flags == .command && [kVK_ANSI_L, kVK_ANSI_Equal, kVK_ANSI_Minus].contains(code) { return reserved }
                if flags == [.command, .shift] && [kVK_ANSI_R, kVK_ANSI_Equal].contains(code) { return reserved }
                if flags == [.command, .option] && code == kVK_ANSI_0 { return reserved }
            }
        }
        return nil
    }
}
