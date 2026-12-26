import AppKit
import CoreGraphics
import Foundation

protocol AnnotationCanvasDelegate: AnyObject {
    var baseImage: CGImage { get }
    var dpiScale: CGFloat { get }
    var imagePointSize: CGSize { get }
    var document: AnnotationDocument { get }
    var activeTool: AnnotationToolKind { get }
    var selectedItemID: UUID? { get }
    var editingTextItemID: UUID? { get }
    var autoMosaicBoxes: [AutoMosaicTextBox] { get }
    var autoMosaicRedactedIDs: Set<String> { get }
    var currentStyle: AnnotationToolStyle { get }
    var renderer: AnnotationRenderer { get }

    func canvasDidRequestCommitDocument(_ newDocument: AnnotationDocument)
    func canvasDidSelectItem(_ itemID: UUID?)
    func canvasDidToggleAutoMosaicBox(_ box: AutoMosaicTextBox, forceAdd: Bool)
    func canvasDidBeginUndoGroup()
    func canvasDidUpdateDocumentWithoutUndo(_ newDocument: AnnotationDocument)
    func canvasDidCancelEmptyUndoGroup()
    func canvasDidTriggerUndo()
    func canvasDidTriggerRedo()
    func canvasDidPressEscape()
    func canvasDidStartTextEdit(existingItemID: UUID?, origin: NormalizedPoint, initialText: String, style: AnnotationToolStyle)
    func canvasDidFinishTextEdit(text: String, origin: NormalizedPoint, style: AnnotationToolStyle)
    func canvasDidCancelTextEdit()
    func canvasDidChangePolylineState(isDrawing: Bool)
    func canvasDidRequestRefreshToolbar()
}

final class AnnotationCanvasView: NSView, NSTextViewDelegate {
    weak var delegate: AnnotationCanvasDelegate?

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    // Drag / interaction state
    private enum DragMode {
        case none
        case creating(startNorm: NormalizedPoint)
        case movingItem(itemIndex: Int, originalDoc: AnnotationDocument, startNorm: NormalizedPoint, didMove: Bool)
        case resizingItem(itemIndex: Int, handle: AnnotationHandleKind, originalDoc: AnnotationDocument, didMove: Bool)
        case erasing(didEraseAny: Bool, beganUndo: Bool)
        case sweepingAutoMosaic(visitedIDs: Set<String>)
    }

    private var dragMode: DragMode = .none
    private var previewItem: AnnotationItem?
    private var freehandPoints: [NormalizedPoint] = []
    private var inProgressPolylinePoints: [NormalizedPoint] = []
    private var cursorNormalizedPoint: NormalizedPoint?
    private var hoveredAutoMosaicID: String?
    private var trackingArea: NSTrackingArea?

    // In-place text editor state
    private var textContainerView: NSView?
    private var activeTextView: NSTextView?
    private var editingOriginNorm: NormalizedPoint?
    private var editingStyle: AnnotationToolStyle?
    private var isEditingExistingText = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    // MARK: - External Control

    var isEditingText: Bool {
        activeTextView != nil
    }

    var isDrawingPolyline: Bool {
        !inProgressPolylinePoints.isEmpty
    }

    func finishPolylineIfNeeded() -> Bool {
        guard let delegate else { return false }
        guard !inProgressPolylinePoints.isEmpty else { return false }
        let points = inProgressPolylinePoints
        inProgressPolylinePoints = []
        cursorNormalizedPoint = nil
        delegate.canvasDidChangePolylineState(isDrawing: false)

        if points.count >= 2 {
            var doc = delegate.document
            let style = delegate.currentStyle
            doc.items.append(AnnotationItem(payload: .polyline(
                points: points,
                color: style.color,
                lineWidth: style.lineWidth,
                hasArrowhead: style.polylineHasHead
            )))
            delegate.canvasDidRequestCommitDocument(doc)
        }
        needsDisplay = true
        return true
    }

    func cancelActiveTransientState() {
        if activeTextView != nil {
            commitTextEditor()
        }
        if !inProgressPolylinePoints.isEmpty {
            _ = finishPolylineIfNeeded()
        }
        previewItem = nil
        freehandPoints = []
        dragMode = .none
        needsDisplay = true
    }

    func refreshTextEditorStyle(_ style: AnnotationToolStyle) {
        guard let tv = activeTextView else { return }
        editingStyle = style
        let unitScale = currentUnitScale()
        let scaledSize = max(10.0, CGFloat(style.fontSize) * unitScale)
        let weight: NSFont.Weight = style.isBold ? .bold : .regular
        tv.font = NSFont.systemFont(ofSize: scaledSize, weight: weight)
        tv.textColor = style.color.nsColor
        if let container = textContainerView {
            if style.textPillBackground {
                let lum = 0.299 * style.color.red + 0.587 * style.color.green + 0.114 * style.color.blue
                container.layer?.backgroundColor = (lum > 0.6
                    ? NSColor.black.withAlphaComponent(0.72)
                    : NSColor.white.withAlphaComponent(0.88)).cgColor
            } else {
                container.layer?.backgroundColor = NSColor.clear.cgColor
            }
        }
        resizeTextEditorToFit()
    }

    func commitTextEditor() {
        guard let tv = activeTextView,
              let origin = editingOriginNorm,
              let style = editingStyle,
              let delegate else { return }
        let text = tv.string
        teardownTextEditor()
        delegate.canvasDidFinishTextEdit(text: text, origin: origin, style: style)
        needsDisplay = true
    }

    func abortTextEditor() {
        guard activeTextView != nil else { return }
        teardownTextEditor()
        delegate?.canvasDidCancelTextEdit()
        needsDisplay = true
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let delegate, let ctx = NSGraphicsContext.current?.cgContext else { return }
        let targetSize = bounds.size
        guard targetSize.width > 0 && targetSize.height > 0 else { return }

        let imagePointSize = delegate.imagePointSize
        let unitScale = currentUnitScale()

        var polylinePreviewPoints = inProgressPolylinePoints
        if !inProgressPolylinePoints.isEmpty, let cursorPt = cursorNormalizedPoint {
            polylinePreviewPoints.append(cursorPt)
        }
        let style = delegate.currentStyle
        let polylineStyle: (AnnotationColor, Double, Bool)? = polylinePreviewPoints.isEmpty
            ? nil
            : (style.color, style.lineWidth, style.polylineHasHead)

        delegate.renderer.renderDocument(
            delegate.document,
            baseImage: delegate.baseImage,
            in: ctx,
            targetSize: targetSize,
            imagePointSize: imagePointSize,
            unitScale: unitScale,
            drawBaseImage: true,
            previewItem: previewItem,
            inProgressPolylinePoints: polylinePreviewPoints,
            inProgressPolylineStyle: polylineStyle,
            editingTextItemID: delegate.editingTextItemID
        )

        if delegate.activeTool == .autoMosaic {
            delegate.renderer.drawAutoMosaicOverlay(
                boxes: delegate.autoMosaicBoxes,
                redactedIDs: delegate.autoMosaicRedactedIDs,
                hoveredID: hoveredAutoMosaicID,
                in: ctx,
                targetSize: targetSize
            )
        }

        if let selectedID = delegate.selectedItemID,
           selectedID != delegate.editingTextItemID,
           let item = delegate.document.items.first(where: { $0.id == selectedID }) {
            delegate.renderer.drawSelectionOverlay(
                for: item,
                in: ctx,
                targetSize: targetSize,
                imagePointSize: imagePointSize,
                unitScale: unitScale
            )
        }
    }

    // MARK: - Mouse Events

    override func mouseDown(with event: NSEvent) {
        guard let delegate else { return }
        window?.makeFirstResponder(self)

        let viewPt = convert(event.locationInWindow, from: nil)
        let normPt = NormalizedPoint(cgPoint: viewPt, in: bounds.size).clamped()
        let imgPt = normPt.cgPoint(in: delegate.imagePointSize)

        // Commit any open text editor first when clicking elsewhere on the canvas.
        if activeTextView != nil {
            commitTextEditor()
            return
        }

        // Double-click handling: finish polyline OR re-edit existing text item.
        if event.clickCount >= 2 {
            if delegate.activeTool == .polyline && !inProgressPolylinePoints.isEmpty {
                _ = finishPolylineIfNeeded()
                return
            }
            if let hitIdx = AnnotationGeometry.hitTestItemIndex(
                in: delegate.document.items,
                at: imgPt,
                imagePointSize: delegate.imagePointSize
            ) {
                let item = delegate.document.items[hitIdx]
                if case let .text(origin, text, fontSize, isBold, color, hasPill) = item.payload {
                    var editStyle = delegate.currentStyle
                    editStyle.fontSize = fontSize
                    editStyle.isBold = isBold
                    editStyle.color = color
                    editStyle.textPillBackground = hasPill
                    beginTextEditor(existingItemID: item.id, origin: origin, initialText: text, style: editStyle)
                    return
                }
            }
        }

        switch delegate.activeTool {
        case .select:
            handleSelectMouseDown(imgPt: imgPt, normPt: normPt)
        case .polyline:
            if inProgressPolylinePoints.isEmpty {
                inProgressPolylinePoints = [normPt]
                cursorNormalizedPoint = normPt
                delegate.canvasDidChangePolylineState(isDrawing: true)
            } else {
                inProgressPolylinePoints.append(normPt)
                cursorNormalizedPoint = normPt
            }
            needsDisplay = true
        case .text:
            if let hitIdx = AnnotationGeometry.hitTestItemIndex(
                in: delegate.document.items,
                at: imgPt,
                imagePointSize: delegate.imagePointSize
            ), case let .text(origin, text, fontSize, isBold, color, hasPill) = delegate.document.items[hitIdx].payload {
                var editStyle = delegate.currentStyle
                editStyle.fontSize = fontSize
                editStyle.isBold = isBold
                editStyle.color = color
                editStyle.textPillBackground = hasPill
                beginTextEditor(existingItemID: delegate.document.items[hitIdx].id, origin: origin, initialText: text, style: editStyle)
            } else {
                beginTextEditor(existingItemID: nil, origin: normPt, initialText: "", style: delegate.currentStyle)
            }
        case .watermark:
            var doc = delegate.document
            var wm = doc.watermark ?? AnnotationWatermark()
            wm.isEnabled = true
            wm.text = delegate.currentStyle.watermarkText
            wm.opacity = delegate.currentStyle.watermarkOpacity
            wm.fontSize = delegate.currentStyle.watermarkFontSize
            wm.rotationDegrees = delegate.currentStyle.watermarkRotation
            wm.color = delegate.currentStyle.color
            doc.watermark = wm
            delegate.canvasDidRequestCommitDocument(doc)
            delegate.canvasDidRequestRefreshToolbar()
            needsDisplay = true
        case .serial:
            var doc = delegate.document
            let style = delegate.currentStyle
            let nextNum = max(1, doc.serialNextNumber)
            let newItem = AnnotationItem(payload: .serial(
                center: normPt,
                number: nextNum,
                radiusPoints: style.serialRadius,
                color: style.color,
                isFilled: style.serialFilled
            ))
            doc.items.append(newItem)
            doc.serialNextNumber = nextNum + 1
            delegate.canvasDidRequestCommitDocument(doc)
            delegate.canvasDidSelectItem(newItem.id)
            delegate.canvasDidRequestRefreshToolbar()
            needsDisplay = true
        case .eraser:
            if let hitIdx = AnnotationGeometry.hitTestItemIndex(
                in: delegate.document.items,
                at: imgPt,
                imagePointSize: delegate.imagePointSize
            ) {
                delegate.canvasDidBeginUndoGroup()
                var doc = delegate.document
                doc.items.remove(at: hitIdx)
                delegate.canvasDidUpdateDocumentWithoutUndo(doc)
                delegate.canvasDidSelectItem(nil)
                dragMode = .erasing(didEraseAny: true, beganUndo: true)
                needsDisplay = true
            } else {
                dragMode = .erasing(didEraseAny: false, beganUndo: false)
            }
        case .autoMosaic:
            if let box = hitAutoMosaicBox(at: normPt) {
                delegate.canvasDidBeginUndoGroup()
                delegate.canvasDidToggleAutoMosaicBox(box, forceAdd: false)
                dragMode = .sweepingAutoMosaic(visitedIDs: [box.id])
                needsDisplay = true
            } else {
                delegate.canvasDidBeginUndoGroup()
                dragMode = .sweepingAutoMosaic(visitedIDs: [])
            }
        case .pencil, .marker, .mosaicBrush:
            freehandPoints = [normPt]
            dragMode = .creating(startNorm: normPt)
            updateCreationPreview(from: normPt, to: normPt)
            needsDisplay = true
        case .rectangle, .ellipse, .spotlight, .arrow, .magnifier, .mosaicRect:
            dragMode = .creating(startNorm: normPt)
            updateCreationPreview(from: normPt, to: normPt)
            needsDisplay = true
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let delegate else { return }
        let viewPt = convert(event.locationInWindow, from: nil)
        let normPt = NormalizedPoint(cgPoint: viewPt, in: bounds.size).clamped()
        let imgPt = normPt.cgPoint(in: delegate.imagePointSize)

        switch dragMode {
        case .none:
            return
        case let .movingItem(itemIndex, originalDoc, startNorm, _):
            guard originalDoc.items.indices.contains(itemIndex) else { return }
            let dx = normPt.x - startNorm.x
            let dy = normPt.y - startNorm.y
            let moved = hypot(dx, dy) > 0.0005
            var doc = originalDoc
            doc.items[itemIndex] = AnnotationGeometry.moving(originalDoc.items[itemIndex], by: NormalizedPoint(x: dx, y: dy))
            delegate.canvasDidUpdateDocumentWithoutUndo(doc)
            dragMode = .movingItem(itemIndex: itemIndex, originalDoc: originalDoc, startNorm: startNorm, didMove: moved)
            needsDisplay = true
        case let .resizingItem(itemIndex, handle, originalDoc, _):
            guard originalDoc.items.indices.contains(itemIndex) else { return }
            var doc = originalDoc
            doc.items[itemIndex] = AnnotationGeometry.resizing(
                originalDoc.items[itemIndex],
                handle: handle,
                to: normPt,
                imagePointSize: delegate.imagePointSize
            )
            delegate.canvasDidUpdateDocumentWithoutUndo(doc)
            dragMode = .resizingItem(itemIndex: itemIndex, handle: handle, originalDoc: originalDoc, didMove: true)
            needsDisplay = true
        case let .erasing(didErase, beganUndo):
            if let hitIdx = AnnotationGeometry.hitTestItemIndex(
                in: delegate.document.items,
                at: imgPt,
                imagePointSize: delegate.imagePointSize
            ) {
                var began = beganUndo
                if !began {
                    delegate.canvasDidBeginUndoGroup()
                    began = true
                }
                var doc = delegate.document
                doc.items.remove(at: hitIdx)
                delegate.canvasDidUpdateDocumentWithoutUndo(doc)
                dragMode = .erasing(didEraseAny: true, beganUndo: began)
                needsDisplay = true
            } else {
                dragMode = .erasing(didEraseAny: didErase, beganUndo: beganUndo)
            }
        case var .sweepingAutoMosaic(visited):
            if let box = hitAutoMosaicBox(at: normPt), !visited.contains(box.id) {
                visited.insert(box.id)
                delegate.canvasDidToggleAutoMosaicBox(box, forceAdd: true)
                dragMode = .sweepingAutoMosaic(visitedIDs: visited)
                needsDisplay = true
            }
        case let .creating(startNorm):
            if delegate.activeTool == .pencil || delegate.activeTool == .marker || delegate.activeTool == .mosaicBrush {
                if let last = freehandPoints.last {
                    let dist = hypot(
                        CGFloat(normPt.x - last.x) * delegate.imagePointSize.width,
                        CGFloat(normPt.y - last.y) * delegate.imagePointSize.height
                    )
                    if dist >= 1.8 {
                        freehandPoints.append(normPt)
                    }
                } else {
                    freehandPoints = [normPt]
                }
            }
            updateCreationPreview(from: startNorm, to: normPt)
            needsDisplay = true
        }
    }

    override func mouseUp(with event: NSEvent) {
        guard let delegate else { return }
        let viewPt = convert(event.locationInWindow, from: nil)
        let normPt = NormalizedPoint(cgPoint: viewPt, in: bounds.size).clamped()

        defer {
            dragMode = .none
            previewItem = nil
            freehandPoints = []
            needsDisplay = true
        }

        switch dragMode {
        case .none:
            break
        case let .movingItem(_, _, _, didMove):
            if !didMove { delegate.canvasDidCancelEmptyUndoGroup() }
        case let .resizingItem(_, _, _, didMove):
            if !didMove { delegate.canvasDidCancelEmptyUndoGroup() }
        case let .erasing(didErase, beganUndo):
            if beganUndo && !didErase { delegate.canvasDidCancelEmptyUndoGroup() }
        case let .sweepingAutoMosaic(visited):
            if visited.isEmpty { delegate.canvasDidCancelEmptyUndoGroup() }
        case let .creating(startNorm):
            if let finalItem = makeFinalItem(from: startNorm, to: normPt) {
                var doc = delegate.document
                doc.items.append(finalItem)
                delegate.canvasDidRequestCommitDocument(doc)
                if delegate.activeTool == .magnifier {
                    delegate.canvasDidSelectItem(finalItem.id)
                }
            }
        }
    }

    override func mouseMoved(with event: NSEvent) {
        guard let delegate else { return }
        let viewPt = convert(event.locationInWindow, from: nil)
        let normPt = NormalizedPoint(cgPoint: viewPt, in: bounds.size).clamped()

        if !inProgressPolylinePoints.isEmpty {
            cursorNormalizedPoint = normPt
            needsDisplay = true
        }

        if delegate.activeTool == .autoMosaic {
            let newHover = hitAutoMosaicBox(at: normPt)?.id
            if newHover != hoveredAutoMosaicID {
                hoveredAutoMosaicID = newHover
                needsDisplay = true
            }
        } else if hoveredAutoMosaicID != nil {
            hoveredAutoMosaicID = nil
            needsDisplay = true
        }

        updateCursor(at: normPt)
    }

    override func mouseExited(with event: NSEvent) {
        if hoveredAutoMosaicID != nil {
            hoveredAutoMosaicID = nil
            needsDisplay = true
        }
    }

    // MARK: - Keyboard Events

    override func keyDown(with event: NSEvent) {
        guard let delegate else {
            super.keyDown(with: event)
            return
        }

        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let keyCode = event.keyCode
        let chars = event.charactersIgnoringModifiers?.lowercased() ?? ""

        // Undo / Redo
        if flags.contains(.command) && chars == "z" {
            if flags.contains(.shift) {
                delegate.canvasDidTriggerRedo()
            } else {
                delegate.canvasDidTriggerUndo()
            }
            return
        }

        // Escape
        if keyCode == 53 {
            delegate.canvasDidPressEscape()
            return
        }

        // Return / Enter finishes active polyline
        if (keyCode == 36 || keyCode == 76) && !inProgressPolylinePoints.isEmpty {
            _ = finishPolylineIfNeeded()
            return
        }

        // Delete / Forward Delete removes selected item
        if keyCode == 51 || keyCode == 117 {
            if let selectedID = delegate.selectedItemID,
               let idx = delegate.document.items.firstIndex(where: { $0.id == selectedID }) {
                var doc = delegate.document
                doc.items.remove(at: idx)
                delegate.canvasDidRequestCommitDocument(doc)
                delegate.canvasDidSelectItem(nil)
                delegate.canvasDidRequestRefreshToolbar()
                needsDisplay = true
                return
            }
        }

        super.keyDown(with: event)
    }

    // MARK: - Private Helpers

    private func handleSelectMouseDown(imgPt: CGPoint, normPt: NormalizedPoint) {
        guard let delegate else { return }

        if let selectedID = delegate.selectedItemID,
           let selectedIdx = delegate.document.items.firstIndex(where: { $0.id == selectedID }) {
            let handle = AnnotationGeometry.hitTestHandle(
                item: delegate.document.items[selectedIdx],
                at: imgPt,
                imagePointSize: delegate.imagePointSize,
                tolerance: max(9.0, 9.0 / max(currentUnitScale(), 0.25))
            )
            if handle != .none {
                delegate.canvasDidBeginUndoGroup()
                dragMode = .resizingItem(
                    itemIndex: selectedIdx,
                    handle: handle,
                    originalDoc: delegate.document,
                    didMove: false
                )
                return
            }
        }

        if let hitIdx = AnnotationGeometry.hitTestItemIndex(
            in: delegate.document.items,
            at: imgPt,
            imagePointSize: delegate.imagePointSize,
            tolerance: max(8.0, 8.0 / max(currentUnitScale(), 0.25))
        ) {
            let item = delegate.document.items[hitIdx]
            delegate.canvasDidSelectItem(item.id)
            delegate.canvasDidBeginUndoGroup()
            dragMode = .movingItem(
                itemIndex: hitIdx,
                originalDoc: delegate.document,
                startNorm: normPt,
                didMove: false
            )
            delegate.canvasDidRequestRefreshToolbar()
            needsDisplay = true
        } else {
            delegate.canvasDidSelectItem(nil)
            delegate.canvasDidRequestRefreshToolbar()
            needsDisplay = true
        }
    }

    private func updateCreationPreview(from start: NormalizedPoint, to end: NormalizedPoint) {
        previewItem = makePreviewOrFinalItem(from: start, to: end, isFinal: false)
    }

    private func makeFinalItem(from start: NormalizedPoint, to end: NormalizedPoint) -> AnnotationItem? {
        makePreviewOrFinalItem(from: start, to: end, isFinal: true)
    }

    private func makePreviewOrFinalItem(from start: NormalizedPoint, to end: NormalizedPoint, isFinal: Bool) -> AnnotationItem? {
        guard let delegate else { return nil }
        let style = delegate.currentStyle
        let imgSize = delegate.imagePointSize
        let dragDistPts = hypot(
            CGFloat(end.x - start.x) * imgSize.width,
            CGFloat(end.y - start.y) * imgSize.height
        )

        switch delegate.activeTool {
        case .rectangle:
            if isFinal && dragDistPts < 4 { return nil }
            return AnnotationItem(payload: .shape(
                kind: .rectangle,
                rect: NormalizedRect(from: start, to: end),
                color: style.color,
                lineWidth: style.lineWidth,
                isFilled: style.isFilled,
                isRounded: style.isRounded
            ))
        case .ellipse:
            if isFinal && dragDistPts < 4 { return nil }
            return AnnotationItem(payload: .shape(
                kind: .ellipse,
                rect: NormalizedRect(from: start, to: end),
                color: style.color,
                lineWidth: style.lineWidth,
                isFilled: style.isFilled,
                isRounded: false
            ))
        case .spotlight:
            if isFinal && dragDistPts < 6 { return nil }
            return AnnotationItem(payload: .spotlight(
                mode: style.spotlightMode,
                rect: NormalizedRect(from: start, to: end),
                color: style.color,
                opacity: style.spotlightOpacity,
                isRounded: style.isRounded
            ))
        case .arrow:
            if isFinal && dragDistPts < 6 { return nil }
            return AnnotationItem(payload: .arrow(
                start: start,
                end: end,
                color: style.color,
                lineWidth: style.lineWidth,
                hasArrowhead: style.arrowHasHead
            ))
        case .pencil:
            let pts = freehandPoints.isEmpty ? [start] : freehandPoints
            return AnnotationItem(payload: .stroke(
                points: pts,
                isMarker: false,
                color: style.color,
                lineWidth: style.lineWidth
            ))
        case .marker:
            let pts = freehandPoints.isEmpty ? [start] : freehandPoints
            return AnnotationItem(payload: .stroke(
                points: pts,
                isMarker: true,
                color: style.color,
                lineWidth: style.lineWidth
            ))
        case .mosaicRect:
            if isFinal && dragDistPts < 4 { return nil }
            return AnnotationItem(payload: .mosaicRect(
                rect: NormalizedRect(from: start, to: end),
                mode: style.mosaicMode,
                strength: style.mosaicStrength,
                autoRedactionID: nil
            ))
        case .mosaicBrush:
            let pts = freehandPoints.isEmpty ? [start] : freehandPoints
            return AnnotationItem(payload: .mosaicBrush(
                points: pts,
                mode: style.mosaicMode,
                strength: style.mosaicStrength,
                brushWidth: style.mosaicBrushWidth
            ))
        case .magnifier:
            let srcRatio = 0.08
            let lensRatio = min(max(srcRatio * style.magnifierZoom * 0.72, 0.12), 0.24)
            let lensCenter: NormalizedPoint
            if dragDistPts >= 18 {
                lensCenter = end
            } else {
                let offsetX = start.x > 0.65 ? -0.24 : 0.24
                let offsetY = start.y > 0.65 ? -0.18 : 0.12
                lensCenter = start.offsetBy(dx: offsetX, dy: offsetY).clamped(minX: 0.12, maxX: 0.88, minY: 0.12, maxY: 0.88)
            }
            return AnnotationItem(payload: .magnifier(
                sourceCenter: start,
                sourceRadiusRatio: srcRatio,
                lensCenter: lensCenter,
                lensRadiusRatio: lensRatio,
                zoom: style.magnifierZoom,
                shape: style.magnifierShape,
                borderColor: style.color,
                borderWidth: style.lineWidth
            ))
        default:
            return nil
        }
    }

    private func hitAutoMosaicBox(at normPt: NormalizedPoint) -> AutoMosaicTextBox? {
        guard let delegate else { return nil }
        for box in delegate.autoMosaicBoxes.reversed() {
            let expanded = NormalizedRect(
                x: box.rect.x - 0.008,
                y: box.rect.y - 0.006,
                width: box.rect.width + 0.016,
                height: box.rect.height + 0.012
            )
            if normPt.x >= expanded.minX && normPt.x <= expanded.maxX &&
               normPt.y >= expanded.minY && normPt.y <= expanded.maxY {
                return box
            }
        }
        return nil
    }

    private func currentUnitScale() -> CGFloat {
        guard let delegate else { return 1.0 }
        return max(0.1, bounds.width / max(delegate.imagePointSize.width, 1.0))
    }

    private func updateCursor(at normPt: NormalizedPoint) {
        guard let delegate else { return }
        switch delegate.activeTool {
        case .select:
            let imgPt = normPt.cgPoint(in: delegate.imagePointSize)
            if let selID = delegate.selectedItemID,
               let item = delegate.document.items.first(where: { $0.id == selID }),
               AnnotationGeometry.hitTestHandle(item: item, at: imgPt, imagePointSize: delegate.imagePointSize) != .none {
                NSCursor.crosshair.set()
            } else if AnnotationGeometry.hitTestItemIndex(in: delegate.document.items, at: imgPt, imagePointSize: delegate.imagePointSize) != nil {
                NSCursor.openHand.set()
            } else {
                NSCursor.arrow.set()
            }
        case .text:
            NSCursor.iBeam.set()
        case .eraser, .autoMosaic:
            NSCursor.pointingHand.set()
        default:
            NSCursor.crosshair.set()
        }
    }

    // MARK: - In-Place Text Editor

    private func beginTextEditor(existingItemID: UUID?, origin: NormalizedPoint, initialText: String, style: AnnotationToolStyle) {
        teardownTextEditor()
        guard let delegate else { return }

        editingOriginNorm = origin
        editingStyle = style
        isEditingExistingText = (existingItemID != nil)
        delegate.canvasDidStartTextEdit(existingItemID: existingItemID, origin: origin, initialText: initialText, style: style)

        let unitScale = currentUnitScale()
        let scaledSize = max(10.0, CGFloat(style.fontSize) * unitScale)
        let originPt = origin.cgPoint(in: bounds.size)

        let container = NSView(frame: CGRect(x: originPt.x - 4, y: originPt.y - 3, width: max(120, 140), height: scaledSize * 1.6 + 10))
        container.wantsLayer = true
        container.layer?.cornerRadius = 4
        container.layer?.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.9).cgColor
        container.layer?.borderWidth = 1.2
        if style.textPillBackground {
            let lum = 0.299 * style.color.red + 0.587 * style.color.green + 0.114 * style.color.blue
            container.layer?.backgroundColor = (lum > 0.6
                ? NSColor.black.withAlphaComponent(0.72)
                : NSColor.white.withAlphaComponent(0.88)).cgColor
        } else {
            container.layer?.backgroundColor = NSColor.clear.cgColor
        }

        let tv = NSTextView(frame: container.bounds.insetBy(dx: 3, dy: 2))
        tv.drawsBackground = false
        tv.isRichText = false
        tv.isEditable = true
        tv.isSelectable = true
        tv.allowsUndo = true
        tv.isHorizontallyResizable = false
        tv.isVerticallyResizable = true
        tv.textContainer?.widthTracksTextView = true
        tv.textContainer?.lineFragmentPadding = 0
        tv.font = NSFont.systemFont(ofSize: scaledSize, weight: style.isBold ? .bold : .regular)
        tv.textColor = style.color.nsColor
        tv.insertionPointColor = style.color.nsColor
        tv.string = initialText
        tv.delegate = self

        container.addSubview(tv)
        addSubview(container)

        textContainerView = container
        activeTextView = tv
        resizeTextEditorToFit()
        window?.makeFirstResponder(tv)
        tv.setSelectedRange(NSRange(location: initialText.utf16.count, length: 0))
        needsDisplay = true
    }

    private func teardownTextEditor() {
        textContainerView?.removeFromSuperview()
        textContainerView = nil
        activeTextView?.delegate = nil
        activeTextView = nil
        editingOriginNorm = nil
        editingStyle = nil
        isEditingExistingText = false
        window?.makeFirstResponder(self)
    }

    private func resizeTextEditorToFit() {
        guard let container = textContainerView,
              let tv = activeTextView,
              let origin = editingOriginNorm else { return }
        let originPt = origin.cgPoint(in: bounds.size)
        let font = tv.font ?? NSFont.systemFont(ofSize: 18)
        let maxW = max(80.0, bounds.width - originPt.x - 6.0)
        let sample = tv.string.isEmpty ? "输入文字" : tv.string + " "
        let attrs: [NSAttributedString.Key: Any] = [.font: font]
        let rect = (sample as NSString).boundingRect(
            with: CGSize(width: maxW, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: attrs
        )
        let width = min(maxW, max(96.0, ceil(rect.width) + 18.0))
        let height = max(ceil(font.pointSize * 1.45) + 10.0, ceil(rect.height) + 12.0)
        let x = min(max(2, originPt.x - 4), max(2, bounds.width - width - 2))
        let y = min(max(2, originPt.y - 3), max(2, bounds.height - height - 2))
        container.frame = CGRect(x: x, y: y, width: width, height: height)
        tv.frame = container.bounds.insetBy(dx: 4, dy: 3)
    }

    func textDidChange(_ notification: Notification) {
        resizeTextEditorToFit()
    }

    func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            commitTextEditor()
            return true
        }
        if commandSelector == #selector(NSResponder.insertNewline(_:)),
           let event = NSApp.currentEvent,
           event.modifierFlags.contains(.command) {
            commitTextEditor()
            return true
        }
        return false
    }
}
