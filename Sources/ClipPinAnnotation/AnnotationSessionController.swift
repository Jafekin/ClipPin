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
    private var lastNudgedItemID: UUID?
    private var lastNudgeTimestamp: TimeInterval = -10
    private let nudgeCoalesceInterval: TimeInterval = 0.40

    // Ephemeral session-only AutoMosaic OCR cache (cleared on updateBaseImage & deinit)
    private(set) var autoMosaicBoxes: [AutoMosaicTextBox] = []
    private var isDetectingAutoMosaic = false
    private var hasDetectedAutoMosaicForCurrentImage = false
    private var autoMosaicGeneration: Int = 0
    private var autoMosaicErrorText: String?

    private static var activeColorPanelOwnerID: ObjectIdentifier?
    private(set) var didOpenSharedColorPanel = false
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
        detachSharedColorPanel(orderOut: true)
    }

    /// Detaches `NSColorPanel.shared` target/action if still bound to this session, restores `.floating`
    /// window level, and calls `orderOut(nil)` when this session opened the shared color panel so an
    /// orphaned color wheel never lingers on the desktop after screenshot or pin editing ends.
    public func detachSharedColorPanel(orderOut: Bool = true) {
        let wasOpenedByThisSession = didOpenSharedColorPanel
        let panel = attachedColorPanel ?? ((wasOpenedByThisSession && NSColorPanel.sharedColorPanelExists) ? NSColorPanel.shared : nil)
        didOpenSharedColorPanel = false
        attachedColorPanel = nil

        let myID = ObjectIdentifier(self)
        let wasOwner = (Self.activeColorPanelOwnerID == myID)
        if wasOwner {
            Self.activeColorPanelOwnerID = nil
        }
        guard let panel else { return }

        let currentTargetObj = Self.currentTarget(of: panel)
        let targetMatchesSelf = (currentTargetObj === self) || (currentTargetObj == nil && wasOwner)
        if targetMatchesSelf {
            panel.setTarget(nil)
            panel.setAction(nil)
            if wasOpenedByThisSession {
                if panel.level.rawValue > NSWindow.Level.floating.rawValue {
                    panel.level = .floating
                }
                if orderOut {
                    panel.orderOut(nil)
                }
            }
        }
    }

    static func currentTarget(of panel: NSColorPanel) -> AnyObject? {
        let sel = Selector(("target"))
        guard panel.responds(to: sel) else { return nil }
        return panel.perform(sel)?.takeUnretainedValue()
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
            // If Chinese Pinyin IME marked text is currently active, cancel only the marked composition!
            if internalCanvasView.discardMarkedTextIfNeeded() {
                return true
            }
            internalCanvasView.commitTextEditor()
            return true
        }
        if internalCanvasView.isDrawingPolyline {
            _ = internalCanvasView.finishPolylineIfNeeded()
            return true
        }
        if didOpenSharedColorPanel, let panel = attachedColorPanel, panel.isVisible {
            detachSharedColorPanel(orderOut: true)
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
        if didOpenSharedColorPanel {
            detachSharedColorPanel(orderOut: true)
        }
        return false
    }

    public func undo() {
        if internalCanvasView.isEditingText {
            internalCanvasView.abortTextEditor()
        }
        lastNudgedItemID = nil
        lastNudgeTimestamp = -10
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(document)
        document = previous
    }

    public func redo() {
        if internalCanvasView.isEditingText {
            internalCanvasView.abortTextEditor()
        }
        lastNudgedItemID = nil
        lastNudgeTimestamp = -10
        guard let next = redoStack.popLast() else { return }
        undoStack.append(document)
        document = next
    }

    @discardableResult
    public func deleteSelectedItem() -> Bool {
        guard let selID = selectedItemID,
              let idx = document.items.firstIndex(where: { $0.id == selID }) else { return false }
        var doc = document
        doc.items.remove(at: idx)
        selectedItemID = nil
        commitDocument(doc)
        return true
    }

    @discardableResult
    public func duplicateSelectedItem() -> AnnotationItem? {
        guard let selID = selectedItemID,
              let original = document.items.first(where: { $0.id == selID }) else {
            return nil
        }
        let duplicated = AnnotationGeometry.duplicating(
            original,
            imagePointSize: imagePointSize
        )
        var doc = document
        doc.items.append(duplicated)
        commitDocument(doc)
        selectedItemID = duplicated.id
        internalCanvasView.needsDisplay = true
        internalToolbarView.updateState()
        return duplicated
    }

    /// Batch-applies Auto-Mosaic redaction to all detected OCR text boxes not yet `>= 85%` covered
    /// by an existing `.mosaicRect` item, committing all newly added boxes in a single `⌘Z` undo step.
    /// Returns the number of newly added `.mosaicRect` items (`0` on repeated idempotent calls).
    @discardableResult
    public func applyAutoMosaicAll(coverageThreshold: Double = 0.85) -> Int {
        guard !autoMosaicBoxes.isEmpty else { return 0 }
        let style = styleStore.style(for: .autoMosaic)
        var doc = document
        var explicitIDs = Set<String>()
        var activeMosaicRects: [NormalizedRect] = []
        for item in doc.items {
            if case let .mosaicRect(rect, _, _, autoID) = item.payload {
                activeMosaicRects.append(rect.standardized)
                if let autoID {
                    explicitIDs.insert(autoID)
                }
            }
        }

        var addedCount = 0
        for box in autoMosaicBoxes {
            if explicitIDs.contains(box.id) {
                continue
            }
            if AnnotationGeometry.rectCoverageRatio(of: box.rect, by: activeMosaicRects) >= coverageThreshold {
                continue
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
            explicitIDs.insert(box.id)
            activeMosaicRects.append(expanded)
            addedCount += 1
        }

        if addedCount > 0 {
            commitDocument(doc)
        }
        return addedCount
    }

    /// Nudges the currently selected annotation item by exact native pixel deltas (`1px` or `10px`),
    /// coalescing consecutive rapid arrow nudges of the same item within ~`0.4s` into a single `⌘Z` undo step.
    @discardableResult
    public func nudgeSelectedItem(
        dxPixels: CGFloat,
        dyPixels: CGFloat,
        timestamp: TimeInterval = ProcessInfo.processInfo.systemUptime
    ) -> Bool {
        guard let selID = selectedItemID,
              let idx = document.items.firstIndex(where: { $0.id == selID }) else {
            return false
        }
        let original = document.items[idx]
        let nudged = AnnotationGeometry.nudging(
            original,
            dxPixels: dxPixels,
            dyPixels: dyPixels,
            imagePointSize: imagePointSize,
            dpiScale: dpiScale
        )
        guard nudged != original else { return false }

        let shouldCoalesce = (lastNudgedItemID == selID)
            && (timestamp - lastNudgeTimestamp <= nudgeCoalesceInterval)
            && !undoStack.isEmpty
        if !shouldCoalesce {
            undoStack.append(document)
            redoStack.removeAll()
        }
        lastNudgedItemID = selID
        lastNudgeTimestamp = timestamp

        var doc = document
        doc.items[idx] = nudged
        document = doc
        return true
    }

    /// Moves the currently selected annotation item's z-order (`⌘[`, `⌘]`, `⌥⌘[`, `⌥⌘]`) with undo registration.
    @discardableResult
    public func moveSelectedItemZOrder(_ move: AnnotationZOrderMove) -> Bool {
        guard let selID = selectedItemID,
              let idx = document.items.firstIndex(where: { $0.id == selID }),
              document.items.count >= 2 else {
            return false
        }
        var items = document.items
        switch move {
        case .backward:
            guard idx > 0 else { return false }
            items.swapAt(idx, idx - 1)
        case .forward:
            guard idx < items.count - 1 else { return false }
            items.swapAt(idx, idx + 1)
        case .toBack:
            guard idx > 0 else { return false }
            let item = items.remove(at: idx)
            items.insert(item, at: 0)
        case .toFront:
            guard idx < items.count - 1 else { return false }
            let item = items.remove(at: idx)
            items.append(item)
        }
        var doc = document
        doc.items = items
        commitDocument(doc)
        selectedItemID = selID
        internalCanvasView.needsDisplay = true
        internalToolbarView.updateState()
        return true
    }

    /// Cycles selection forward (`Tab`, `reverse == false`, starting from first) or backward (`⇧Tab`,
    /// `reverse == true`, starting from last) through `document.items`, wrapping around cleanly.
    @discardableResult
    public func selectAdjacentItem(reverse: Bool) -> UUID? {
        guard !internalCanvasView.isEditingText,
              !internalCanvasView.isDrawingPolyline,
              !document.items.isEmpty else {
            return nil
        }
        if activeTool != .select {
            activeTool = .select
        }
        let count = document.items.count
        let nextIndex: Int
        if let selID = selectedItemID,
           let curIdx = document.items.firstIndex(where: { $0.id == selID }) {
            nextIndex = reverse ? ((curIdx - 1 + count) % count) : ((curIdx + 1) % count)
        } else {
            nextIndex = reverse ? (count - 1) : 0
        }
        let targetID = document.items[nextIndex].id
        selectedItemID = targetID
        internalCanvasView.needsDisplay = true
        internalToolbarView.updateState()
        return targetID
    }

    /// Adjusts active stroke width, font size, serial badge radius, or mosaic strength via `[` / `]`.
    public func adjustActiveSize(deltaSteps: Int) {
        guard deltaSteps != 0 else { return }
        let stepSign = Double(deltaSteps)
        let targetTool = styleToolKey(for: activeTool, selectedItem: selectedItem)

        switch targetTool {
        case .text:
            applyStyleMutation { $0.fontSize = min(max($0.fontSize + stepSign * 2.0, 10.0), 72.0) }
        case .watermark:
            applyStyleMutation { $0.watermarkFontSize = min(max($0.watermarkFontSize + stepSign * 2.0, 12.0), 64.0) }
        case .serial:
            applyStyleMutation { $0.serialRadius = min(max($0.serialRadius + stepSign * 1.5, 9.0), 36.0) }
        case .mosaicBrush:
            applyStyleMutation { $0.mosaicBrushWidth = min(max($0.mosaicBrushWidth + stepSign * 3.0, 8.0), 56.0) }
        case .mosaicRect, .autoMosaic:
            applyStyleMutation { $0.mosaicStrength = min(max($0.mosaicStrength + stepSign * 2.0, 4.0), 44.0) }
        case .spotlight:
            applyStyleMutation { $0.spotlightOpacity = min(max($0.spotlightOpacity + stepSign * 0.06, 0.15), 0.85) }
        case .marker:
            applyStyleMutation { $0.lineWidth = min(max($0.lineWidth + stepSign * 2.0, 4.0), 36.0) }
        case .rectangle, .ellipse, .arrow, .polyline, .pencil, .magnifier:
            applyStyleMutation { $0.lineWidth = min(max($0.lineWidth + stepSign * 1.0, 1.0), 24.0) }
        case .select, .eraser:
            break
        }
    }

    public func committedDocument() -> AnnotationDocument {
        if internalCanvasView.isEditingText {
            internalCanvasView.commitTextEditor()
        }
        if internalCanvasView.isDrawingPolyline {
            _ = internalCanvasView.finishPolylineIfNeeded()
        }
        return document
    }

    public func renderCompositeCGImage() -> CGImage {
        return annotationRenderer.renderCompositeCGImage(
            baseImage: baseImage,
            dpiScale: dpiScale,
            document: committedDocument()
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
        var mosaicRects: [NormalizedRect] = []
        for item in document.items {
            if case let .mosaicRect(rect, _, _, autoID) = item.payload {
                mosaicRects.append(rect.standardized)
                if let autoID {
                    ids.insert(autoID)
                }
            }
        }
        if !mosaicRects.isEmpty {
            for box in autoMosaicBoxes where !ids.contains(box.id) {
                if AnnotationGeometry.rectCoverageRatio(of: box.rect, by: mosaicRects) >= 0.85 {
                    ids.insert(box.id)
                }
            }
        }
        return ids
    }

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }

    private func commitDocument(_ newDocument: AnnotationDocument) {
        guard newDocument != document else { return }
        lastNudgedItemID = nil
        lastNudgeTimestamp = -10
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
            case let .magnifier(src, srcR, lens, _, _, _, _, _):
                let newLensR = min(max(srcR * updated.magnifierZoom * 0.72, 0.08), 0.35)
                item.payload = .magnifier(
                    sourceCenter: src,
                    sourceRadiusRatio: srcR,
                    lensCenter: lens,
                    lensRadiusRatio: newLensR,
                    zoom: updated.magnifierZoom,
                    shape: updated.magnifierShape,
                    borderColor: updated.color,
                    borderWidth: updated.lineWidth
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

    static func resolvedColorPanelLevel(for senderWindow: NSWindow?) -> NSWindow.Level {
        let senderRaw = senderWindow?.level.rawValue ?? 0
        return NSWindow.Level(rawValue: max(senderRaw + 1, NSWindow.Level.floating.rawValue))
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
        let existingRects: [NormalizedRect] = doc.items.compactMap {
            if case let .mosaicRect(r, _, _, _) = $0.payload { return r.standardized }
            return nil
        }
        if forceAdd && AnnotationGeometry.rectCoverageRatio(of: box.rect, by: existingRects) >= 0.85 {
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
        lastNudgedItemID = nil
        lastNudgeTimestamp = -10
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

    func canvasDidFinishUndoGroup() {
        isDraggingUndoGroup = false
        internalToolbarView.updateState()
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

    func canvasDidSelectShortcutTool(_ tool: AnnotationToolKind, lineMode: Bool?) {
        if let lineMode, tool == .arrow {
            _ = styleStore.update(for: .arrow) { $0.arrowHasHead = !lineMode }
        }
        activeTool = tool
        internalToolbarView.updateState()
    }

    func canvasDidAdjustActiveSize(deltaSteps: Int) {
        adjustActiveSize(deltaSteps: deltaSteps)
    }

    func canvasDidDeleteSelectedItem() -> Bool {
        deleteSelectedItem()
    }

    func canvasDidDuplicateSelectedItem() -> Bool {
        duplicateSelectedItem() != nil
    }

    func canvasDidNudgeSelectedItem(dxPixels: CGFloat, dyPixels: CGFloat) -> Bool {
        nudgeSelectedItem(dxPixels: dxPixels, dyPixels: dyPixels)
    }

    func canvasDidMoveSelectedItemZOrder(_ move: AnnotationZOrderMove) -> Bool {
        moveSelectedItemZOrder(move)
    }

    func canvasDidCycleSelection(reverse: Bool) -> Bool {
        selectAdjacentItem(reverse: reverse) != nil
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
            return "识别中…"
        }
        if let autoMosaicErrorText, !autoMosaicErrorText.isEmpty {
            return "识别失败"
        }
        if hasDetectedAutoMosaicForCurrentImage {
            return autoMosaicBoxes.isEmpty ? "无文字" : "\(autoMosaicBoxes.count) 处文字"
        }
        return "待识别"
    }

    func toolbarDidSelectTool(_ tool: AnnotationToolKind) {
        activeTool = tool
        internalCanvasView.focusCanvasIfAppropriate()
    }

    func toolbarDidUpdateStyle(_ mutate: (inout AnnotationToolStyle) -> Void) {
        applyStyleMutation(mutate)
        internalCanvasView.focusCanvasIfAppropriate()
    }

    func toolbarDidClickUndo() {
        undo()
        internalCanvasView.focusCanvasIfAppropriate()
    }

    func toolbarDidClickRedo() {
        redo()
        internalCanvasView.focusCanvasIfAppropriate()
    }

    func toolbarDidClickFinishPolyline() {
        _ = internalCanvasView.finishPolylineIfNeeded()
        internalCanvasView.focusCanvasIfAppropriate()
    }

    func toolbarDidClickAutoMosaicAll() {
        _ = applyAutoMosaicAll()
        internalCanvasView.focusCanvasIfAppropriate()
    }

    func toolbarDidClickDeleteSelected() {
        _ = deleteSelectedItem()
        internalCanvasView.focusCanvasIfAppropriate()
    }

    func toolbarDidClickDuplicateSelected() {
        _ = duplicateSelectedItem()
        internalCanvasView.focusCanvasIfAppropriate()
    }

    func toolbarDidAdjustSerialNextNumber(delta: Int) {
        var doc = document
        doc.serialNextNumber = max(1, doc.serialNextNumber + delta)
        document = doc
        internalCanvasView.focusCanvasIfAppropriate()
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
        internalCanvasView.focusCanvasIfAppropriate()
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
        panel.showsAlpha = true
        panel.isContinuous = true
        panel.hidesOnDeactivate = false
        panel.color = currentStyle.color.nsColor
        panel.level = Self.resolvedColorPanelLevel(for: sender.window)
        panel.collectionBehavior.insert(.canJoinAllSpaces)
        panel.collectionBehavior.insert(.fullScreenAuxiliary)
        panel.setTarget(self)
        panel.setAction(#selector(handleColorPanelColorChanged(_:)))
        didOpenSharedColorPanel = true
        attachedColorPanel = panel
        Self.activeColorPanelOwnerID = ObjectIdentifier(self)
        NSApp.activate()
        panel.makeKeyAndOrderFront(sender)
        panel.orderFrontRegardless()
    }

    func toolbarDidChangeLayout() {
        // Hosts can observe intrinsicContentSize or frame size changes as needed.
    }

    func toolbarWillInvokeTerminalOrModalAction() {
        detachSharedColorPanel(orderOut: true)
    }

    func toolbarDidUnmountFromWindow() {
        detachSharedColorPanel(orderOut: true)
    }
}
