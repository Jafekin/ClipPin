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
