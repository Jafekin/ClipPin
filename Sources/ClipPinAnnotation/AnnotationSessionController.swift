import AppKit
import CoreGraphics
import CoreML
import Foundation
import Vision

public final class AnnotationSessionController: NSObject {
    // MARK: - Public Properties (Contract)

    public let canvasView: NSView
    public let toolbarView: NSView

    public var document: AnnotationDocument {
        didSet {
            guard document != oldValue else { return }
            if let selID = selectedItemID, !document.items.contains(where: { $0.id == selID }) {
                selectedItemID = nil
            }
            internalCanvasView.needsDisplay = true
            internalToolbarView.updateState()
        }
    }

    public var activeTool: AnnotationToolKind {
        didSet {
            guard activeTool != oldValue else { return }
            if internalCanvasView.isEditingText {
                internalCanvasView.commitTextEditor()
            }
            if internalCanvasView.isDrawingPolyline {
                _ = internalCanvasView.finishPolylineIfNeeded()
            }
            if activeTool != .select {
                selectedItemID = nil
            }
            if activeTool == .autoMosaic {
                ensureAutoMosaicDetection()
            }
            internalCanvasView.needsDisplay = true
            internalToolbarView.updateState()
        }
    }

    public var hasSelectedItem: Bool {
        selectedItemID != nil
    }

    // MARK: - Internal State

    private let internalCanvasView: AnnotationCanvasView
    private let internalToolbarView: AnnotationToolbarView
    private let styleStore: AnnotationStyleStore
    private let showCaptureActionsFlag: Bool
    private let actionCallbacks: AnnotationToolbarActionCallbacks

    private(set) var baseImage: CGImage
    private(set) var dpiScale: CGFloat
    private(set) var selectedItemID: UUID?
    private(set) var editingTextItemID: UUID?
    private var editingOriginalDocument: AnnotationDocument?

    private let annotationRenderer = AnnotationRenderer()
    private static let autoMosaicQueue = DispatchQueue(
        label: "com.clippin.annotation.automosaic",
        qos: .userInitiated
    )
    private var undoStack: [AnnotationDocument] = []
    private var redoStack: [AnnotationDocument] = []
    private var isDraggingUndoGroup = false
    private var lastSliderUndoTimestamp: TimeInterval = 0

    // Ephemeral session-only AutoMosaic OCR cache (cleared on updateBaseImage & deinit)
    private(set) var autoMosaicBoxes: [AutoMosaicTextBox] = []
    private var isDetectingAutoMosaic = false
    private var hasDetectedAutoMosaicForCurrentImage = false
    private var autoMosaicGeneration: Int = 0
    private var autoMosaicErrorText: String?

    private weak var attachedColorPanel: NSColorPanel?

    // MARK: - Init / Deinit

    public init(
        baseImage: CGImage,
        dpiScale: CGFloat,
        document: AnnotationDocument = AnnotationDocument(),
        showCaptureActions: Bool = true,
        callbacks: AnnotationToolbarActionCallbacks = .init()
    ) {
        self.baseImage = baseImage
        self.dpiScale = max(dpiScale, 1.0)
        self.document = document
        self.activeTool = .select
        self.showCaptureActionsFlag = showCaptureActions
        self.actionCallbacks = callbacks
        self.styleStore = AnnotationStyleStore.shared

        let initialPointSize = CGSize(
            width: CGFloat(baseImage.width) / max(dpiScale, 1.0),
            height: CGFloat(baseImage.height) / max(dpiScale, 1.0)
        )
        let canvas = AnnotationCanvasView(frame: CGRect(origin: .zero, size: initialPointSize))
        let toolbar = AnnotationToolbarView(frame: .zero)
        self.internalCanvasView = canvas
        self.internalToolbarView = toolbar
        self.canvasView = canvas
        self.toolbarView = toolbar

        super.init()

        canvas.delegate = self
        toolbar.delegate = self
        toolbar.rebuildAll()
        canvas.needsDisplay = true
    }

    deinit {
        annotationRenderer.clearCaches()
        autoMosaicBoxes.removeAll()
        if let panel = attachedColorPanel {
            panel.setTarget(nil)
            panel.setAction(nil)
        }
    }

    // MARK: - Public Methods (Contract)

    public func updateBaseImage(_ cgImage: CGImage, dpiScale: CGFloat) {
        baseImage = cgImage
        self.dpiScale = max(dpiScale, 1.0)
        annotationRenderer.clearCaches()

        // Invalidate ephemeral OCR cache so AutoMosaic re-runs against the updated image.
        autoMosaicGeneration &+= 1
        autoMosaicBoxes.removeAll()
        hasDetectedAutoMosaicForCurrentImage = false
        isDetectingAutoMosaic = false
        autoMosaicErrorText = nil

        if activeTool == .autoMosaic {
            ensureAutoMosaicDetection()
        }
        internalCanvasView.needsDisplay = true
        internalToolbarView.updateState()
    }

    public func deselectOrStepBack() -> Bool {
        if internalCanvasView.isEditingText {
            internalCanvasView.commitTextEditor()
            return true
        }
        if internalCanvasView.isDrawingPolyline {
            _ = internalCanvasView.finishPolylineIfNeeded()
            return true
        }
        if selectedItemID != nil {
            selectedItemID = nil
            internalCanvasView.needsDisplay = true
            internalToolbarView.updateState()
            return true
        }
        if activeTool != .select {
            activeTool = .select
            return true
        }
        return false
    }

    public func undo() {
        if internalCanvasView.isEditingText {
            internalCanvasView.abortTextEditor()
        }
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(document)
        document = previous
    }

    public func redo() {
        if internalCanvasView.isEditingText {
            internalCanvasView.abortTextEditor()
        }
        guard let next = redoStack.popLast() else { return }
        undoStack.append(document)
        document = next
    }

    public func renderCompositeCGImage() -> CGImage {
        if internalCanvasView.isEditingText {
            internalCanvasView.commitTextEditor()
        }
        if internalCanvasView.isDrawingPolyline {
            _ = internalCanvasView.finishPolylineIfNeeded()
        }
        return annotationRenderer.renderCompositeCGImage(
            baseImage: baseImage,
            dpiScale: dpiScale,
            document: document
        )
    }

    // MARK: - Internal Helpers

    var imagePointSize: CGSize {
        CGSize(
            width: CGFloat(baseImage.width) / max(dpiScale, 1.0),
            height: CGFloat(baseImage.height) / max(dpiScale, 1.0)
        )
    }

    var selectedItem: AnnotationItem? {
        guard let selID = selectedItemID else { return nil }
        return document.items.first(where: { $0.id == selID })
    }

    var autoMosaicRedactedIDs: Set<String> {
        var ids = Set<String>()
        for item in document.items {
            if case let .mosaicRect(_, _, _, autoID) = item.payload, let autoID {
                ids.insert(autoID)
            }
        }
        return ids
    }

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }

    private func commitDocument(_ newDocument: AnnotationDocument) {
        guard newDocument != document else { return }
        undoStack.append(document)
        redoStack.removeAll()
        document = newDocument
    }

    private func styleToolKey(for tool: AnnotationToolKind, selectedItem: AnnotationItem?) -> AnnotationToolKind {
        if tool == .select, let item = selectedItem {
            switch item.payload {
            case let .shape(kind, _, _, _, _, _):
                return kind == .ellipse ? .ellipse : .rectangle
            case .spotlight: return .spotlight
            case .arrow: return .arrow
            case .polyline: return .polyline
            case let .stroke(_, isMarker, _, _): return isMarker ? .marker : .pencil
            case .magnifier: return .magnifier
            case .text: return .text
            case .serial: return .serial
            case .mosaicRect: return .mosaicRect
            case .mosaicBrush: return .mosaicBrush
            }
        }
        return tool
    }

    var currentStyle: AnnotationToolStyle {
        if activeTool == .select, let item = selectedItem {
            var s = styleStore.style(for: styleToolKey(for: .select, selectedItem: item))
            switch item.payload {
            case let .shape(_, _, color, lw, isFilled, isRounded):
                s.color = color; s.lineWidth = lw; s.isFilled = isFilled; s.isRounded = isRounded
            case let .spotlight(mode, _, color, opacity, isRounded):
                s.spotlightMode = mode; s.color = color; s.spotlightOpacity = opacity; s.isRounded = isRounded
            case let .arrow(_, _, color, lw, hasHead):
                s.color = color; s.lineWidth = lw; s.arrowHasHead = hasHead
            case let .polyline(_, color, lw, hasHead):
                s.color = color; s.lineWidth = lw; s.polylineHasHead = hasHead
            case let .stroke(_, _, color, lw):
                s.color = color; s.lineWidth = lw
            case let .magnifier(_, _, _, _, zoom, shape, borderColor, borderWidth):
                s.magnifierZoom = zoom; s.magnifierShape = shape; s.color = borderColor; s.lineWidth = borderWidth
            case let .text(_, _, fs, isBold, color, hasPill):
                s.fontSize = fs; s.isBold = isBold; s.color = color; s.textPillBackground = hasPill
            case let .serial(_, _, radius, color, isFilled):
                s.serialRadius = radius; s.color = color; s.serialFilled = isFilled
            case let .mosaicRect(_, mode, strength, _):
                s.mosaicMode = mode; s.mosaicStrength = strength
            case let .mosaicBrush(_, mode, strength, width):
                s.mosaicMode = mode; s.mosaicStrength = strength; s.mosaicBrushWidth = width
            }
            return s
        }
        return styleStore.style(for: activeTool)
    }

    private func applyStyleMutation(_ mutate: (inout AnnotationToolStyle) -> Void) {
        let key = styleToolKey(for: activeTool, selectedItem: selectedItem)
        let updated = styleStore.update(for: key, mutate)

        // Keep AutoMosaic/MosaicRect/MosaicBrush filter mode & strength in sync if convenient.
        if activeTool == .mosaicRect || activeTool == .mosaicBrush || activeTool == .autoMosaic {
            styleStore.setStyle(updated, for: activeTool)
        }

        // Live-update open text editor if editing text
        if internalCanvasView.isEditingText {
            internalCanvasView.refreshTextEditorStyle(updated)
        }

        // Live-update watermark when watermark tool is active
        if activeTool == .watermark {
            recordDebouncedUndoIfNeeded()
            var doc = document
            var wm = doc.watermark ?? AnnotationWatermark()
            wm.text = updated.watermarkText
            wm.opacity = updated.watermarkOpacity
            wm.fontSize = updated.watermarkFontSize
            wm.rotationDegrees = updated.watermarkRotation
            wm.color = updated.color
            doc.watermark = wm
            document = doc
            return
        }

        // Live-update selected item when one is selected
        if let selID = selectedItemID,
           let idx = document.items.firstIndex(where: { $0.id == selID }) {
            recordDebouncedUndoIfNeeded()
            var doc = document
            var item = doc.items[idx]
            switch item.payload {
            case let .shape(kind, rect, _, _, _, _):
                item.payload = .shape(kind: kind, rect: rect, color: updated.color, lineWidth: updated.lineWidth, isFilled: updated.isFilled, isRounded: updated.isRounded)
            case let .spotlight(mode, rect, _, _, _):
                item.payload = .spotlight(mode: mode, rect: rect, color: updated.color, opacity: updated.spotlightOpacity, isRounded: updated.isRounded)
            case let .arrow(start, end, _, _, _):
                item.payload = .arrow(start: start, end: end, color: updated.color, lineWidth: updated.lineWidth, hasArrowhead: updated.arrowHasHead)
            case let .polyline(points, _, _, _):
                item.payload = .polyline(points: points, color: updated.color, lineWidth: updated.lineWidth, hasArrowhead: updated.polylineHasHead)
            case let .stroke(points, isMarker, _, _):
                item.payload = .stroke(points: points, isMarker: isMarker, color: updated.color, lineWidth: updated.lineWidth)
            case let .magnifier(src, srcR, lens, _, _, _, _, borderWidth):
                let newLensR = min(max(srcR * updated.magnifierZoom * 0.72, 0.08), 0.35)
                item.payload = .magnifier(
                    sourceCenter: src,
                    sourceRadiusRatio: srcR,
                    lensCenter: lens,
                    lensRadiusRatio: newLensR,
                    zoom: updated.magnifierZoom,
                    shape: updated.magnifierShape,
                    borderColor: updated.color,
                    borderWidth: borderWidth
                )
            case let .text(origin, text, _, _, _, _):
                item.payload = .text(origin: origin, text: text, fontSize: updated.fontSize, isBold: updated.isBold, color: updated.color, hasPillBackground: updated.textPillBackground)
            case let .serial(center, number, _, _, _):
                item.payload = .serial(center: center, number: number, radiusPoints: updated.serialRadius, color: updated.color, isFilled: updated.serialFilled)
            case let .mosaicRect(rect, _, _, autoID):
                item.payload = .mosaicRect(rect: rect, mode: updated.mosaicMode, strength: updated.mosaicStrength, autoRedactionID: autoID)
            case let .mosaicBrush(points, _, _, _):
                item.payload = .mosaicBrush(points: points, mode: updated.mosaicMode, strength: updated.mosaicStrength, brushWidth: updated.mosaicBrushWidth)
            }
            doc.items[idx] = item
            document = doc
            return
        }

        internalCanvasView.needsDisplay = true
        internalToolbarView.updateState()
    }

    private func recordDebouncedUndoIfNeeded() {
        let now = ProcessInfo.processInfo.systemUptime
        if now - lastSliderUndoTimestamp > 0.55 {
            undoStack.append(document)
            redoStack.removeAll()
        }
        lastSliderUndoTimestamp = now
    }

    // MARK: - Ephemeral Vision AutoMosaic

    private static func preferLowLatencyComputeDevice(for request: VNRequest) {
        guard let stageDevices = try? request.supportedComputeStageDevices else {
            return
        }
        // Prefer GPU over ANE (fallback to CPU) to avoid stalled ANE E5 compilation
        // seen on macOS 27.x while keeping sub-second accurate CJK+Latin OCR.
        for (stage, devices) in stageDevices {
            if let gpu = devices.first(where: {
                if case .gpu = $0 { return true }
                return false
            }) {
                request.setComputeDevice(gpu, for: stage)
            } else if let cpu = devices.first(where: {
                if case .cpu = $0 { return true }
                return false
            }) {
                request.setComputeDevice(cpu, for: stage)
            }
        }
    }

    static func detectAutoMosaicBoxes(in image: CGImage) -> (boxes: [AutoMosaicTextBox], error: String?) {
        var detectedBoxes: [AutoMosaicTextBox] = []
        var errMsg: String?

        autoreleasepool {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US"]
            request.usesLanguageCorrection = true
            preferLowLatencyComputeDevice(for: request)

            let handler = VNImageRequestHandler(cgImage: image, options: [:])
            do {
                try handler.perform([request])
                let observations = request.results ?? []
                for (idx, obs) in observations.enumerated() {
                    guard let top = obs.topCandidates(1).first,
                          !top.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                        continue
                    }
                    let bb = obs.boundingBox
                    // Vision boundingBox uses bottom-left origin; flip Y for top-left NormalizedRect.
                    let normRect = NormalizedRect(
                        x: Double(bb.origin.x),
                        y: Double(1.0 - (bb.origin.y + bb.size.height)),
                        width: Double(bb.size.width),
                        height: Double(bb.size.height)
                    ).clampedToUnit()
                    let id = "ocr-\(idx)-\(Int((normRect.x * 1000).rounded()))-\(Int((normRect.y * 1000).rounded()))"
                    detectedBoxes.append(AutoMosaicTextBox(id: id, rect: normRect, text: top.string))
                }
            } catch {
                errMsg = error.localizedDescription
            }
        }
        return (detectedBoxes, errMsg)
    }

    func setAutoMosaicBoxesForTesting(_ boxes: [AutoMosaicTextBox]) {
        autoMosaicBoxes = boxes
        hasDetectedAutoMosaicForCurrentImage = true
    }

    private func ensureAutoMosaicDetection() {
        guard !hasDetectedAutoMosaicForCurrentImage, !isDetectingAutoMosaic else { return }
        isDetectingAutoMosaic = true
        autoMosaicErrorText = nil
        let generation = autoMosaicGeneration
        let imageSnapshot = baseImage
        internalToolbarView.updateState()

        Self.autoMosaicQueue.async { [weak self] in
            let result = Self.detectAutoMosaicBoxes(in: imageSnapshot)

            DispatchQueue.main.async {
                guard let self, self.autoMosaicGeneration == generation else { return }
                self.autoMosaicBoxes = result.boxes
                self.isDetectingAutoMosaic = false
                self.hasDetectedAutoMosaicForCurrentImage = true
                self.autoMosaicErrorText = result.error
                self.internalCanvasView.needsDisplay = true
                self.internalToolbarView.updateState()
            }
        }
    }

    @objc private func handleColorPanelColorChanged(_ panel: NSColorPanel) {
        let color = AnnotationColor(nsColor: panel.color)
        applyStyleMutation { $0.color = color }
    }
}

// MARK: - AnnotationCanvasDelegate

extension AnnotationSessionController: AnnotationCanvasDelegate {
    var renderer: AnnotationRenderer { annotationRenderer }

    func canvasDidRequestCommitDocument(_ newDocument: AnnotationDocument) {
        commitDocument(newDocument)
    }

    func canvasDidSelectItem(_ itemID: UUID?) {
        selectedItemID = itemID
        internalCanvasView.needsDisplay = true
        internalToolbarView.updateState()
    }

    func canvasDidToggleAutoMosaicBox(_ box: AutoMosaicTextBox, forceAdd: Bool) {
        let style = styleStore.style(for: .autoMosaic)
        var doc = document
        if let existingIdx = doc.items.firstIndex(where: {
            if case let .mosaicRect(_, _, _, autoID) = $0.payload { return autoID == box.id }
            return false
        }) {
            if !forceAdd {
                doc.items.remove(at: existingIdx)
                document = doc
            }
            return
        }
        let expanded = NormalizedRect(
            x: box.rect.x - 0.004,
            y: box.rect.y - 0.003,
            width: box.rect.width + 0.008,
            height: box.rect.height + 0.006
        ).clampedToUnit()
        doc.items.append(AnnotationItem(payload: .mosaicRect(
            rect: expanded,
            mode: style.mosaicMode,
            strength: style.mosaicStrength,
            autoRedactionID: box.id
        )))
        document = doc
    }

    func canvasDidBeginUndoGroup() {
        isDraggingUndoGroup = true
        undoStack.append(document)
        redoStack.removeAll()
    }

    func canvasDidUpdateDocumentWithoutUndo(_ newDocument: AnnotationDocument) {
        document = newDocument
    }

    func canvasDidCancelEmptyUndoGroup() {
        if isDraggingUndoGroup {
            _ = undoStack.popLast()
            isDraggingUndoGroup = false
            internalToolbarView.updateState()
        }
    }

    func canvasDidTriggerUndo() { undo() }
    func canvasDidTriggerRedo() { redo() }
    func canvasDidPressEscape() { _ = deselectOrStepBack() }

    func canvasDidStartTextEdit(existingItemID: UUID?, origin: NormalizedPoint, initialText: String, style: AnnotationToolStyle) {
        editingTextItemID = existingItemID
        editingOriginalDocument = document
        selectedItemID = existingItemID
        internalToolbarView.updateState()
    }

    func canvasDidFinishTextEdit(text: String, origin: NormalizedPoint, style: AnnotationToolStyle) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let existingID = editingTextItemID
        let origDoc = editingOriginalDocument
        editingTextItemID = nil
        editingOriginalDocument = nil

        var doc = origDoc ?? document
        if let existingID, let idx = doc.items.firstIndex(where: { $0.id == existingID }) {
            if trimmed.isEmpty {
                doc.items.remove(at: idx)
                selectedItemID = nil
            } else {
                doc.items[idx].payload = .text(
                    origin: origin,
                    text: text,
                    fontSize: style.fontSize,
                    isBold: style.isBold,
                    color: style.color,
                    hasPillBackground: style.textPillBackground
                )
                selectedItemID = existingID
            }
            commitDocument(doc)
        } else if !trimmed.isEmpty {
            let newItem = AnnotationItem(payload: .text(
                origin: origin,
                text: text,
                fontSize: style.fontSize,
                isBold: style.isBold,
                color: style.color,
                hasPillBackground: style.textPillBackground
            ))
            doc.items.append(newItem)
            selectedItemID = newItem.id
            commitDocument(doc)
        }

        internalCanvasView.needsDisplay = true
        internalToolbarView.updateState()
    }

    func canvasDidCancelTextEdit() {
        editingTextItemID = nil
        editingOriginalDocument = nil
        internalCanvasView.needsDisplay = true
        internalToolbarView.updateState()
    }

    func canvasDidChangePolylineState(isDrawing: Bool) {
        internalToolbarView.updateState()
    }

    func canvasDidRequestRefreshToolbar() {
        internalToolbarView.updateState()
    }
}

// MARK: - AnnotationToolbarDelegate

extension AnnotationSessionController: AnnotationToolbarDelegate {
    var showCaptureActions: Bool { showCaptureActionsFlag }
    var callbacks: AnnotationToolbarActionCallbacks { actionCallbacks }
    var isDrawingPolyline: Bool { internalCanvasView.isDrawingPolyline }
    var autoMosaicBoxCount: Int { autoMosaicBoxes.count }

    var autoMosaicStatusText: String {
        if isDetectingAutoMosaic {
            return "正在识别文字…"
        }
        if let autoMosaicErrorText, !autoMosaicErrorText.isEmpty {
            return "识别失败"
        }
        if hasDetectedAutoMosaicForCurrentImage {
            return autoMosaicBoxes.isEmpty ? "未检测到文字" : "检测到 \(autoMosaicBoxes.count) 处文字"
        }
        return "待识别"
    }

    func toolbarDidSelectTool(_ tool: AnnotationToolKind) {
        activeTool = tool
    }

    func toolbarDidUpdateStyle(_ mutate: (inout AnnotationToolStyle) -> Void) {
        applyStyleMutation(mutate)
    }

    func toolbarDidClickUndo() { undo() }
    func toolbarDidClickRedo() { redo() }

    func toolbarDidClickFinishPolyline() {
        _ = internalCanvasView.finishPolylineIfNeeded()
    }

    func toolbarDidClickAutoMosaicAll() {
        guard !autoMosaicBoxes.isEmpty else { return }
        let style = styleStore.style(for: .autoMosaic)
        let existingIDs = autoMosaicRedactedIDs
        var doc = document
        var addedAny = false
        for box in autoMosaicBoxes where !existingIDs.contains(box.id) {
            let expanded = NormalizedRect(
                x: box.rect.x - 0.004,
                y: box.rect.y - 0.003,
                width: box.rect.width + 0.008,
                height: box.rect.height + 0.006
            ).clampedToUnit()
            doc.items.append(AnnotationItem(payload: .mosaicRect(
                rect: expanded,
                mode: style.mosaicMode,
                strength: style.mosaicStrength,
                autoRedactionID: box.id
            )))
            addedAny = true
        }
        if addedAny {
            commitDocument(doc)
        }
    }

    func toolbarDidClickDeleteSelected() {
        guard let selID = selectedItemID,
              let idx = document.items.firstIndex(where: { $0.id == selID }) else { return }
        var doc = document
        doc.items.remove(at: idx)
        selectedItemID = nil
        commitDocument(doc)
    }

    func toolbarDidAdjustSerialNextNumber(delta: Int) {
        var doc = document
        doc.serialNextNumber = max(1, doc.serialNextNumber + delta)
        document = doc
    }

    func toolbarDidToggleWatermarkEnabled(_ enabled: Bool) {
        let style = styleStore.style(for: .watermark)
        var doc = document
        var wm = doc.watermark ?? AnnotationWatermark(
            isEnabled: enabled,
            text: style.watermarkText,
            color: style.color,
            opacity: style.watermarkOpacity,
            fontSize: style.watermarkFontSize,
            rotationDegrees: style.watermarkRotation
        )
        wm.isEnabled = enabled
        if wm.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            wm.text = style.watermarkText
        }
        doc.watermark = wm
        commitDocument(doc)
    }

    func toolbarDidChangeWatermarkText(_ text: String) {
        let style = styleStore.update(for: .watermark) { $0.watermarkText = text }
        var doc = document
        var wm = doc.watermark ?? AnnotationWatermark(
            isEnabled: true,
            text: text,
            color: style.color,
            opacity: style.watermarkOpacity,
            fontSize: style.watermarkFontSize,
            rotationDegrees: style.watermarkRotation
        )
        wm.text = text
        doc.watermark = wm
        recordDebouncedUndoIfNeeded()
        document = doc
    }

    func toolbarDidRequestColorPanel(from sender: NSButton) {
        let panel = NSColorPanel.shared
        panel.color = currentStyle.color.nsColor
        panel.showsAlpha = false
        panel.setTarget(self)
        panel.setAction(#selector(handleColorPanelColorChanged(_:)))
        attachedColorPanel = panel
        panel.makeKeyAndOrderFront(sender)
    }

    func toolbarDidChangeLayout() {
        // Hosts can observe intrinsicContentSize or frame size changes as needed.
    }
}
