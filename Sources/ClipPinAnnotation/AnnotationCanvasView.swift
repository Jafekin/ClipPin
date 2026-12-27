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
    func canvasDidFinishUndoGroup()
    func canvasDidTriggerUndo()
    func canvasDidTriggerRedo()
    func canvasDidPressEscape()
    func canvasDidStartTextEdit(existingItemID: UUID?, origin: NormalizedPoint, initialText: String, style: AnnotationToolStyle)
    func canvasDidFinishTextEdit(text: String, origin: NormalizedPoint, style: AnnotationToolStyle)
    func canvasDidCancelTextEdit()
    func canvasDidChangePolylineState(isDrawing: Bool)
    func canvasDidRequestRefreshToolbar()
    func canvasDidSelectShortcutTool(_ tool: AnnotationToolKind, lineMode: Bool?)
    func canvasDidAdjustActiveSize(deltaSteps: Int)
    func canvasDidDeleteSelectedItem() -> Bool
    func canvasDidDuplicateSelectedItem() -> Bool
    func canvasDidNudgeSelectedItem(dxPixels: CGFloat, dyPixels: CGFloat) -> Bool
    func canvasDidMoveSelectedItemZOrder(_ move: AnnotationZOrderMove) -> Bool
    func canvasDidCycleSelection(reverse: Bool) -> Bool
}

/// Custom inline `NSTextView` tracking IME marked-text transitions across `keyDown`
/// so Chinese Pinyin candidate confirmation (`Return`) or cancellation (`ESC`) never
/// prematurely commits or aborts the text annotation, while `⌘Return` commits immediately.
private final class AnnotationInlineTextView: NSTextView {
    private(set) var hadMarkedTextAtKeyDown = false
    var onCommandReturnCommit: (() -> Void)?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if !hasMarkedText() {
            let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
            if flags == .command && (event.keyCode == 36 || event.keyCode == 76) {
                onCommandReturnCommit?()
                return true
            }
        }
        return super.performKeyEquivalent(with: event)
    }

    override func keyDown(with event: NSEvent) {
        if !hasMarkedText() {
            let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
            if flags == .command && (event.keyCode == 36 || event.keyCode == 76) {
                onCommandReturnCommit?()
                return
            }
        }
        hadMarkedTextAtKeyDown = hasMarkedText()
        super.keyDown(with: event)
        hadMarkedTextAtKeyDown = false
    }
}

final class AnnotationCanvasView: NSView, NSTextViewDelegate {
    weak var delegate: AnnotationCanvasDelegate?

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .group }
    override func accessibilityLabel() -> String? { "截图矢量标注画布" }

    private static let nwseResizeCursor: NSCursor = makeDiagonalResizeCursor(nwse: true)
    private static let neswResizeCursor: NSCursor = makeDiagonalResizeCursor(nwse: false)

    // Drag / interaction state
    private enum DragMode {
        case none
        case creating(startNorm: NormalizedPoint)
        case movingItem(itemIndex: Int, originalDoc: AnnotationDocument, startNorm: NormalizedPoint, didMove: Bool)
        case optionDuplicatingItem(
            sourceItemIndex: Int,
            preDuplicateDoc: AnnotationDocument,
            cloneTemplate: AnnotationItem,
            cloneIndex: Int,
            startNorm: NormalizedPoint,
            didMove: Bool
        )
        case resizingItem(itemIndex: Int, handle: AnnotationHandleKind, originalDoc: AnnotationDocument, didMove: Bool)
        case erasing(didEraseAny: Bool, beganUndo: Bool)
        case sweepingAutoMosaic(visitedIDs: Set<String>)
    }

    private var dragMode: DragMode = .none
    private var previewItem: AnnotationItem?
    private var freehandPoints: [NormalizedPoint] = []
    private var inProgressPolylinePoints: [NormalizedPoint] = []
    private var rawCursorNormalizedPoint: NormalizedPoint?
    private var cursorNormalizedPoint: NormalizedPoint?
    private var lastDragNormalizedPoint: NormalizedPoint?
    private var isShiftConstraintActive = false
    private var isOptionModifierActive = false
    private var isControlBypassActive = false
    private(set) var activeAlignmentGuides: [MagneticAlignmentGuide] = []
    private var hoveredAutoMosaicID: String?
    private var trackingArea: NSTrackingArea?

    // In-place text editor state
    private var textContainerView: NSView?
    private var activeTextView: AnnotationInlineTextView?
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

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window, activeTextView == nil else { return }
        DispatchQueue.main.async { [weak self, weak window] in
            guard let self, let window, self.window === window, self.activeTextView == nil else { return }
            if !(window.firstResponder is NSText) {
                window.makeFirstResponder(self)
            }
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        if let container = textContainerView, let style = editingStyle {
            styleTextEditorContainer(container, style: style, unitScale: currentUnitScale())
        }
        needsDisplay = true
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

    var hasActiveMarkedText: Bool {
        activeTextView?.hasMarkedText() == true
    }

    /// Discards active IME marked text composition while keeping the text editor open.
    /// Returns `true` if marked text was active and discarded.
    func discardMarkedTextIfNeeded() -> Bool {
        guard let tv = activeTextView, tv.hasMarkedText() else { return false }
        tv.inputContext?.discardMarkedText()
        tv.unmarkText()
        resizeTextEditorToFit()
        return true
    }

    var isDrawingPolyline: Bool {
        !inProgressPolylinePoints.isEmpty
    }

    func focusCanvasIfAppropriate() {
        guard let window, activeTextView == nil else { return }
        if NSApp.keyWindow?.firstResponder is NSText { return }
        if !(window.firstResponder is NSText) {
            window.makeFirstResponder(self)
        }
    }

    func finishPolylineIfNeeded() -> Bool {
        guard let delegate else { return false }
        guard !inProgressPolylinePoints.isEmpty else { return false }
        let points = inProgressPolylinePoints
        inProgressPolylinePoints = []
        rawCursorNormalizedPoint = nil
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
        activeAlignmentGuides = []
        isControlBypassActive = false
        dragMode = .none
        needsDisplay = true
    }

    func refreshTextEditorStyle(_ style: AnnotationToolStyle) {
        guard let tv = activeTextView else { return }
        editingStyle = style
        let unitScale = currentUnitScale()
        let scaledSize = max(10.0, CGFloat(style.fontSize) * unitScale)
        let attrs = AnnotationGeometry.textAttributes(
            fontSize: scaledSize,
            isBold: style.isBold,
            color: style.color.nsColor
        )
        tv.font = attrs[.font] as? NSFont
        tv.textColor = style.color.nsColor
        tv.insertionPointColor = style.color.nsColor
        tv.typingAttributes = attrs
        if let container = textContainerView {
            styleTextEditorContainer(container, style: style, unitScale: unitScale)
        }
        resizeTextEditorToFit()
    }

    func commitTextEditor() {
        guard let tv = activeTextView,
              let origin = editingOriginNorm,
              let style = editingStyle,
              let delegate else { return }
        if tv.hasMarkedText() {
            tv.unmarkText()
        }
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

        if !activeAlignmentGuides.isEmpty {
            delegate.renderer.drawAlignmentGuides(
                activeAlignmentGuides,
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
        isShiftConstraintActive = event.modifierFlags.contains(.shift)
        isOptionModifierActive = event.modifierFlags.contains(.option)
        isControlBypassActive = event.modifierFlags.contains(.control)
        activeAlignmentGuides = []

        let viewPt = convert(event.locationInWindow, from: nil)
        let rawNormPt = NormalizedPoint(cgPoint: viewPt, in: bounds.size)
        let normPt = rawNormPt.clamped()
        let imgPt = normPt.cgPoint(in: delegate.imagePointSize)
        lastDragNormalizedPoint = isShiftConstraintActive ? rawNormPt : normPt

        // Commit any open text editor first when clicking elsewhere on the canvas.
        if activeTextView != nil {
            commitTextEditor()
            window?.makeFirstResponder(self)
            return
        }
        window?.makeFirstResponder(self)

        // Double-click handling: finish polyline OR re-edit existing text item (from ANY tool including .select!).
        if event.clickCount >= 2 {
            if delegate.activeTool == .polyline && !inProgressPolylinePoints.isEmpty {
                _ = finishPolylineIfNeeded()
                return
            }
            if let textItem = hitTestableTextItem(at: imgPt) {
                if case let .text(origin, text, fontSize, isBold, color, hasPill) = textItem.payload {
                    var editStyle = delegate.currentStyle
                    editStyle.fontSize = fontSize
                    editStyle.isBold = isBold
                    editStyle.color = color
                    editStyle.textPillBackground = hasPill
                    beginTextEditor(existingItemID: textItem.id, origin: origin, initialText: text, style: editStyle, selectAllOnOpen: true)
                    return
                }
            }
        }

        switch delegate.activeTool {
        case .select:
            handleSelectMouseDown(imgPt: imgPt, normPt: normPt, optionHeld: isOptionModifierActive)
        case .polyline:
            if inProgressPolylinePoints.isEmpty {
                inProgressPolylinePoints = [normPt]
                rawCursorNormalizedPoint = normPt
                cursorNormalizedPoint = normPt
                delegate.canvasDidChangePolylineState(isDrawing: true)
            } else {
                let nextPt = effectivePolylinePoint(for: normPt, shiftHeld: isShiftConstraintActive)
                inProgressPolylinePoints.append(nextPt)
                rawCursorNormalizedPoint = normPt
                cursorNormalizedPoint = nextPt
            }
            needsDisplay = true
        case .text:
            if let textItem = hitTestableTextItem(at: imgPt),
               case let .text(origin, text, fontSize, isBold, color, hasPill) = textItem.payload {
                var editStyle = delegate.currentStyle
                editStyle.fontSize = fontSize
                editStyle.isBold = isBold
                editStyle.color = color
                editStyle.textPillBackground = hasPill
                beginTextEditor(existingItemID: textItem.id, origin: origin, initialText: text, style: editStyle, selectAllOnOpen: false)
            } else {
                beginTextEditor(existingItemID: nil, origin: normPt, initialText: "", style: delegate.currentStyle, selectAllOnOpen: false)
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
            updateCreationPreview(from: normPt, to: normPt, shiftHeld: isShiftConstraintActive)
            needsDisplay = true
        case .rectangle, .ellipse, .spotlight, .arrow, .magnifier, .mosaicRect:
            dragMode = .creating(startNorm: normPt)
            updateCreationPreview(from: normPt, to: normPt, shiftHeld: isShiftConstraintActive)
            needsDisplay = true
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard delegate != nil else { return }
        isShiftConstraintActive = event.modifierFlags.contains(.shift)
        isOptionModifierActive = event.modifierFlags.contains(.option)
        isControlBypassActive = event.modifierFlags.contains(.control)
        let viewPt = convert(event.locationInWindow, from: nil)
        let rawNormPt = NormalizedPoint(cgPoint: viewPt, in: bounds.size)
        updateActiveDrag(
            rawNormPt: rawNormPt,
            shiftHeld: isShiftConstraintActive,
            controlHeld: isControlBypassActive
        )
    }

    func updateActiveDrag(rawNormPt: NormalizedPoint, shiftHeld: Bool, controlHeld: Bool = false) {
        guard let delegate else { return }
        isShiftConstraintActive = shiftHeld
        isControlBypassActive = controlHeld
        let normPt = rawNormPt.clamped()
        let imgPt = normPt.cgPoint(in: delegate.imagePointSize)
        lastDragNormalizedPoint = shiftHeld ? rawNormPt : normPt

        switch dragMode {
        case .none:
            return
        case let .movingItem(itemIndex, originalDoc, startNorm, prevMoved):
            guard originalDoc.items.indices.contains(itemIndex) else { return }
            var dx = normPt.x - startNorm.x
            var dy = normPt.y - startNorm.y
            var allowSnapX = true
            var allowSnapY = true
            if shiftHeld {
                let pxDX = abs(dx) * Double(delegate.imagePointSize.width)
                let pxDY = abs(dy) * Double(delegate.imagePointSize.height)
                if pxDX >= pxDY {
                    dy = 0
                    allowSnapY = false
                } else {
                    dx = 0
                    allowSnapX = false
                }
            }
            let distPts = hypot(
                CGFloat(dx) * delegate.imagePointSize.width,
                CGFloat(dy) * delegate.imagePointSize.height
            )
            let moved = prevMoved || (distPts >= 0.5)
            var doc = originalDoc
            let originalItem = originalDoc.items[itemIndex]
            let proposedDelta = NormalizedPoint(x: dx, y: dy)
            if moved && !controlHeld {
                let otherItems = originalDoc.items.enumerated().compactMap { $0.offset == itemIndex ? nil : $0.element }
                let snap = AnnotationGeometry.magneticSnap(
                    moving: originalItem,
                    proposedDelta: proposedDelta,
                    against: otherItems,
                    imagePointSize: delegate.imagePointSize,
                    thresholdPoints: effectiveSnapThresholdImagePoints(),
                    includeCanvasCenter: true,
                    snapX: allowSnapX,
                    snapY: allowSnapY
                )
                doc.items[itemIndex] = snap.snappedItem
                activeAlignmentGuides = snap.guides
            } else {
                doc.items[itemIndex] = AnnotationGeometry.moving(originalItem, by: proposedDelta)
                activeAlignmentGuides = []
            }
            delegate.canvasDidUpdateDocumentWithoutUndo(doc)
            dragMode = .movingItem(itemIndex: itemIndex, originalDoc: originalDoc, startNorm: startNorm, didMove: moved)
            NSCursor.closedHand.set()
            needsDisplay = true
        case let .optionDuplicatingItem(sourceIdx, preDuplicateDoc, cloneTemplate, cloneIndex, startNorm, prevMoved):
            var dx = normPt.x - startNorm.x
            var dy = normPt.y - startNorm.y
            if shiftHeld {
                let pxDX = abs(dx) * Double(delegate.imagePointSize.width)
                let pxDY = abs(dy) * Double(delegate.imagePointSize.height)
                if pxDX >= pxDY { dy = 0 } else { dx = 0 }
            }
            let distPts = hypot(
                CGFloat(dx) * delegate.imagePointSize.width,
                CGFloat(dy) * delegate.imagePointSize.height
            )
            let moved = prevMoved || (distPts >= 1.0)
            var workingDoc = preDuplicateDoc
            activeAlignmentGuides = []
            let movedClone = AnnotationGeometry.moving(cloneTemplate, by: NormalizedPoint(x: dx, y: dy))
            if workingDoc.items.indices.contains(cloneIndex) {
                workingDoc.items[cloneIndex] = movedClone
            } else {
                workingDoc.items.append(movedClone)
            }
            delegate.canvasDidUpdateDocumentWithoutUndo(workingDoc)
            dragMode = .optionDuplicatingItem(
                sourceItemIndex: sourceIdx,
                preDuplicateDoc: preDuplicateDoc,
                cloneTemplate: cloneTemplate,
                cloneIndex: workingDoc.items.count - 1,
                startNorm: startNorm,
                didMove: moved
            )
            NSCursor.dragCopy.set()
            needsDisplay = true
        case let .resizingItem(itemIndex, handle, originalDoc, _):
            guard originalDoc.items.indices.contains(itemIndex) else { return }
            var doc = originalDoc
            doc.items[itemIndex] = AnnotationGeometry.resizing(
                originalDoc.items[itemIndex],
                handle: handle,
                to: shiftHeld ? rawNormPt : normPt,
                imagePointSize: delegate.imagePointSize,
                constrainAspect: shiftHeld
            )
            delegate.canvasDidUpdateDocumentWithoutUndo(doc)
            dragMode = .resizingItem(itemIndex: itemIndex, handle: handle, originalDoc: originalDoc, didMove: true)
            cursor(for: handle, isDragging: true).set()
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
            updateCreationPreview(from: startNorm, to: shiftHeld ? rawNormPt : normPt, shiftHeld: shiftHeld)
            needsDisplay = true
        }
    }

    override func mouseUp(with event: NSEvent) {
        guard delegate != nil else { return }
        isShiftConstraintActive = event.modifierFlags.contains(.shift)
        isOptionModifierActive = event.modifierFlags.contains(.option)
        isControlBypassActive = event.modifierFlags.contains(.control)
        let viewPt = convert(event.locationInWindow, from: nil)
        let rawNormPt = NormalizedPoint(cgPoint: viewPt, in: bounds.size)
        endActiveDrag(
            rawNormPt: rawNormPt,
            shiftHeld: isShiftConstraintActive,
            controlHeld: isControlBypassActive
        )
    }

    func endActiveDrag(rawNormPt: NormalizedPoint, shiftHeld: Bool, controlHeld: Bool = false) {
        guard let delegate else { return }
        let normPt = rawNormPt.clamped()

        defer {
            dragMode = .none
            previewItem = nil
            freehandPoints = []
            activeAlignmentGuides = []
            isControlBypassActive = false
            lastDragNormalizedPoint = nil
            updateCursor(at: normPt)
            needsDisplay = true
        }

        switch dragMode {
        case .none:
            break
        case let .movingItem(_, _, _, didMove):
            if !didMove {
                delegate.canvasDidCancelEmptyUndoGroup()
            } else {
                delegate.canvasDidFinishUndoGroup()
            }
        case let .optionDuplicatingItem(sourceIdx, preDuplicateDoc, _, _, startNorm, didMove):
            let finalDistPts = hypot(
                CGFloat(normPt.x - startNorm.x) * delegate.imagePointSize.width,
                CGFloat(normPt.y - startNorm.y) * delegate.imagePointSize.height
            )
            if !didMove && finalDistPts < 1.0 {
                // Discard unmoved (< 1pt) Option-click duplicate so accidental Option-clicks never stack hidden clones!
                delegate.canvasDidUpdateDocumentWithoutUndo(preDuplicateDoc)
                if preDuplicateDoc.items.indices.contains(sourceIdx) {
                    delegate.canvasDidSelectItem(preDuplicateDoc.items[sourceIdx].id)
                } else {
                    delegate.canvasDidSelectItem(nil)
                }
                delegate.canvasDidCancelEmptyUndoGroup()
            } else {
                delegate.canvasDidFinishUndoGroup()
            }
        case let .resizingItem(_, _, _, didMove):
            if !didMove {
                delegate.canvasDidCancelEmptyUndoGroup()
            } else {
                delegate.canvasDidFinishUndoGroup()
            }
        case let .erasing(didErase, beganUndo):
            if beganUndo && !didErase {
                delegate.canvasDidCancelEmptyUndoGroup()
            } else if beganUndo {
                delegate.canvasDidFinishUndoGroup()
            }
        case let .sweepingAutoMosaic(visited):
            if visited.isEmpty {
                delegate.canvasDidCancelEmptyUndoGroup()
            } else {
                delegate.canvasDidFinishUndoGroup()
            }
        case let .creating(startNorm):
            if let finalItem = makeFinalItem(from: startNorm, to: shiftHeld ? rawNormPt : normPt, shiftHeld: shiftHeld) {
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
        isShiftConstraintActive = event.modifierFlags.contains(.shift)
        isOptionModifierActive = event.modifierFlags.contains(.option)
        let viewPt = convert(event.locationInWindow, from: nil)
        let normPt = NormalizedPoint(cgPoint: viewPt, in: bounds.size).clamped()
        rawCursorNormalizedPoint = normPt

        if !inProgressPolylinePoints.isEmpty {
            rawCursorNormalizedPoint = normPt
            cursorNormalizedPoint = effectivePolylinePoint(for: normPt, shiftHeld: isShiftConstraintActive)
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

    override func flagsChanged(with event: NSEvent) {
        super.flagsChanged(with: event)
        let shiftNow = event.modifierFlags.contains(.shift)
        let optionNow = event.modifierFlags.contains(.option)
        let controlNow = event.modifierFlags.contains(.control)
        if optionNow != isOptionModifierActive {
            isOptionModifierActive = optionNow
            if case .none = dragMode, let hoverPt = rawCursorNormalizedPoint {
                updateCursor(at: hoverPt)
            }
        }
        let shiftChanged = (shiftNow != isShiftConstraintActive)
        let controlChanged = (controlNow != isControlBypassActive)
        guard shiftChanged || controlChanged else { return }
        isShiftConstraintActive = shiftNow
        isControlBypassActive = controlNow
        guard let delegate else { return }

        // Live-update active Shift-constrain or Control-bypass preview immediately without waiting for mouse motion
        switch dragMode {
        case .movingItem:
            if let cur = lastDragNormalizedPoint {
                updateActiveDrag(rawNormPt: cur, shiftHeld: shiftNow, controlHeld: controlNow)
            }
        case let .creating(startNorm):
            if let cur = lastDragNormalizedPoint {
                updateCreationPreview(from: startNorm, to: cur, shiftHeld: shiftNow)
                needsDisplay = true
            }
        case let .resizingItem(itemIndex, handle, originalDoc, didMove):
            if let cur = lastDragNormalizedPoint, originalDoc.items.indices.contains(itemIndex) {
                var doc = originalDoc
                doc.items[itemIndex] = AnnotationGeometry.resizing(
                    originalDoc.items[itemIndex],
                    handle: handle,
                    to: cur,
                    imagePointSize: delegate.imagePointSize,
                    constrainAspect: shiftNow
                )
                delegate.canvasDidUpdateDocumentWithoutUndo(doc)
                dragMode = .resizingItem(itemIndex: itemIndex, handle: handle, originalDoc: originalDoc, didMove: didMove)
                needsDisplay = true
            }
        default:
            break
        }

        if !inProgressPolylinePoints.isEmpty, let rawPt = rawCursorNormalizedPoint {
            cursorNormalizedPoint = effectivePolylinePoint(for: rawPt, shiftHeld: shiftNow)
            needsDisplay = true
        }
    }

    override func mouseExited(with event: NSEvent) {
        if hoveredAutoMosaicID != nil {
            hoveredAutoMosaicID = nil
            needsDisplay = true
        }
    }

    // MARK: - Keyboard Events & Power Shortcuts

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard let delegate else {
            return super.performKeyEquivalent(with: event)
        }
        // Never intercept Command shortcuts when any text view / text field (such as watermark field or inline text) is active
        if isEditingText || (window?.firstResponder is NSText) {
            return super.performKeyEquivalent(with: event)
        }

        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        let chars = event.charactersIgnoringModifiers?.lowercased() ?? ""

        // Cmd+D -> Duplicate selected item with slight offset
        if flags == .command && (chars == "d" || event.keyCode == 2) {
            if delegate.canvasDidDuplicateSelectedItem() {
                needsDisplay = true
                return true
            }
        }

        // Z-Order layering shortcuts: Cmd+[ / Cmd+] / Opt+Cmd+[ / Opt+Cmd+]
        if handleZOrderShortcut(flags: flags, keyCode: event.keyCode, chars: chars) {
            return true
        }

        // Cmd+Z / Shift+Cmd+Z -> Undo / Redo
        if flags.contains(.command) && !flags.contains(.control) && !flags.contains(.option) && (chars == "z" || event.keyCode == 6) {
            if flags.contains(.shift) {
                delegate.canvasDidTriggerRedo()
            } else {
                delegate.canvasDidTriggerUndo()
            }
            return true
        }

        return super.performKeyEquivalent(with: event)
    }

    override func keyDown(with event: NSEvent) {
        guard let delegate else {
            super.keyDown(with: event)
            return
        }

        if isEditingText || (window?.firstResponder is NSText) {
            super.keyDown(with: event)
            return
        }

        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        let nonShiftMods = event.modifierFlags.intersection([.command, .control, .option])
        let keyCode = event.keyCode
        let chars = event.charactersIgnoringModifiers?.lowercased() ?? ""

        // Undo / Redo
        if flags.contains(.command) && !flags.contains(.control) && !flags.contains(.option) && (chars == "z" || keyCode == 6) {
            if flags.contains(.shift) {
                delegate.canvasDidTriggerRedo()
            } else {
                delegate.canvasDidTriggerUndo()
            }
            return
        }

        // Cmd+D -> Duplicate selected item
        if flags == .command && (chars == "d" || keyCode == 2) {
            if delegate.canvasDidDuplicateSelectedItem() {
                needsDisplay = true
                return
            }
        }

        // Z-Order layering shortcuts: Cmd+[ / Cmd+] / Opt+Cmd+[ / Opt+Cmd+]
        if handleZOrderShortcut(flags: flags, keyCode: keyCode, chars: chars) {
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

        // Tab / Shift+Tab cycles selection through document.items (when not editing text or drawing polyline)
        if nonShiftMods.isEmpty && keyCode == 48 && inProgressPolylinePoints.isEmpty {
            if handleTabSelectionCycle(reverse: flags.contains(.shift)) {
                return
            }
        }

        // Arrow-key 1px / Shift+Arrow 10px selected item nudging
        if nonShiftMods.isEmpty, delegate.selectedItemID != nil {
            let step: CGFloat = flags.contains(.shift) ? 10.0 : 1.0
            var dxPx: CGFloat = 0
            var dyPx: CGFloat = 0
            var isArrowKey = false
            switch keyCode {
            case 123: dxPx = -step; isArrowKey = true // Left
            case 124: dxPx = step; isArrowKey = true  // Right
            case 126: dyPx = -step; isArrowKey = true // Up (top-left origin: -Y is up)
            case 125: dyPx = step; isArrowKey = true  // Down (top-left origin: +Y is down)
            default: break
            }
            if isArrowKey {
                _ = delegate.canvasDidNudgeSelectedItem(dxPixels: dxPx, dyPixels: dyPx)
                needsDisplay = true
                return
            }
        }

        // Delete / Forward Delete removes selected item
        if nonShiftMods.isEmpty && (keyCode == 51 || keyCode == 117) {
            if delegate.canvasDidDeleteSelectedItem() {
                needsDisplay = true
                return
            }
        }

        // Single-key tool shortcuts & `[` / `]` size adjustments (only when no Cmd / Ctrl / Option modifiers)
        if nonShiftMods.isEmpty {
            if handleUnmodifiedShortcut(chars: chars, keyCode: keyCode, shiftHeld: flags.contains(.shift)) {
                return
            }
        }

        super.keyDown(with: event)
    }

    @discardableResult
    func handleUnmodifiedShortcut(chars: String, keyCode: UInt16, shiftHeld: Bool) -> Bool {
        guard let delegate, !isEditingText else { return false }

        // `[` (keyCode 33) and `]` (keyCode 30) decrease/increase stroke width or font size
        if chars == "[" || keyCode == 33 {
            delegate.canvasDidAdjustActiveSize(deltaSteps: -1)
            needsDisplay = true
            return true
        }
        if chars == "]" || keyCode == 30 {
            delegate.canvasDidAdjustActiveSize(deltaSteps: 1)
            needsDisplay = true
            return true
        }

        switch chars {
        case "v":
            delegate.canvasDidSelectShortcutTool(.select, lineMode: nil)
        case "r":
            delegate.canvasDidSelectShortcutTool(.rectangle, lineMode: nil)
        case "o":
            delegate.canvasDidSelectShortcutTool(.ellipse, lineMode: nil)
        case "s":
            delegate.canvasDidSelectShortcutTool(.spotlight, lineMode: nil)
        case "a":
            delegate.canvasDidSelectShortcutTool(.arrow, lineMode: false)
        case "l":
            if shiftHeld {
                delegate.canvasDidSelectShortcutTool(.polyline, lineMode: nil)
            } else {
                delegate.canvasDidSelectShortcutTool(.arrow, lineMode: true)
            }
        case "b":
            delegate.canvasDidSelectShortcutTool(.pencil, lineMode: nil)
        case "h":
            delegate.canvasDidSelectShortcutTool(.marker, lineMode: nil)
        case "m":
            delegate.canvasDidSelectShortcutTool(.magnifier, lineMode: nil)
        case "t":
            delegate.canvasDidSelectShortcutTool(.text, lineMode: nil)
        case "n":
            delegate.canvasDidSelectShortcutTool(.serial, lineMode: nil)
        case "x":
            delegate.canvasDidSelectShortcutTool(.mosaicRect, lineMode: nil)
        case "w":
            delegate.canvasDidSelectShortcutTool(.watermark, lineMode: nil)
        case "e":
            delegate.canvasDidSelectShortcutTool(.eraser, lineMode: nil)
        default:
            return false
        }

        if let norm = rawCursorNormalizedPoint {
            updateCursor(at: norm)
        }
        needsDisplay = true
        return true
    }

    @discardableResult
    func handleZOrderShortcut(flags: NSEvent.ModifierFlags, keyCode: UInt16, chars: String) -> Bool {
        guard let delegate, delegate.selectedItemID != nil, !isEditingText else { return false }
        guard flags.contains(.command), !flags.contains(.control), !flags.contains(.shift) else { return false }
        let isLeftBracket = (keyCode == 33 || chars == "[")
        let isRightBracket = (keyCode == 30 || chars == "]")
        guard isLeftBracket || isRightBracket else { return false }

        let hasOption = flags.contains(.option)
        let move: AnnotationZOrderMove
        if isLeftBracket {
            move = hasOption ? .toBack : .backward
        } else {
            move = hasOption ? .toFront : .forward
        }
        _ = delegate.canvasDidMoveSelectedItemZOrder(move)
        needsDisplay = true
        return true
    }

    @discardableResult
    func handleTabSelectionCycle(reverse: Bool) -> Bool {
        guard let delegate, !isEditingText, inProgressPolylinePoints.isEmpty, !delegate.document.items.isEmpty else {
            return false
        }
        let didSelect = delegate.canvasDidCycleSelection(reverse: reverse)
        if didSelect {
            needsDisplay = true
        }
        return didSelect
    }

    // MARK: - Private Helpers

    private func hitTestableTextItem(at imgPt: CGPoint) -> AnnotationItem? {
        guard let delegate else { return nil }
        // Prioritize currently selected text item if point is inside its padded bounds
        if let selID = delegate.selectedItemID,
           let selected = delegate.document.items.first(where: { $0.id == selID }),
           case .text = selected.payload,
           AnnotationGeometry.itemBoundsPoints(selected, imagePointSize: delegate.imagePointSize)
               .insetBy(dx: -6, dy: -6).contains(imgPt) {
            return selected
        }
        // Then check top-most text item at imgPt (even if a spotlight/unfilled rect sits above it)
        for item in delegate.document.items.reversed() {
            if case .text = item.payload,
               AnnotationGeometry.itemBoundsPoints(item, imagePointSize: delegate.imagePointSize)
                   .insetBy(dx: -5, dy: -5).contains(imgPt) {
                return item
            }
        }
        return nil
    }

    private func effectivePolylinePoint(for rawTarget: NormalizedPoint, shiftHeld: Bool) -> NormalizedPoint {
        guard shiftHeld, let anchor = inProgressPolylinePoints.last, let delegate else {
            return rawTarget
        }
        return AnnotationGeometry.snapPointTo45Degrees(
            from: anchor,
            to: rawTarget,
            imagePointSize: delegate.imagePointSize
        )
    }

    func beginSelectInteraction(at normPt: NormalizedPoint, optionHeld: Bool) {
        guard let delegate else { return }
        let clampedNorm = normPt.clamped()
        let imgPt = clampedNorm.cgPoint(in: delegate.imagePointSize)
        handleSelectMouseDown(imgPt: imgPt, normPt: clampedNorm, optionHeld: optionHeld)
    }

    private func handleSelectMouseDown(imgPt: CGPoint, normPt: NormalizedPoint, optionHeld: Bool) {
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
                cursor(for: handle, isDragging: true).set()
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
            if optionHeld {
                // Option-Drag (⌥+Drag): duplicate item in place with fresh UUID, select duplicate, and drag smoothly!
                let preDuplicateDoc = delegate.document
                delegate.canvasDidBeginUndoGroup()
                var clone = item
                clone.id = UUID()
                if case let .mosaicRect(rect, mode, strength, _) = clone.payload {
                    clone.payload = .mosaicRect(rect: rect, mode: mode, strength: strength, autoRedactionID: nil)
                }
                var workingDoc = preDuplicateDoc
                workingDoc.items.append(clone)
                let cloneIndex = workingDoc.items.count - 1
                delegate.canvasDidUpdateDocumentWithoutUndo(workingDoc)
                delegate.canvasDidSelectItem(clone.id)
                dragMode = .optionDuplicatingItem(
                    sourceItemIndex: hitIdx,
                    preDuplicateDoc: preDuplicateDoc,
                    cloneTemplate: clone,
                    cloneIndex: cloneIndex,
                    startNorm: normPt,
                    didMove: false
                )
                NSCursor.dragCopy.set()
                delegate.canvasDidRequestRefreshToolbar()
                needsDisplay = true
                return
            }

            delegate.canvasDidSelectItem(item.id)
            delegate.canvasDidBeginUndoGroup()
            dragMode = .movingItem(
                itemIndex: hitIdx,
                originalDoc: delegate.document,
                startNorm: normPt,
                didMove: false
            )
            NSCursor.closedHand.set()
            delegate.canvasDidRequestRefreshToolbar()
            needsDisplay = true
        } else {
            delegate.canvasDidSelectItem(nil)
            delegate.canvasDidRequestRefreshToolbar()
            needsDisplay = true
        }
    }

    private func updateCreationPreview(from start: NormalizedPoint, to end: NormalizedPoint, shiftHeld: Bool) {
        previewItem = makePreviewOrFinalItem(from: start, to: end, shiftHeld: shiftHeld, isFinal: false)
    }

    private func makeFinalItem(from start: NormalizedPoint, to end: NormalizedPoint, shiftHeld: Bool) -> AnnotationItem? {
        makePreviewOrFinalItem(from: start, to: end, shiftHeld: shiftHeld, isFinal: true)
    }

    private func makePreviewOrFinalItem(
        from start: NormalizedPoint,
        to end: NormalizedPoint,
        shiftHeld: Bool,
        isFinal: Bool
    ) -> AnnotationItem? {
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
            let rect = shiftHeld
                ? AnnotationGeometry.constrainedSquareRect(from: start, to: end, imagePointSize: imgSize)
                : NormalizedRect(from: start, to: end)
            return AnnotationItem(payload: .shape(
                kind: .rectangle,
                rect: rect,
                color: style.color,
                lineWidth: style.lineWidth,
                isFilled: style.isFilled,
                isRounded: style.isRounded
            ))
        case .ellipse:
            if isFinal && dragDistPts < 4 { return nil }
            let rect = shiftHeld
                ? AnnotationGeometry.constrainedSquareRect(from: start, to: end, imagePointSize: imgSize)
                : NormalizedRect(from: start, to: end)
            return AnnotationItem(payload: .shape(
                kind: .ellipse,
                rect: rect,
                color: style.color,
                lineWidth: style.lineWidth,
                isFilled: style.isFilled,
                isRounded: false
            ))
        case .spotlight:
            if isFinal && dragDistPts < 6 { return nil }
            let rect = shiftHeld
                ? AnnotationGeometry.constrainedSquareRect(from: start, to: end, imagePointSize: imgSize)
                : NormalizedRect(from: start, to: end)
            return AnnotationItem(payload: .spotlight(
                mode: style.spotlightMode,
                rect: rect,
                color: style.color,
                opacity: style.spotlightOpacity,
                isRounded: style.isRounded
            ))
        case .arrow:
            if isFinal && dragDistPts < 6 { return nil }
            let effectiveEnd = shiftHeld
                ? AnnotationGeometry.snapPointTo45Degrees(from: start, to: end, imagePointSize: imgSize)
                : end
            return AnnotationItem(payload: .arrow(
                start: start,
                end: effectiveEnd,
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
            let rect = shiftHeld
                ? AnnotationGeometry.constrainedSquareRect(from: start, to: end, imagePointSize: imgSize)
                : NormalizedRect(from: start, to: end)
            return AnnotationItem(payload: .mosaicRect(
                rect: rect,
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
                lensCenter = shiftHeld
                    ? AnnotationGeometry.snapPointTo45Degrees(from: start, to: end, imagePointSize: imgSize)
                    : end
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

    /// Converts a `4pt` on-screen snap radius into `imagePointSize` coordinates (defaulting to `4pt` when unmounted).
    private func effectiveSnapThresholdImagePoints() -> CGFloat {
        guard let delegate else { return 4.0 }
        if bounds.width > 1.0 && delegate.imagePointSize.width > 1.0 {
            let viewToImageScale = bounds.width / delegate.imagePointSize.width
            return 4.0 / max(viewToImageScale, 0.25)
        }
        return 4.0
    }

    private func cursor(for handle: AnnotationHandleKind, isDragging: Bool) -> NSCursor {
        switch handle {
        case .topLeft, .bottomRight:
            return Self.nwseResizeCursor
        case .topRight, .bottomLeft:
            return Self.neswResizeCursor
        case .magnifierSourceRadius, .magnifierLensRadius:
            return .resizeLeftRight
        case .magnifierSource, .magnifierLens:
            return isDragging ? .closedHand : .openHand
        case .start, .end, .vertex:
            return .crosshair
        case .move:
            return isDragging ? .closedHand : .openHand
        case .none:
            return .arrow
        }
    }

    private func updateCursor(at normPt: NormalizedPoint) {
        guard let delegate else { return }
        switch delegate.activeTool {
        case .select:
            let imgPt = normPt.cgPoint(in: delegate.imagePointSize)
            if let selID = delegate.selectedItemID,
               let item = delegate.document.items.first(where: { $0.id == selID }) {
                let hitHandle = AnnotationGeometry.hitTestHandle(
                    item: item,
                    at: imgPt,
                    imagePointSize: delegate.imagePointSize,
                    tolerance: max(9.0, 9.0 / max(currentUnitScale(), 0.25))
                )
                if hitHandle != .none {
                    cursor(for: hitHandle, isDragging: false).set()
                    return
                }
            }
            if AnnotationGeometry.hitTestItemIndex(
                in: delegate.document.items,
                at: imgPt,
                imagePointSize: delegate.imagePointSize,
                tolerance: max(8.0, 8.0 / max(currentUnitScale(), 0.25))
            ) != nil {
                if isOptionModifierActive {
                    NSCursor.dragCopy.set()
                } else {
                    NSCursor.openHand.set()
                }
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

    private static func makeDiagonalResizeCursor(nwse: Bool) -> NSCursor {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: false) { rect in
            guard let cg = NSGraphicsContext.current?.cgContext else { return false }
            cg.translateBy(x: rect.midX, y: rect.midY)
            cg.rotate(by: nwse ? -CGFloat.pi / 4 : CGFloat.pi / 4)
            let path = NSBezierPath()
            path.move(to: NSPoint(x: -6, y: 0))
            path.line(to: NSPoint(x: 6, y: 0))
            path.move(to: NSPoint(x: -3.5, y: 2.5))
            path.line(to: NSPoint(x: -6, y: 0))
            path.line(to: NSPoint(x: -3.5, y: -2.5))
            path.move(to: NSPoint(x: 3.5, y: 2.5))
            path.line(to: NSPoint(x: 6, y: 0))
            path.line(to: NSPoint(x: 3.5, y: -2.5))
            path.lineWidth = 2.8
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            NSColor.white.setStroke()
            path.stroke()
            path.lineWidth = 1.4
            NSColor.black.setStroke()
            path.stroke()
            return true
        }
        return NSCursor(image: image, hotSpot: NSPoint(x: 9, y: 9))
    }

    // MARK: - In-Place Text Editor (Zero-Jump Geometry & Full Chinese Pinyin IME Guard)

    private func editorContainerPadding(style: AnnotationToolStyle, unitScale: CGFloat) -> (padX: CGFloat, padY: CGFloat, corner: CGFloat) {
        if style.textPillBackground {
            let m = AnnotationGeometry.textPillMetrics(fontSize: CGFloat(style.fontSize), hasPillBackground: true)
            return (m.padX * unitScale, m.padY * unitScale, m.cornerRadius * unitScale)
        } else {
            return (6.0, 4.0, 6.0)
        }
    }

    private func styleTextEditorContainer(_ container: NSView, style: AnnotationToolStyle, unitScale: CGFloat) {
        let padding = editorContainerPadding(style: style, unitScale: unitScale)
        container.layer?.cornerRadius = padding.corner
        container.layer?.cornerCurve = .continuous
        container.layer?.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.92).cgColor
        container.layer?.borderWidth = 1.35

        if style.textPillBackground {
            let lum = 0.299 * style.color.red + 0.587 * style.color.green + 0.114 * style.color.blue
            container.layer?.backgroundColor = (lum > 0.6
                ? NSColor(calibratedWhite: 0.09, alpha: 0.80)
                : NSColor.white.withAlphaComponent(0.92)).cgColor
        } else {
            let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            container.layer?.backgroundColor = (isDark
                ? NSColor.black.withAlphaComponent(0.22)
                : NSColor.white.withAlphaComponent(0.26)).cgColor
        }
    }

    private func beginTextEditor(
        existingItemID: UUID?,
        origin: NormalizedPoint,
        initialText: String,
        style: AnnotationToolStyle,
        selectAllOnOpen: Bool
    ) {
        teardownTextEditor()
        guard let delegate else { return }

        let unitScale = currentUnitScale()
        let scaledSize = max(10.0, CGFloat(style.fontSize) * unitScale)

        // Clamp origin once on new-text creation near right/bottom edges so live NSTextView & committed CG text share the exact same origin
        let effectiveOrigin: NormalizedPoint
        if existingItemID == nil && bounds.width > 64 && bounds.height > 32 {
            let rawPt = origin.cgPoint(in: bounds.size)
            let clampedX = min(max(6.0, rawPt.x), max(6.0, bounds.width - max(56.0, scaledSize * 2.5)))
            let clampedY = min(max(4.0, rawPt.y), max(4.0, bounds.height - scaledSize * 1.4))
            effectiveOrigin = NormalizedPoint(cgPoint: CGPoint(x: clampedX, y: clampedY), in: bounds.size).clamped()
        } else {
            effectiveOrigin = origin
        }

        editingOriginNorm = effectiveOrigin
        editingStyle = style
        isEditingExistingText = (existingItemID != nil)
        delegate.canvasDidStartTextEdit(existingItemID: existingItemID, origin: effectiveOrigin, initialText: initialText, style: style)

        let container = NSView(frame: .zero)
        container.wantsLayer = true
        container.layer?.shadowColor = NSColor.black.cgColor
        container.layer?.shadowOpacity = 0.22
        container.layer?.shadowRadius = 6.0
        container.layer?.shadowOffset = CGSize(width: 0, height: 1.5)
        styleTextEditorContainer(container, style: style, unitScale: unitScale)

        let attrs = AnnotationGeometry.textAttributes(
            fontSize: scaledSize,
            isBold: style.isBold,
            color: style.color.nsColor
        )
        let tv = AnnotationInlineTextView(frame: .zero)
        tv.drawsBackground = false
        tv.isRichText = false
        tv.importsGraphics = false
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isEditable = true
        tv.isSelectable = true
        tv.allowsUndo = true
        tv.isHorizontallyResizable = false
        tv.isVerticallyResizable = true
        tv.textContainerInset = .zero
        tv.textContainer?.widthTracksTextView = true
        tv.textContainer?.lineFragmentPadding = 0
        tv.defaultParagraphStyle = attrs[.paragraphStyle] as? NSParagraphStyle
        tv.font = attrs[.font] as? NSFont
        tv.textColor = style.color.nsColor
        tv.insertionPointColor = style.color.nsColor
        tv.typingAttributes = attrs
        tv.string = initialText
        tv.delegate = self
        tv.onCommandReturnCommit = { [weak self] in
            self?.commitTextEditor()
        }

        container.addSubview(tv)
        addSubview(container)

        textContainerView = container
        activeTextView = tv
        resizeTextEditorToFit()
        window?.makeFirstResponder(tv)
        if selectAllOnOpen && !initialText.isEmpty {
            tv.setSelectedRange(NSRange(location: 0, length: initialText.utf16.count))
        } else {
            tv.setSelectedRange(NSRange(location: initialText.utf16.count, length: 0))
        }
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
              let origin = editingOriginNorm,
              let style = editingStyle else { return }
        let unitScale = currentUnitScale()
        let originPt = origin.cgPoint(in: bounds.size)
        let font = tv.font ?? NSFont.systemFont(ofSize: 18)
        styleTextEditorContainer(container, style: style, unitScale: unitScale)

        let maxTextWidth = max(48.0, bounds.width - originPt.x - 4.0 * unitScale)
        let rawText = tv.string
        let measureSample = rawText.isEmpty ? "输入文字" : (rawText.hasSuffix("\n") ? rawText + " " : rawText)
        let minWidth = max(ceil(font.pointSize * 3.4), 48.0)

        let layout = AnnotationGeometry.textOpticalPillRect(
            text: measureSample,
            originPt: originPt,
            fontSize: font.pointSize,
            isBold: style.isBold,
            hasPillBackground: true,
            maxTextWidth: maxTextWidth,
            minimumTextWidth: minWidth
        )

        // When pill background is off, keep compact symmetric focus padding; when pill is on, match optical pillRect 1:1!
        let containerFrame: CGRect
        if style.textPillBackground {
            containerFrame = layout.pillRect
        } else {
            let pad = editorContainerPadding(style: style, unitScale: unitScale)
            containerFrame = CGRect(
                x: originPt.x - pad.padX,
                y: layout.pillRect.minY + (AnnotationGeometry.textPillMetrics(fontSize: font.pointSize, hasPillBackground: true).padY - pad.padY),
                width: layout.textDrawRect.width + pad.padX * 2.0,
                height: layout.pillRect.height - (AnnotationGeometry.textPillMetrics(fontSize: font.pointSize, hasPillBackground: true).padY - pad.padY) * 2.0
            )
        }

        // Keep tv's glyph origin at EXACTLY `originPt` in canvas coordinates (`0.0pt` jump on commit!)
        container.frame = containerFrame
        tv.frame = CGRect(
            x: originPt.x - containerFrame.minX,
            y: originPt.y - containerFrame.minY,
            width: min(maxTextWidth, max(minWidth, layout.textDrawRect.width + 6.0)),
            height: layout.textDrawRect.height
        )
    }

    func textDidChange(_ notification: Notification) {
        resizeTextEditorToFit()
    }

    func textViewDidChangeSelection(_ notification: Notification) {
        // Resize while Pinyin IME marked text expands before final candidate commit
        if activeTextView?.hasMarkedText() == true {
            resizeTextEditorToFit()
        }
    }

    func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        // CRITICAL Chinese Pinyin IME guard: never intercept Return or ESC while marked text is active!
        if textView.hasMarkedText() || (textView as? AnnotationInlineTextView)?.hadMarkedTextAtKeyDown == true {
            return false
        }

        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            if !isEditingExistingText && textView.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                abortTextEditor()
            } else {
                commitTextEditor()
            }
            return true
        }

        // Option+Return or Shift+Return inserts a newline (`insertNewlineIgnoringFieldEditor:` or `insertLineBreak:`)
        if commandSelector == #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)) ||
           commandSelector == #selector(NSResponder.insertLineBreak(_:)) {
            textView.insertNewlineIgnoringFieldEditor(nil)
            return true
        }

        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            let flags = NSApp.currentEvent?.modifierFlags.intersection([.command, .shift, .option, .control]) ?? []
            if flags.contains(.shift) || flags.contains(.option) {
                textView.insertNewlineIgnoringFieldEditor(nil)
                return true
            }
            // Plain Return or Cmd+Return commits the annotation cleanly when not in IME composition!
            commitTextEditor()
            return true
        }

        return false
    }
}
