import AppKit
import Testing
@testable import ClipPinCore

@MainActor
@Suite(.serialized)
struct OCRResultsViewControllerTests {
    private func descendants<T: NSView>(_ view: NSView, of type: T.Type) -> [T] {
        view.subviews.flatMap { child in
            [child as? T].compactMap { $0 } + descendants(child, of: type)
        }
    }

    @Test func copyingAndTogglingHighlightsKeepsResultsAvailable() throws {
        _ = NSApplication.shared
        let text = "图中文字 👋\n第二行"
        let block = RecognizedTextBlock(text: text, normalizedRect: .zero)
        var copied: [String] = []
        var highlights: [Bool] = []
        var closed = 0
        let controller = OCRResultsViewController(
            result: OCRAnalysisResult(blocks: [block], fullText: text),
            onCopyText: { copied.append($0) }, onOpenURL: { _ in },
            onSetHighlights: { highlights.append($0) }, onClose: { closed += 1 }
        )
        let root = controller.view
        let buttons = descendants(root, of: NSButton.self)
        let textView = try #require(descendants(root, of: NSTextView.self).first)
        #expect(textView.isSelectable && !textView.isEditable)
        #expect(root.frame.height < 140)
        let toggle = try #require(buttons.first { $0.title == "隐藏高亮" })
        toggle.performClick(nil)
        #expect(toggle.title == "显示高亮")
        toggle.performClick(nil)
        #expect(highlights == [false, true])
        #expect(closed == 0)

        textView.setSelectedRange((text as NSString).range(of: "👋"))
        textView.copy(nil)
        textView.cancelOperation(nil)
        #expect(textView.selectedRange().length == 0)
        #expect(closed == 0)
        textView.copy(nil)
        let copy = try #require(buttons.first { $0.title == "复制全文" })
        copy.performClick(nil)
        #expect(copied == ["👋", text, text])
        textView.cancelOperation(nil)
        #expect(closed == 1)
    }

    @Test func codesOnlyOpenWebLinksAndCanAllBeCopied() throws {
        _ = NSApplication.shared
        let payloads = ["ITEM_42", "https://example.org/a", "file:///tmp/a", "mailto:demo@example.org"]
        var copied: [String] = []
        var opened: [URL] = []
        let controller = OCRResultsViewController(
            result: OCRAnalysisResult(qrPayloads: payloads),
            onCopyText: { copied.append($0) }, onOpenURL: { opened.append($0) }, onClose: {}
        )
        let buttons = descendants(controller.view, of: NSButton.self)
        #expect(!buttons.contains { $0.title == "隐藏高亮" || $0.title == "复制全文" })
        controller.copyPrimary()
        for button in buttons where button.toolTip == "复制二维码内容" { button.performClick(nil) }
        #expect(copied == [payloads[0]] + payloads)
        for button in buttons where button.toolTip == "在浏览器中打开链接" { button.performClick(nil) }
        #expect(opened.map(\.absoluteString) == [payloads[1]])
    }

    @Test func mixedResultsScrollWithoutPushingActionsOffscreen() throws {
        _ = NSApplication.shared
        let text = String(repeating: "长文识别测试，换行并保留空格。 \n", count: 150)
        let codes = (0..<12).map { "code-\($0)" }
        var copied = ""
        let controller = OCRResultsViewController(
            result: OCRAnalysisResult(qrPayloads: codes, fullText: text),
            width: 460, onCopyText: { copied = $0 }, onOpenURL: { _ in }, onClose: {}
        )
        let root = controller.view
        let scrolls = root.subviews.compactMap { $0 as? NSScrollView }
        #expect(root.frame.height <= 360)
        #expect(scrolls.count == 2)
        for scroll in scrolls {
            let document = try #require(scroll.documentView)
            #expect(document.frame.height > scroll.bounds.height)
            #expect(scroll.hasVerticalScroller)
            #expect(root.bounds.contains(scroll.frame))
        }
        for button in root.subviews.compactMap({ $0 as? NSButton }) {
            #expect(root.bounds.contains(button.frame))
        }
        controller.copyPrimary()
        #expect(copied == text.trimmingCharacters(in: .newlines))
    }

    @Test func emptyResultsHaveOnlyACloseButton() throws {
        _ = NSApplication.shared
        var closed = false
        let controller = OCRResultsViewController(
            result: OCRAnalysisResult(fullText: " \n"),
            onCopyText: { _ in Issue.record("Empty result copied") }, onOpenURL: { _ in },
            onClose: { closed = true }
        )
        let buttons = descendants(controller.view, of: NSButton.self)
        #expect(buttons.count == 1)
        controller.copyPrimary()
        buttons.first?.performClick(nil)
        #expect(closed)
    }
}
