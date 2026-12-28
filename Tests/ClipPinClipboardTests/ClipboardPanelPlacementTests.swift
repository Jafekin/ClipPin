import ApplicationServices
import Foundation
import Testing
@testable import ClipPinClipboard

struct ClipboardPanelPlacementTests {
    private let visible = CGRect(x: -1600, y: 75, width: 1600, height: 1000)
    private let collapsed = CGSize(width: 440, height: 300)

    @Test func defaultPlacementPreservesUpperCenter() {
        let placement = ClipboardPanelPlacement(size: collapsed, visibleFrame: visible)
        let frame = placement.openingFrame(near: nil)
        #expect(frame.midX == visible.midX)
        #expect(frame.maxY == visible.minY + 820)
    }

    @Test func mousePlacementFlipsAtScreenEdges() {
        let placement = ClipboardPanelPlacement(size: collapsed, visibleFrame: visible)
        let point = CGPoint(x: -1100, y: 830)
        let frame = placement.openingFrame(near: point)
        #expect(frame.minX == point.x + 12)
        #expect(frame.maxY == point.y - 12)
        let edge = CGPoint(x: -30, y: 90)
        let flipped = placement.openingFrame(near: edge)
        #expect(flipped.maxX == edge.x - 12)
        #expect(flipped.minY == edge.y + 12)
    }

    private func resolve(_ field: [String: AnyObject], writable: Bool) -> CGRect? {
        ClipboardCaret.resolve(in: field, valueIsWritable: writable) { _, _ in
            var rect = CGRect(x: 80, y: 300, width: 0, height: 21)
            return AXValueCreate(.cgRect, &rect)
        }
    }

    @Test func acceptsOnlyAnInsertionPointOutsideOfSecureFields() throws {
        var range = CFRange(location: 0, length: 0)
        let caret = try #require(AXValueCreate(.cfRange, &range))
        var field: [String: AnyObject] = [kAXSelectedTextRangeAttribute: caret]
        #expect(resolve(field, writable: true) != nil)
        field[kAXSubroleAttribute] = kAXSecureTextFieldSubrole as NSString
        #expect(resolve(field, writable: true) == nil)
        field = [kAXSelectedTextRangeAttribute: NSNull()]
        #expect(resolve(field, writable: true) == nil)
        for var invalid in [CFRange(location: -1, length: 0), CFRange(location: 4, length: 2)] {
            let value = try #require(AXValueCreate(.cfRange, &invalid))
            field[kAXSelectedTextRangeAttribute] = value
            #expect(resolve(field, writable: true) == nil)
        }
    }

    @Test func distinguishesWebEditorsFromReadOnlyText() throws {
        var range = CFRange(location: 5, length: 0)
        let caret = try #require(AXValueCreate(.cfRange, &range))
        var field: [String: AnyObject] = [kAXSelectedTextRangeAttribute: caret]
        #expect(resolve(field, writable: false) == nil)
        field["AXEditable"] = NSNumber(value: true)
        #expect(resolve(field, writable: false) != nil)
        field[kAXEnabledAttribute] = NSNumber(value: false)
        #expect(resolve(field, writable: true) == nil)
        field = [kAXSelectedTextRangeAttribute: caret, kAXIsEditableAttribute: NSNumber(value: false)]
        #expect(resolve(field, writable: true) == nil)
    }

    @Test func zeroWidthCaretUsesItsDisplayAndThePrimaryScreenOrigin() throws {
        let primary = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let bounds = CGRect(x: -1100, y: -90, width: 0, height: 22)
        let caret = try #require(ClipboardCaret.appKitRect(from: bounds, primaryTop: primary.maxY))
        #expect(caret == CGRect(x: -1100, y: 968, width: 0, height: 22))
        let frame = try #require(ClipboardPanelPlacement.openingFrame(
            nearCaret: caret, size: collapsed, visibleFrames: [primary, visible]
        ))
        #expect(visible.contains(frame))
        #expect(frame.minX == caret.maxX + 12)
        #expect(frame.maxY == caret.minY - 12)
    }

    @Test func caretNearBottomRightClearsTheWholeLine() throws {
        let caret = CGRect(x: -28, y: 91, width: 2, height: 24)
        let frame = try #require(ClipboardPanelPlacement.openingFrame(
            nearCaret: caret, size: collapsed, visibleFrames: [visible]
        ))
        #expect(frame.maxX == caret.minX - 12)
        #expect(frame.minY == caret.maxY + 12)
        #expect(visible.insetBy(dx: 14, dy: 14).contains(frame))
    }

    @Test func widePreviewAvoidsCoveringACentralCaret() throws {
        let size = CGSize(width: 920, height: 588)
        for y in [visible.midY - 30, visible.midY + 30] {
            let caret = CGRect(x: visible.midX, y: y, width: 0, height: 20)
            let frame = try #require(ClipboardPanelPlacement.openingFrame(
                nearCaret: caret, size: size, visibleFrames: [visible]
            ))
            #expect(visible.insetBy(dx: 14, dy: 14).contains(frame))
            #expect(frame.width == size.width)
            #expect(frame.maxY <= caret.minY - 12 || frame.minY >= caret.maxY + 12)
        }
    }

    @Test func missingOrOffscreenCaretAllowsFallbackPlacement() {
        #expect(ClipboardCaret.appKitRect(from: .zero, primaryTop: 900) == nil)
        #expect(ClipboardCaret.appKitRect(from: .null, primaryTop: 900) == nil)
        let offscreen = CGRect(x: 3, y: 44, width: 1, height: 16)
        #expect(ClipboardPanelPlacement.openingFrame(
            nearCaret: offscreen, size: collapsed, visibleFrames: [visible]
        ) == nil)
    }

    @Test func panelStaysInsideVisibleAreaAcrossDisplays() {
        for screen in [visible, CGRect(x: 200, y: -650, width: 800, height: 600)] {
            let safe = screen.insetBy(dx: 14, dy: 14)
            for size in [collapsed, CGSize(width: 920, height: 588)] {
                let placement = ClipboardPanelPlacement(size: size, visibleFrame: screen)
                for x in [screen.minX, screen.midX, screen.maxX] {
                    for y in [screen.minY - 60, screen.midY, screen.maxY + 25] {
                        let frame = placement.openingFrame(near: CGPoint(x: x, y: y))
                        #expect(safe.contains(frame))
                        #expect(frame.width == min(size.width, safe.width))
                        #expect(frame.height == min(size.height, safe.height))
                    }
                }
            }
        }
    }

    @Test func searchAndPreviewUseTheOriginalAnchor() {
        let anchor = CGPoint(x: -560, y: 880)
        let placement = ClipboardPanelPlacement(size: collapsed, visibleFrame: visible)
        let initial = placement.frame(topLeft: anchor)
        let expanded = ClipboardPanelPlacement(size: CGSize(width: 920, height: 588), visibleFrame: visible)
        let preview = expanded.frame(topLeft: anchor)
        #expect(preview.maxY == initial.maxY)
        #expect(preview.maxX == visible.maxX - 14)
        let filtered = ClipboardPanelPlacement(size: CGSize(width: 440, height: 188), visibleFrame: visible)
        #expect(filtered.frame(topLeft: anchor).maxY == initial.maxY)
        #expect(filtered.frame(topLeft: anchor).minX == initial.minX)
    }
}
