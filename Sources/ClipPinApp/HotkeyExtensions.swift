import AppKit
import Carbon.HIToolbox
import ClipPinCore

extension KeyCombo {
    var nsEventModifierFlags: NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if (carbonModifiers & UInt32(controlKey)) != 0 { flags.insert(.control) }
        if (carbonModifiers & UInt32(optionKey)) != 0 { flags.insert(.option) }
        if (carbonModifiers & UInt32(shiftKey)) != 0 { flags.insert(.shift) }
        if (carbonModifiers & UInt32(cmdKey)) != 0 { flags.insert(.command) }
        return flags
    }

    var menuKeyEquivalent: String {
        switch Int(keyCode) {
        case kVK_ANSI_A: return "a"
        case kVK_ANSI_B: return "b"
        case kVK_ANSI_C: return "c"
        case kVK_ANSI_D: return "d"
        case kVK_ANSI_E: return "e"
        case kVK_ANSI_F: return "f"
        case kVK_ANSI_G: return "g"
        case kVK_ANSI_H: return "h"
        case kVK_ANSI_I: return "i"
        case kVK_ANSI_J: return "j"
        case kVK_ANSI_K: return "k"
        case kVK_ANSI_L: return "l"
        case kVK_ANSI_M: return "m"
        case kVK_ANSI_N: return "n"
        case kVK_ANSI_O: return "o"
        case kVK_ANSI_P: return "p"
        case kVK_ANSI_Q: return "q"
        case kVK_ANSI_R: return "r"
        case kVK_ANSI_S: return "s"
        case kVK_ANSI_T: return "t"
        case kVK_ANSI_U: return "u"
        case kVK_ANSI_V: return "v"
        case kVK_ANSI_W: return "w"
        case kVK_ANSI_X: return "x"
        case kVK_ANSI_Y: return "y"
        case kVK_ANSI_Z: return "z"
        case kVK_ANSI_0: return "0"
        case kVK_ANSI_1: return "1"
        case kVK_ANSI_2: return "2"
        case kVK_ANSI_3: return "3"
        case kVK_ANSI_4: return "4"
        case kVK_ANSI_5: return "5"
        case kVK_ANSI_6: return "6"
        case kVK_ANSI_7: return "7"
        case kVK_ANSI_8: return "8"
        case kVK_ANSI_9: return "9"
        case kVK_ANSI_Minus: return "-"
        case kVK_ANSI_Equal: return "="
        case kVK_ANSI_LeftBracket: return "["
        case kVK_ANSI_RightBracket: return "]"
        case kVK_ANSI_Backslash: return "\\"
        case kVK_ANSI_Semicolon: return ";"
        case kVK_ANSI_Quote: return "'"
        case kVK_ANSI_Comma: return ","
        case kVK_ANSI_Period: return "."
        case kVK_ANSI_Slash: return "/"
        case kVK_ANSI_Grave: return "`"
        case kVK_Space: return " "
        case kVK_Return: return "\r"
        case kVK_Tab: return "\t"
        case kVK_Delete: return "\u{08}"
        case kVK_ForwardDelete: return String(UnicodeScalar(NSDeleteFunctionKey)!)
        case kVK_Escape: return "\u{1B}"
        case kVK_LeftArrow: return String(UnicodeScalar(NSLeftArrowFunctionKey)!)
        case kVK_RightArrow: return String(UnicodeScalar(NSRightArrowFunctionKey)!)
        case kVK_UpArrow: return String(UnicodeScalar(NSUpArrowFunctionKey)!)
        case kVK_DownArrow: return String(UnicodeScalar(NSDownArrowFunctionKey)!)
        case kVK_F1: return String(UnicodeScalar(NSF1FunctionKey)!)
        case kVK_F2: return String(UnicodeScalar(NSF2FunctionKey)!)
        case kVK_F3: return String(UnicodeScalar(NSF3FunctionKey)!)
        case kVK_F4: return String(UnicodeScalar(NSF4FunctionKey)!)
        case kVK_F5: return String(UnicodeScalar(NSF5FunctionKey)!)
        case kVK_F6: return String(UnicodeScalar(NSF6FunctionKey)!)
        case kVK_F7: return String(UnicodeScalar(NSF7FunctionKey)!)
        case kVK_F8: return String(UnicodeScalar(NSF8FunctionKey)!)
        case kVK_F9: return String(UnicodeScalar(NSF9FunctionKey)!)
        case kVK_F10: return String(UnicodeScalar(NSF10FunctionKey)!)
        case kVK_F11: return String(UnicodeScalar(NSF11FunctionKey)!)
        case kVK_F12: return String(UnicodeScalar(NSF12FunctionKey)!)
        default: return ""
        }
    }

    var isDisabled: Bool {
        keyCode == UInt32.max
    }

    static func disabled() -> KeyCombo {
        KeyCombo(keyCode: UInt32.max, carbonModifiers: 0, displayString: "未设置")
    }

    static func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var result: UInt32 = 0
        if flags.contains(.control) { result |= UInt32(controlKey) }
        if flags.contains(.option) { result |= UInt32(optionKey) }
        if flags.contains(.shift) { result |= UInt32(shiftKey) }
        if flags.contains(.command) { result |= UInt32(cmdKey) }
        return result
    }

    static func isFunctionKey(_ keyCode: UInt32) -> Bool {
        let fnCodes: Set<Int> = [
            kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6,
            kVK_F7, kVK_F8, kVK_F9, kVK_F10, kVK_F11, kVK_F12
        ]
        return fnCodes.contains(Int(keyCode))
    }
}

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
            return "冻结屏幕并进入窗口吸附与向量标注"
        case .screenshotCopy:
            return "框选或单击窗口后直接复制 PNG 到剪贴板"
        case .pinFromClipboard:
            return "将当前剪贴板中的图片或文本悬浮贴在桌面"
        case .toggleClipboard:
            return "显示或隐藏双栏剪贴板历史搜索面板"
        case .toggleAllPins:
            return "一键临时隐藏或恢复全部桌面贴图"
        }
    }
}
