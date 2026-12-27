import Carbon.HIToolbox
import Combine
import Foundation

public final class AppSettings: ObservableObject {
    public static let shared = AppSettings()

    private enum Keys {
        static let maxHistoryItems = "ClipPin.maxHistoryItems"
        static let filterConcealedPasswords = "ClipPin.filterConcealedPasswords"
        static let ignoredBundleIDs = "ClipPin.ignoredBundleIDs"
        static let ignoredPasteboardTypes = "ClipPin.ignoredPasteboardTypes"
        static let autoOCRClipboardImages = "ClipPin.autoOCRClipboardImages"
        static let autoSaveScreenshots = "ClipPin.autoSaveScreenshots"
        static let autoSaveDirectoryPath = "ClipPin.autoSaveDirectoryPath"
        static let clipboardPreviewExpanded = "ClipPin.clipboardPreviewExpanded"
        static let clipboardOpensAtMouse = "ClipPin.clipboardOpensAtMouse"
        static let colorFormatIsRGB = "ClipPin.colorFormatIsRGB"
        static let colorMenuBarIcon = "ClipPin.colorMenuBarIcon"
        static func hotkey(_ action: HotkeyAction) -> String {
            "ClipPin.hotkey.\(action.rawValue)"
        }
    }

    public static let defaultIgnoredBundleIDs: [String] = [
        "com.1password.1password",
        "com.agilebits.onepassword7",
        "com.bitwarden.desktop",
        "com.apple.keychainaccess",
        "com.apple.Passwords"
    ]

    private let userDefaults: UserDefaults
    private var hotkeysCache: [HotkeyAction: KeyCombo]

    @Published public var maxHistoryItems: Int {
        didSet {
            let clamped = max(1, min(maxHistoryItems, 5000))
            if maxHistoryItems != clamped {
                maxHistoryItems = clamped
                return
            }
            userDefaults.set(clamped, forKey: Keys.maxHistoryItems)
        }
    }

    @Published public var filterConcealedPasswords: Bool {
        didSet { userDefaults.set(filterConcealedPasswords, forKey: Keys.filterConcealedPasswords) }
    }

    @Published public var ignoredBundleIDs: [String] {
        didSet { userDefaults.set(ignoredBundleIDs, forKey: Keys.ignoredBundleIDs) }
    }

    @Published public var ignoredPasteboardTypes: [String] {
        didSet { userDefaults.set(ignoredPasteboardTypes, forKey: Keys.ignoredPasteboardTypes) }
    }

    @Published public var autoOCRClipboardImages: Bool {
        didSet { userDefaults.set(autoOCRClipboardImages, forKey: Keys.autoOCRClipboardImages) }
    }

    @Published public var autoSaveScreenshots: Bool {
        didSet { userDefaults.set(autoSaveScreenshots, forKey: Keys.autoSaveScreenshots) }
    }

    @Published public var autoSaveDirectoryPath: String {
        didSet { userDefaults.set(autoSaveDirectoryPath, forKey: Keys.autoSaveDirectoryPath) }
    }

    @Published public var clipboardPreviewExpanded: Bool {
        didSet { userDefaults.set(clipboardPreviewExpanded, forKey: Keys.clipboardPreviewExpanded) }
    }

    @Published public var clipboardOpensAtMouse: Bool {
        didSet { userDefaults.set(clipboardOpensAtMouse, forKey: Keys.clipboardOpensAtMouse) }
    }

    @Published public var colorFormatIsRGB: Bool {
        didSet { userDefaults.set(colorFormatIsRGB, forKey: Keys.colorFormatIsRGB) }
    }

    @Published public var appIconStyle: AppIconStyle {
        didSet { userDefaults.set(appIconStyle.rawValue, forKey: AppIconStyle.defaultsKey) }
    }

    @Published public var colorMenuBarIcon: Bool {
        didSet { userDefaults.set(colorMenuBarIcon, forKey: Keys.colorMenuBarIcon) }
    }

    public init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults

        let storedMax = userDefaults.object(forKey: Keys.maxHistoryItems) as? Int
        self.maxHistoryItems = max(1, min(storedMax ?? 200, 5000))

        self.filterConcealedPasswords = (userDefaults.object(forKey: Keys.filterConcealedPasswords) as? Bool) ?? true
        self.ignoredBundleIDs = (userDefaults.stringArray(forKey: Keys.ignoredBundleIDs)) ?? Self.defaultIgnoredBundleIDs
        self.ignoredPasteboardTypes = (userDefaults.stringArray(forKey: Keys.ignoredPasteboardTypes)) ?? []
        self.autoOCRClipboardImages = (userDefaults.object(forKey: Keys.autoOCRClipboardImages) as? Bool) ?? true
        self.autoSaveScreenshots = (userDefaults.object(forKey: Keys.autoSaveScreenshots) as? Bool) ?? false
        self.autoSaveDirectoryPath = userDefaults.string(forKey: Keys.autoSaveDirectoryPath) ?? "~/Pictures/截图"
        self.clipboardPreviewExpanded = (userDefaults.object(forKey: Keys.clipboardPreviewExpanded) as? Bool) ?? false
        self.clipboardOpensAtMouse = userDefaults.bool(forKey: Keys.clipboardOpensAtMouse)
        self.colorFormatIsRGB = (userDefaults.object(forKey: Keys.colorFormatIsRGB) as? Bool) ?? false
        self.appIconStyle = AppIconStyle.preferred(in: userDefaults)
        self.colorMenuBarIcon = userDefaults.bool(forKey: Keys.colorMenuBarIcon)

        var loadedHotkeys: [HotkeyAction: KeyCombo] = [:]
        let decoder = JSONDecoder()
        for action in HotkeyAction.allCases {
            if let data = userDefaults.data(forKey: Keys.hotkey(action)),
               let combo = try? decoder.decode(KeyCombo.self, from: data) {
                loadedHotkeys[action] = combo
            } else {
                loadedHotkeys[action] = Self.defaultHotkey(for: action)
            }
        }
        self.hotkeysCache = loadedHotkeys
    }

    public static func defaultHotkey(for action: HotkeyAction) -> KeyCombo {
        let ctrlShift = UInt32(controlKey | shiftKey)
        let shiftCmd = UInt32(shiftKey | cmdKey)
        switch action {
        case .screenshotEdit:
            return KeyCombo(keyCode: UInt32(kVK_ANSI_A), carbonModifiers: ctrlShift)
        case .screenshotCopy:
            return KeyCombo(keyCode: UInt32(kVK_ANSI_S), carbonModifiers: ctrlShift)
        case .pinFromClipboard:
            return KeyCombo(keyCode: UInt32(kVK_ANSI_D), carbonModifiers: ctrlShift)
        case .toggleClipboard:
            return KeyCombo(keyCode: UInt32(kVK_ANSI_C), carbonModifiers: shiftCmd)
        case .toggleAllPins:
            return KeyCombo(keyCode: UInt32(kVK_ANSI_H), carbonModifiers: ctrlShift)
        }
    }

    public func hotkey(for action: HotkeyAction) -> KeyCombo {
        hotkeysCache[action] ?? Self.defaultHotkey(for: action)
    }

    public func setHotkey(_ combo: KeyCombo, for action: HotkeyAction) {
        hotkeysCache[action] = combo
        if let data = try? JSONEncoder().encode(combo) {
            userDefaults.set(data, forKey: Keys.hotkey(action))
        }
        objectWillChange.send()
    }
}
