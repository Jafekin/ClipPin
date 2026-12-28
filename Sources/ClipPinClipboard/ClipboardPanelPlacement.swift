import Foundation

/// All coordinates are in AppKit's global, bottom-left-origin screen space.
struct ClipboardPanelPlacement {
    private let visibleFrame: CGRect
    private let safeFrame: CGRect
    private let size: CGSize

    init(size: CGSize, visibleFrame: CGRect) {
        self.visibleFrame = visibleFrame
        let safe = visibleFrame.insetBy(dx: 14, dy: 14)
        self.safeFrame = safe
        self.size = CGSize(width: min(size.width, safe.width), height: min(size.height, safe.height))
    }

    static func openingFrame(nearCaret caret: CGRect, size: CGSize, visibleFrames: [CGRect]) -> CGRect? {
        let center = CGPoint(x: caret.midX, y: caret.midY)
        guard let visible = visibleFrames.first(where: { $0.contains(center) }) else { return nil }
        return Self(size: size, visibleFrame: visible).openingFrame(beside: caret)
    }

    func openingFrame(near mouse: CGPoint?) -> CGRect {
        guard let mouse else {
            return frame(topLeft: CGPoint(
                x: visibleFrame.midX - size.width / 2,
                y: visibleFrame.minY + visibleFrame.height * 0.82
            ))
        }

        return openingFrame(beside: CGRect(origin: mouse, size: .zero))
    }

    private func openingFrame(beside anchor: CGRect) -> CGRect {
        // Prefer the lower right. Flip each axis independently if the opposite side fits.
        let gap: CGFloat = 12
        var x = anchor.maxX + gap
        var top = anchor.minY - gap
        let left = anchor.minX - gap - size.width
        let above = anchor.maxY + gap + size.height
        if x + size.width > safeFrame.maxX && left >= safeFrame.minX { x = left }
        if top - size.height < safeFrame.minY && above <= safeFrame.maxY { top = above }

        let preferred = frame(topLeft: CGPoint(x: x, y: top))
        guard anchor.height > 0, preferred.contains(CGPoint(x: anchor.midX, y: anchor.midY)) else {
            return preferred
        }

        // A wide preview can straddle the caret even after flipping. Shorten the
        // scrollable area on the roomier side, keeping space for the fixed controls.
        let spaceBelow = floor(anchor.minY - gap - safeFrame.minY)
        let spaceAbove = floor(safeFrame.maxY - anchor.maxY - gap)
        let height = max(spaceBelow, spaceAbove)
        guard height >= 340 else { return preferred }
        let y = spaceBelow >= spaceAbove ? safeFrame.minY : safeFrame.maxY - height
        return CGRect(x: preferred.minX, y: y, width: preferred.width, height: height)
    }

    func frame(topLeft: CGPoint) -> CGRect {
        let x = min(max(topLeft.x.rounded(), safeFrame.minX), safeFrame.maxX - size.width)
        let y = min(max((topLeft.y - size.height).rounded(), safeFrame.minY), safeFrame.maxY - size.height)
        return CGRect(origin: CGPoint(x: x, y: y), size: size)
    }
}
