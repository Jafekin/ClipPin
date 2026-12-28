import AppKit
import Carbon.HIToolbox
import ClipPinCore
import Testing
@testable import ClipPinClipboard

@MainActor
@Suite(.serialized)
struct ClipboardControlsTests {
    @Test func filtersMatchKeyboardOrderAndDispatchSelection() {
        _ = NSApplication.shared
        let bar = ClipboardFilterBarView()
        var selections: [ClipboardFilterCategory] = []
        bar.onSelectCategory = { selections.append($0) }
        #expect(bar.selectedCategory == .all)
        for category in ClipboardFilterCategory.allCases {
            let segment = category.shortcutIndex - 1
            #expect(bar.label(forSegment: segment) == category.title)
            bar.selectedSegment = segment
            #expect(bar.sendAction(bar.action, to: bar.target))
        }
        #expect(selections == [.all, .text, .image, .file, .pinned])
        bar.selectedCategory = .text
        #expect(bar.selectedSegment == 1)
        #expect(selections.count == 5)
    }

    @Test func panelKeysFollowBindingsIncludingKeypadReturn() throws {
        let suite = "ClipPinPanel.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(userDefaults: defaults)
        func action(_ code: Int, _ flags: NSEvent.ModifierFlags = []) throws -> LocalShortcutAction? {
            let event = try #require(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "",
                isARepeat: false, keyCode: UInt16(code)
            ))
            return ClipboardPanelController.shortcutAction(for: event, settings: settings)
        }
        #expect(try action(kVK_Return) == .clipboardPaste)
        #expect(try action(kVK_ANSI_KeypadEnter, [.numericPad, .option]) == .clipboardPastePlain)
        #expect(try action(kVK_Return, .command) == nil)
        #expect(try action(kVK_ANSI_D, .option) == .clipboardPinDesktop)
        #expect(try action(kVK_ANSI_P, .option) == .clipboardTogglePin)
        #expect(try action(kVK_ANSI_S, .command) == .clipboardSave)
        settings.setLocalShortcut(.disabled(), for: .clipboardSave)
        settings.setLocalShortcut(KeyCombo(keyCode: UInt32(kVK_ANSI_K), carbonModifiers: UInt32(cmdKey)), for: .clipboardPaste)
        #expect(try action(kVK_ANSI_S, .command) == nil)
        #expect(try action(kVK_Return) == nil)
        #expect(try action(kVK_ANSI_KeypadEnter) == nil)
        #expect(try action(kVK_ANSI_K, [.command, .capsLock]) == .clipboardPaste)
        #expect(try action(kVK_ANSI_K, [.command, .option]) == nil)
    }

    @Test func actionsReflectAvailableContent() {
        _ = NSApplication.shared
        let footer = ClipboardFooterBarView()
        footer.updateCount(displayed: 0, totalBeforeFilter: 2, isFiltered: true)
        #expect(footer.moreButton.isHidden)
        #expect(!footer.moreButton.isEnabled)
        footer.updateCount(displayed: 2, totalBeforeFilter: 2, isFiltered: false)
        #expect(!footer.moreButton.isHidden)
        #expect(footer.moreButton.isEnabled)

        let action = ClipboardActionButton()
        var calls = 0
        action.configure(symbolName: "doc.on.doc", title: "复制 JSON", tooltip: "复制 JSON")
        action.onClick = { calls += 1 }
        action.performClick(nil)
        #expect(calls == 1)
        #expect(action.accessibilityLabel() == "复制 JSON")
    }
}
