import AppKit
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
