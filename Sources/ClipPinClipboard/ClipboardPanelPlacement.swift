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

    func openingFrame(near mouse: CGPoint?) -> CGRect {
        guard let mouse else {
            return frame(topLeft: CGPoint(
                x: visibleFrame.midX - size.width / 2,
                y: visibleFrame.minY + visibleFrame.height * 0.82
            ))
        }

        // Prefer the lower right. Flip each axis independently if the opposite side fits.
        let gap: CGFloat = 12
        var x = mouse.x + gap
        var top = mouse.y - gap
        let left = mouse.x - gap - size.width
        let above = mouse.y + gap + size.height
        if x + size.width > safeFrame.maxX && left >= safeFrame.minX { x = left }
        if top - size.height < safeFrame.minY && above <= safeFrame.maxY { top = above }
        return frame(topLeft: CGPoint(x: x, y: top))
    }

    func frame(topLeft: CGPoint) -> CGRect {
        let x = min(max(topLeft.x.rounded(), safeFrame.minX), safeFrame.maxX - size.width)
        let y = min(max((topLeft.y - size.height).rounded(), safeFrame.minY), safeFrame.maxY - size.height)
        return CGRect(origin: CGPoint(x: x, y: y), size: size)
    }
}
