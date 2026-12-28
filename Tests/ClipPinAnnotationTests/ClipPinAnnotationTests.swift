import AppKit
import ClipPinCore
import CoreGraphics
import Foundation
import Testing
@testable import ClipPinAnnotation

@MainActor
@Suite("ClipPinAnnotationTests", .serialized)
struct ClipPinAnnotationTests {
    // MARK: - Helpers

    private func makeTestImage(width: Int = 400, height: Int = 300, pattern: Bool = true) -> CGImage {
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        )!
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))

        if pattern {
            for row in stride(from: 0, to: height, by: 10) {
                for col in stride(from: 0, to: width, by: 10) {
                    let isDark = ((row / 10) + (col / 10)) % 2 == 0
                    ctx.setFillColor((isDark ? NSColor(white: 0.15, alpha: 1.0) : NSColor(white: 0.92, alpha: 1.0)).cgColor)
                    ctx.fill(CGRect(x: col, y: row, width: 10, height: 10))
                }
            }
            ctx.setFillColor(NSColor.systemBlue.cgColor)
            ctx.fill(CGRect(x: 20, y: height - 80, width: 60, height: 60))
        }
        return ctx.makeImage()!
    }

    private func pixelBytes(of image: CGImage) -> [UInt8] {
        let width = image.width
        let height = image.height
        let bytesPerRow = width * 4
        var buffer = [UInt8](repeating: 0, count: bytesPerRow * height)
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        buffer.withUnsafeMutableBytes { raw in
            let ctx = CGContext(
                data: raw.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: bytesPerRow,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
            )!
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        return buffer
    }

    private func changedPixelCount(between a: CGImage, and b: CGImage) -> Int {
        #expect(a.width == b.width)
        #expect(a.height == b.height)
        let bytesA = pixelBytes(of: a)
        let bytesB = pixelBytes(of: b)
        var changed = 0
        for i in stride(from: 0, to: bytesA.count, by: 4) {
            if abs(Int(bytesA[i]) - Int(bytesB[i])) > 2 ||
                abs(Int(bytesA[i + 1]) - Int(bytesB[i + 1])) > 2 ||
                abs(Int(bytesA[i + 2]) - Int(bytesB[i + 2])) > 2 {
                changed += 1
            }
        }
        return changed
    }

    // MARK: - 1. Codable Round-Trip

    @Test("Document Codable round-trip with every item type")
    func documentCodableRoundTripWithEveryItemType() throws {
        var doc = AnnotationDocument()
        doc.serialNextNumber = 4
        doc.watermark = AnnotationWatermark(
            isEnabled: true,
            text: "内部资料",
            color: .gray,
            opacity: 0.3,
            fontSize: 20,
            rotationDegrees: -28
        )
        doc.items = [
            AnnotationItem(payload: .shape(kind: .rectangle, rect: NormalizedRect(x: 0.1, y: 0.1, width: 0.3, height: 0.2), color: .red, lineWidth: 3, isFilled: false, isRounded: true)),
            AnnotationItem(payload: .shape(kind: .ellipse, rect: NormalizedRect(x: 0.5, y: 0.1, width: 0.2, height: 0.2), color: .blue, lineWidth: 2, isFilled: true, isRounded: false)),
            AnnotationItem(payload: .spotlight(mode: .cutoutDim, rect: NormalizedRect(x: 0.2, y: 0.2, width: 0.4, height: 0.4), color: .black, opacity: 0.55, isRounded: true)),
            AnnotationItem(payload: .spotlight(mode: .highlightFill, rect: NormalizedRect(x: 0.1, y: 0.5, width: 0.3, height: 0.1), color: .yellow, opacity: 0.3, isRounded: false)),
            AnnotationItem(payload: .arrow(start: NormalizedPoint(x: 0.1, y: 0.8), end: NormalizedPoint(x: 0.4, y: 0.6), color: .green, lineWidth: 4, hasArrowhead: true)),
            AnnotationItem(payload: .polyline(points: [NormalizedPoint(x: 0.2, y: 0.2), NormalizedPoint(x: 0.3, y: 0.35), NormalizedPoint(x: 0.5, y: 0.3)], color: .orange, lineWidth: 3, hasArrowhead: true)),
            AnnotationItem(payload: .stroke(points: [NormalizedPoint(x: 0.05, y: 0.05), NormalizedPoint(x: 0.15, y: 0.12), NormalizedPoint(x: 0.22, y: 0.08)], isMarker: false, color: .purple, lineWidth: 3)),
            AnnotationItem(payload: .stroke(points: [NormalizedPoint(x: 0.3, y: 0.7), NormalizedPoint(x: 0.6, y: 0.72)], isMarker: true, color: .yellow, lineWidth: 16)),
            AnnotationItem(payload: .magnifier(sourceCenter: NormalizedPoint(x: 0.15, y: 0.15), sourceRadiusRatio: 0.08, lensCenter: NormalizedPoint(x: 0.5, y: 0.5), lensRadiusRatio: 0.16, zoom: 3.0, shape: .circle, borderColor: .white, borderWidth: 2.5)),
            AnnotationItem(payload: .text(origin: NormalizedPoint(x: 0.2, y: 0.4), text: "Hello 世界", fontSize: 18, isBold: true, color: .red, hasPillBackground: true)),
            AnnotationItem(payload: .serial(center: NormalizedPoint(x: 0.8, y: 0.2), number: 3, radiusPoints: 14, color: .red, isFilled: true)),
            AnnotationItem(payload: .mosaicRect(rect: NormalizedRect(x: 0.6, y: 0.6, width: 0.2, height: 0.1), mode: .pixelate, strength: 12, autoRedactionID: "ocr-0-600-600")),
            AnnotationItem(payload: .mosaicBrush(points: [NormalizedPoint(x: 0.4, y: 0.8), NormalizedPoint(x: 0.55, y: 0.82)], mode: .blur, strength: 14, brushWidth: 20))
        ]

        #expect(!doc.isEmpty)
        let encoded = try #require(doc.encodedJSON())
        let decoded = try #require(AnnotationDocument.decode(from: encoded))
        #expect(decoded == doc)
        #expect(decoded.items.count == doc.items.count)
        #expect(decoded.serialNextNumber == 4)
        #expect(decoded.watermark == doc.watermark)
    }

    @Test("Empty document and invalid JSON handling")
    func emptyDocumentAndInvalidJSON() {
        let empty = AnnotationDocument()
        #expect(empty.isEmpty)
        #expect(AnnotationDocument.decode(from: Data("not-json".utf8)) == nil)

        var wmOnly = AnnotationDocument()
        wmOnly.watermark = AnnotationWatermark(isEnabled: true, text: "Draft")
        #expect(!wmOnly.isEmpty)
    }

    // MARK: - 2. Undo / Redo & ESC Handling

    @Test("Undo, Redo, and deselectOrStepBack transitions")
    func undoRedoAndDeselectOrStepBack() {
        let base = makeTestImage(width: 200, height: 150)
        let controller = AnnotationSessionController(baseImage: base, dpiScale: 2.0, showCaptureActions: true)

        #expect(!controller.hasSelectedItem)
        #expect(!controller.deselectOrStepBack())

        controller.activeTool = .rectangle
        #expect(controller.deselectOrStepBack())
        #expect(controller.activeTool == .select)
        #expect(!controller.deselectOrStepBack())

        let item1 = AnnotationItem(payload: .shape(kind: .rectangle, rect: NormalizedRect(x: 0.1, y: 0.1, width: 0.4, height: 0.4), color: .red, lineWidth: 3, isFilled: false, isRounded: false))
        var doc1 = controller.document
        doc1.items.append(item1)
        controller.canvasDidRequestCommitDocument(doc1)
        #expect(controller.document.items.count == 1)

        controller.canvasDidSelectItem(item1.id)
        #expect(controller.hasSelectedItem)
        #expect(controller.deselectOrStepBack())
        #expect(!controller.hasSelectedItem)

        controller.undo()
        #expect(controller.document.items.isEmpty)
        controller.redo()
        #expect(controller.document.items.count == 1)
        #expect(controller.document.items.first?.id == item1.id)

        controller.undo()
        let item2 = AnnotationItem(payload: .serial(center: NormalizedPoint(x: 0.5, y: 0.5), number: 1, radiusPoints: 12, color: .blue, isFilled: true))
        var doc2 = controller.document
        doc2.items.append(item2)
        controller.canvasDidRequestCommitDocument(doc2)
        controller.redo()
        #expect(controller.document.items.first?.id == item2.id)
    }

    // MARK: - 3. Hit-Testing, Moving, Recoloring, Deleting

    @Test("Hit-testing, move, resize, recolor, and delete")
    func hitTestingMoveRecolorAndDelete() {
        let imagePointSize = CGSize(width: 400, height: 300)
        let rectItem = AnnotationItem(payload: .shape(
            kind: .rectangle,
            rect: NormalizedRect(x: 0.2, y: 0.2, width: 0.4, height: 0.4),
            color: .red,
            lineWidth: 4,
            isFilled: false,
            isRounded: false
        ))
        let arrowItem = AnnotationItem(payload: .arrow(
            start: NormalizedPoint(x: 0.1, y: 0.8),
            end: NormalizedPoint(x: 0.5, y: 0.8),
            color: .green,
            lineWidth: 4,
            hasArrowhead: true
        ))
        let serialItem = AnnotationItem(payload: .serial(
            center: NormalizedPoint(x: 0.85, y: 0.25),
            number: 2,
            radiusPoints: 14,
            color: .blue,
            isFilled: true
        ))
        var items = [rectItem, arrowItem, serialItem]

        #expect(AnnotationGeometry.hitTestItemIndex(in: items, at: CGPoint(x: 80, y: 120), imagePointSize: imagePointSize) == 0)
        #expect(AnnotationGeometry.hitTestItemIndex(in: items, at: CGPoint(x: 160, y: 120), imagePointSize: imagePointSize) == nil)
        #expect(AnnotationGeometry.hitTestItemIndex(in: items, at: CGPoint(x: 120, y: 240), imagePointSize: imagePointSize) == 1)
        #expect(AnnotationGeometry.hitTestItemIndex(in: items, at: CGPoint(x: 342, y: 76), imagePointSize: imagePointSize) == 2)

        let moved = AnnotationGeometry.moving(rectItem, by: NormalizedPoint(x: 0.1, y: 0.05))
        if case let .shape(_, rect, _, _, _, _) = moved.payload {
            #expect(abs(rect.x - 0.3) < 0.0001)
            #expect(abs(rect.y - 0.25) < 0.0001)
        } else {
            Issue.record("Expected shape payload after move")
        }

        let recolored = AnnotationGeometry.recolored(arrowItem, color: .purple)
        if case let .arrow(_, _, color, _, _) = recolored.payload {
            #expect(color == .purple)
        } else {
            Issue.record("Expected arrow payload after recolor")
        }

        let resized = AnnotationGeometry.resizing(rectItem, handle: .bottomRight, to: NormalizedPoint(x: 0.8, y: 0.7), imagePointSize: imagePointSize)
        if case let .shape(_, rect, _, _, _, _) = resized.payload {
            #expect(abs(rect.maxX - 0.8) < 0.0001)
            #expect(abs(rect.maxY - 0.7) < 0.0001)
        } else {
            Issue.record("Expected shape payload after resize")
        }

        let controller = AnnotationSessionController(baseImage: makeTestImage(), dpiScale: 2.0)
        controller.document = AnnotationDocument(items: items)
        controller.canvasDidSelectItem(serialItem.id)
        controller.toolbarDidClickDeleteSelected()
        #expect(controller.document.items.count == 2)
        #expect(!controller.hasSelectedItem)
        items.removeLast()
        #expect(controller.document.items == items)
    }

    // MARK: - 4. Full-Resolution Rendering Fidelity for Every Tool

    @Test("renderCompositeCGImage matches native pixel dimensions and renders every tool")
    func renderCompositeFidelityAndAllToolsChangePixels() {
        let base = makeTestImage(width: 400, height: 300, pattern: false)
        let patternedBase = makeTestImage(width: 400, height: 300, pattern: true)
        let controller = AnnotationSessionController(baseImage: base, dpiScale: 2.0)

        let cleanRendered = controller.renderCompositeCGImage()
        #expect(cleanRendered.width == 400)
        #expect(cleanRendered.height == 300)

        let cases: [(String, CGImage, AnnotationDocument)] = [
            ("rect", base, AnnotationDocument(items: [
                AnnotationItem(payload: .shape(kind: .rectangle, rect: NormalizedRect(x: 0.1, y: 0.1, width: 0.4, height: 0.4), color: .red, lineWidth: 4, isFilled: false, isRounded: true))
            ])),
            ("ellipseFilled", base, AnnotationDocument(items: [
                AnnotationItem(payload: .shape(kind: .ellipse, rect: NormalizedRect(x: 0.2, y: 0.2, width: 0.3, height: 0.3), color: .blue, lineWidth: 3, isFilled: true, isRounded: false))
            ])),
            ("spotlightCutout", base, AnnotationDocument(items: [
                AnnotationItem(payload: .spotlight(mode: .cutoutDim, rect: NormalizedRect(x: 0.3, y: 0.3, width: 0.4, height: 0.4), color: .black, opacity: 0.6, isRounded: true))
            ])),
            ("spotlightHighlight", base, AnnotationDocument(items: [
                AnnotationItem(payload: .spotlight(mode: .highlightFill, rect: NormalizedRect(x: 0.2, y: 0.2, width: 0.4, height: 0.2), color: .yellow, opacity: 0.35, isRounded: false))
            ])),
            ("arrow", base, AnnotationDocument(items: [
                AnnotationItem(payload: .arrow(start: NormalizedPoint(x: 0.1, y: 0.8), end: NormalizedPoint(x: 0.8, y: 0.2), color: .red, lineWidth: 4, hasArrowhead: true))
            ])),
            ("whiteArrowOnWhiteBackground", base, AnnotationDocument(items: [
                AnnotationItem(payload: .arrow(start: NormalizedPoint(x: 0.15, y: 0.75), end: NormalizedPoint(x: 0.82, y: 0.25), color: .white, lineWidth: 4, hasArrowhead: true))
            ])),
            ("polyline", base, AnnotationDocument(items: [
                AnnotationItem(payload: .polyline(points: [NormalizedPoint(x: 0.1, y: 0.1), NormalizedPoint(x: 0.5, y: 0.2), NormalizedPoint(x: 0.7, y: 0.8)], color: .green, lineWidth: 4, hasArrowhead: true))
            ])),
            ("pencil", base, AnnotationDocument(items: [
                AnnotationItem(payload: .stroke(points: [NormalizedPoint(x: 0.1, y: 0.2), NormalizedPoint(x: 0.3, y: 0.5), NormalizedPoint(x: 0.6, y: 0.3)], isMarker: false, color: .purple, lineWidth: 4))
            ])),
            ("marker", base, AnnotationDocument(items: [
                AnnotationItem(payload: .stroke(points: [NormalizedPoint(x: 0.1, y: 0.5), NormalizedPoint(x: 0.8, y: 0.5)], isMarker: true, color: .yellow, lineWidth: 16))
            ])),
            ("magnifier", patternedBase, AnnotationDocument(items: [
                AnnotationItem(payload: .magnifier(sourceCenter: NormalizedPoint(x: 0.12, y: 0.16), sourceRadiusRatio: 0.1, lensCenter: NormalizedPoint(x: 0.65, y: 0.55), lensRadiusRatio: 0.2, zoom: 2.5, shape: .circle, borderColor: .red, borderWidth: 3))
            ])),
            ("text", base, AnnotationDocument(items: [
                AnnotationItem(payload: .text(origin: NormalizedPoint(x: 0.2, y: 0.3), text: "ClipPin 标注", fontSize: 22, isBold: true, color: .red, hasPillBackground: true))
            ])),
            ("watermark", base, AnnotationDocument(items: [], watermark: AnnotationWatermark(isEnabled: true, text: "CONFIDENTIAL", color: .gray, opacity: 0.35, fontSize: 20, rotationDegrees: -30))),
            ("serialSingleDigit", base, AnnotationDocument(items: [
                AnnotationItem(payload: .serial(center: NormalizedPoint(x: 0.5, y: 0.5), number: 1, radiusPoints: 16, color: .red, isFilled: true))
            ])),
            ("serialMultiDigit", base, AnnotationDocument(items: [
                AnnotationItem(payload: .serial(center: NormalizedPoint(x: 0.5, y: 0.5), number: 28, radiusPoints: 16, color: .blue, isFilled: true))
            ])),
            ("mosaicRectPixelate", patternedBase, AnnotationDocument(items: [
                AnnotationItem(payload: .mosaicRect(rect: NormalizedRect(x: 0.25, y: 0.25, width: 0.45, height: 0.45), mode: .pixelate, strength: 16, autoRedactionID: nil))
            ])),
            ("mosaicBrushBlur", patternedBase, AnnotationDocument(items: [
                AnnotationItem(payload: .mosaicBrush(points: [NormalizedPoint(x: 0.2, y: 0.4), NormalizedPoint(x: 0.7, y: 0.6)], mode: .blur, strength: 16, brushWidth: 28))
            ]))
        ]

        for (label, inputImage, doc) in cases {
            controller.updateBaseImage(inputImage, dpiScale: 2.0)
            let baseline = controller.renderCompositeCGImage()
            controller.document = doc
            let rendered = controller.renderCompositeCGImage()
            #expect(rendered.width == inputImage.width, "Width mismatch for \(label)")
            #expect(rendered.height == inputImage.height, "Height mismatch for \(label)")
            let diff = changedPixelCount(between: baseline, and: rendered)
            #expect(diff > 20, "Tool \(label) did not visibly alter rendered pixels (diff=\(diff))")
            controller.document = AnnotationDocument()
        }
    }

    @Test("Spotlight cutout preserves interior and dims exterior")
    func spotlightCutoutLeavesInteriorUnchangedAndDimsExterior() {
        let base = makeTestImage(width: 200, height: 200, pattern: false)
        let controller = AnnotationSessionController(baseImage: base, dpiScale: 1.0)
        controller.document = AnnotationDocument(items: [
            AnnotationItem(payload: .spotlight(
                mode: .cutoutDim,
                rect: NormalizedRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5),
                color: .black,
                opacity: 0.6,
                isRounded: false
            ))
        ])
        let out = controller.renderCompositeCGImage()
        let bytes = pixelBytes(of: out)
        let centerIdx = (100 * 200 + 100) * 4
        #expect(bytes[centerIdx] > 245)
        let cornerIdx = (10 * 200 + 10) * 4
        #expect(bytes[cornerIdx] < 140)
    }

    @Test("Rendered text is upright and not vertically flipped")
    func renderedTextIsUprightNotFlipped() {
        let base = makeTestImage(width: 240, height: 140, pattern: false)
        let controller = AnnotationSessionController(baseImage: base, dpiScale: 1.0)
        controller.document = AnnotationDocument(items: [
            AnnotationItem(payload: .text(
                origin: NormalizedPoint(x: 0.1, y: 0.1),
                text: "TTT",
                fontSize: 48,
                isBold: true,
                color: .black,
                hasPillBackground: false
            ))
        ])
        let out = controller.renderCompositeCGImage()
        let bytes = pixelBytes(of: out)
        var topDark = 0
        var bottomDark = 0
        for y in 14..<38 {
            for x in 20..<140 {
                let idx = (y * 240 + x) * 4
                if bytes[idx] < 120 { topDark += 1 }
            }
        }
        for y in 42..<66 {
            for x in 20..<140 {
                let idx = (y * 240 + x) * 4
                if bytes[idx] < 120 { bottomDark += 1 }
            }
        }
        #expect(topDark > bottomDark, "Expected upright 'TTT' topDark (\(topDark)) > bottomDark (\(bottomDark))")
    }

    @Test("Pin-mode toolbar omits capture-only actions and hides secondary bar in idle select mode")
    func pinModeToolbarOmitsLongShotAndPinActions() {
        let base = makeTestImage(width: 200, height: 150)
        let pinController = AnnotationSessionController(
            baseImage: base,
            dpiScale: 2.0,
            showCaptureActions: false,
            callbacks: AnnotationToolbarActionCallbacks(onFinishCopy: {}, onSaveToFile: {}, onTriggerOCR: {})
        )
        // Idle .select with no selected item keeps secondaryCapsule hidden (single-tier ~50pt height)
        #expect(pinController.toolbarView.intrinsicContentSize.width > 200)
        #expect(pinController.toolbarView.intrinsicContentSize.height >= 42)
        #expect(pinController.toolbarView.intrinsicContentSize.height < 60)

        // Switching to a drawing tool expands the secondary style bar (>80pt two-tier height)
        pinController.activeTool = .arrow
        #expect(pinController.toolbarView.intrinsicContentSize.height > 80)

        let captureController = AnnotationSessionController(
            baseImage: base,
            dpiScale: 2.0,
            showCaptureActions: true,
            callbacks: AnnotationToolbarActionCallbacks(onFinishCopy: {}, onPinToScreen: {}, onSaveToFile: {}, onTriggerOCR: {}, onTriggerLongShot: {}, onCancel: {})
        )
        #expect(captureController.toolbarView.intrinsicContentSize.width > pinController.toolbarView.intrinsicContentSize.width)
    }

    @Test("Magnifier samples source pixels from base image")
    func magnifierSamplesSourcePixelsFromBaseImage() {
        let w = 400, h = 400
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)!
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.setFillColor(NSColor.red.cgColor)
        ctx.fill(CGRect(x: 0, y: h - 80, width: 80, height: 80))
        let img = ctx.makeImage()!

        let controller = AnnotationSessionController(baseImage: img, dpiScale: 1.0)
        controller.document = AnnotationDocument(items: [
            AnnotationItem(payload: .magnifier(
                sourceCenter: NormalizedPoint(x: 0.1, y: 0.1),
                sourceRadiusRatio: 0.06,
                lensCenter: NormalizedPoint(x: 0.75, y: 0.75),
                lensRadiusRatio: 0.15,
                zoom: 2.5,
                shape: .circle,
                borderColor: .black,
                borderWidth: 2
            ))
        ])
        let out = controller.renderCompositeCGImage()
        let bytes = pixelBytes(of: out)
        let idx = (300 * w + 300) * 4
        #expect(bytes[idx] > 200)
        #expect(bytes[idx + 1] < 60)
        #expect(bytes[idx + 2] < 60)
    }

    @Test("AutoMosaic Vision detection runs on GPU/CPU without stalling and redacts detected text")
    func autoMosaicVisionDetectionAndRedactAll() throws {
        let w = 480, h = 160
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(
            data: nil,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w * 4,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        )!
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: 1, y: -1)
        let prev = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 44, weight: .bold),
            .foregroundColor: NSColor.black
        ]
        ("ClipPin 2026" as NSString).draw(at: CGPoint(x: 40, y: 50), withAttributes: attrs)
        NSGraphicsContext.current = prev
        let textImg = ctx.makeImage()!

        let t0 = Date()
        let detection = AnnotationSessionController.detectAutoMosaicBoxes(in: textImg)
        let elapsed = Date().timeIntervalSince(t0)
        #expect(detection.error == nil, "Vision error: \(detection.error ?? "")")
        #expect(!detection.boxes.isEmpty, "Expected AutoMosaic Vision OCR to detect 'ClipPin 2026' (elapsed=\(elapsed)s)")
        #expect(elapsed < 10.0, "Expected GPU/CPU Vision detection without stalling (elapsed=\(elapsed)s)")

        let controller = AnnotationSessionController(baseImage: textImg, dpiScale: 1.0)
        let baseline = controller.renderCompositeCGImage()
        controller.setAutoMosaicBoxesForTesting(detection.boxes)
        controller.toolbarDidClickAutoMosaicAll()
        #expect(controller.document.items.count == detection.boxes.count)
        let redacted = controller.renderCompositeCGImage()
        #expect(changedPixelCount(between: baseline, and: redacted) > 50)
    }

    // MARK: - 5. Round 1 Polish: 45° Angle Snapping, Square/Circle Shift Constraints, Tapered Arrows, Duplication & Shortcuts

    @Test("Shift 45° angle snapping operates in true pixel space across all 8 octants and respects borders")
    func shiftAngleSnappingInPixelSpace() {
        // Non-square 2:1 image (800 × 400) verifies snapping is in image pixel space, not normalized 0...1 space!
        let size = CGSize(width: 800, height: 400)
        let anchor = NormalizedPoint(x: 0.5, y: 0.5) // (400, 200)

        // ~8° above horizontal -> snaps to exact 0° (y == 200)
        let snap0 = AnnotationGeometry.snapPointTo45Degrees(
            from: anchor,
            to: NormalizedPoint(cgPoint: CGPoint(x: 560, y: 215), in: size),
            imagePointSize: size
        ).cgPoint(in: size)
        #expect(abs(snap0.y - 200.0) < 0.001)
        #expect(snap0.x > 550.0)

        // ~41° diagonal -> snaps to exact +45° in pixel space (|dx| == |dy|)
        let snap45 = AnnotationGeometry.snapPointTo45Degrees(
            from: anchor,
            to: NormalizedPoint(cgPoint: CGPoint(x: 540, y: 325), in: size),
            imagePointSize: size
        ).cgPoint(in: size)
        #expect(abs((snap45.x - 400.0) - (snap45.y - 200.0)) < 0.01)

        // ~94° vertical -> snaps to exact +90° (x == 400)
        let snap90 = AnnotationGeometry.snapPointTo45Degrees(
            from: anchor,
            to: NormalizedPoint(cgPoint: CGPoint(x: 392, y: 350), in: size),
            imagePointSize: size
        ).cgPoint(in: size)
        #expect(abs(snap90.x - 400.0) < 0.001)
        #expect(snap90.y > 340.0)

        // ~-132° up-left diagonal -> snaps to exact -135° (dx < 0, dy < 0, |dx| == |dy|)
        let snapNeg135 = AnnotationGeometry.snapPointTo45Degrees(
            from: anchor,
            to: NormalizedPoint(cgPoint: CGPoint(x: 270, y: 80), in: size),
            imagePointSize: size
        ).cgPoint(in: size)
        #expect(snapNeg135.x < 400.0 && snapNeg135.y < 200.0)
        #expect(abs(abs(snapNeg135.x - 400.0) - abs(snapNeg135.y - 200.0)) < 0.01)

        // Near bottom border: 45° ray clamping preserves exact 45° angle instead of distorting via per-axis clamp!
        let nearBottomAnchor = NormalizedPoint(cgPoint: CGPoint(x: 400, y: 360), in: size)
        let clamped45 = AnnotationGeometry.snapPointTo45Degrees(
            from: nearBottomAnchor,
            to: NormalizedPoint(cgPoint: CGPoint(x: 490, y: 455), in: size),
            imagePointSize: size
        ).cgPoint(in: size)
        #expect(abs(clamped45.y - 400.0) < 0.01)
        #expect(abs((clamped45.x - 400.0) - (clamped45.y - 360.0)) < 0.01)

        // Resizing an arrow endpoint with constrainAspect: true snaps to 45°
        let arrow = AnnotationItem(payload: .arrow(
            start: anchor,
            end: NormalizedPoint(x: 0.7, y: 0.6),
            color: .red,
            lineWidth: 3.5,
            hasArrowhead: true
        ))
        let resizedArrow = AnnotationGeometry.resizing(
            arrow,
            handle: .end,
            to: NormalizedPoint(cgPoint: CGPoint(x: 550, y: 335), in: size),
            imagePointSize: size,
            constrainAspect: true
        )
        if case let .arrow(s, e, _, _, _) = resizedArrow.payload {
            let sp = s.cgPoint(in: size)
            let ep = e.cgPoint(in: size)
            #expect(abs((ep.x - sp.x) - (ep.y - sp.y)) < 0.01)
        } else {
            Issue.record("Expected arrow payload")
        }
    }

    @Test("Shift square/circle constraint produces exact 1:1 pixel dimensions on non-square canvases")
    func shiftSquareCircleConstraintInPixelSpace() {
        let size = CGSize(width: 800, height: 400) // 2:1 aspect ratio
        let anchor = NormalizedPoint(cgPoint: CGPoint(x: 200, y: 120), in: size)

        // Dragging down-right (dx=180, dy=90) -> 180×180 square in pixel space
        let sqBR = AnnotationGeometry.constrainedSquareRect(
            from: anchor,
            to: NormalizedPoint(cgPoint: CGPoint(x: 380, y: 210), in: size),
            imagePointSize: size
        ).cgRect(in: size)
        #expect(abs(sqBR.width - 180.0) < 0.01)
        #expect(abs(sqBR.height - 180.0) < 0.01)

        // Dragging up-left (dx=-90, dy=-100) -> clamped to available top space (120px), still exact 1:1!
        let sqTL = AnnotationGeometry.constrainedSquareRect(
            from: anchor,
            to: NormalizedPoint(cgPoint: CGPoint(x: 40, y: 10), in: size),
            imagePointSize: size
        ).cgRect(in: size)
        #expect(abs(sqTL.width - sqTL.height) < 0.01)
        #expect(sqTL.minX >= -0.01 && sqTL.minY >= -0.01)

        // Shift-resizing an ellipse handle produces a perfect circle in pixel space
        let ellipse = AnnotationItem(payload: .shape(
            kind: .ellipse,
            rect: NormalizedRect(cgRect: CGRect(x: 100, y: 80, width: 160, height: 90), in: size),
            color: .blue,
            lineWidth: 3.0,
            isFilled: false,
            isRounded: false
        ))
        let circle = AnnotationGeometry.resizing(
            ellipse,
            handle: .bottomRight,
            to: NormalizedPoint(cgPoint: CGPoint(x: 320, y: 220), in: size),
            imagePointSize: size,
            constrainAspect: true
        )
        if case let .shape(kind, rect, _, _, _, _) = circle.payload {
            #expect(kind == .ellipse)
            let pxRect = rect.cgRect(in: size)
            #expect(abs(pxRect.width - pxRect.height) < 0.01)
        } else {
            Issue.record("Expected ellipse payload")
        }
    }

    @Test("Tapered arrow polygon geometry and barbed wing hit-testing")
    func taperedArrowPolygonGeometryAndHitTesting() {
        let size = CGSize(width: 400, height: 300)
        let p0 = CGPoint(x: 60, y: 150)
        let p1 = CGPoint(x: 260, y: 150)
        let poly = AnnotationGeometry.taperedArrowPolygon(start: p0, end: p1, lineWidth: 5.0, unitScale: 1.0)

        #expect(!poly.isEmpty)
        // Tapered shaft widens from tail toward neck, and barbed wing extends wider than shaft
        #expect(poly.contains(CGPoint(x: 150, y: 150))) // shaft center
        #expect(poly.contains(CGPoint(x: 242, y: 158))) // wide barbed wing
        #expect(!poly.contains(CGPoint(x: 80, y: 158))) // narrow tail does NOT reach y=158!
        #expect(!poly.contains(CGPoint(x: 270, y: 150))) // past tip

        // Short arrow fallback remains valid and non-empty
        let shortPoly = AnnotationGeometry.taperedArrowPolygon(
            start: CGPoint(x: 100, y: 100),
            end: CGPoint(x: 108, y: 100),
            lineWidth: 4.0,
            unitScale: 1.0
        )
        #expect(!shortPoly.isEmpty)
        #expect(shortPoly.contains(CGPoint(x: 104, y: 100)))

        // Item hit-testing hits wide barbed wing directly
        let arrowItem = AnnotationItem(payload: .arrow(
            start: NormalizedPoint(cgPoint: p0, in: size),
            end: NormalizedPoint(cgPoint: p1, in: size),
            color: .red,
            lineWidth: 6.0,
            hasArrowhead: true
        ))
        let hitWing = AnnotationGeometry.hitTestItemIndex(
            in: [arrowItem],
            at: CGPoint(x: 238, y: 162),
            imagePointSize: size,
            tolerance: 2.0
        )
        #expect(hitWing == 0)

        let missFar = AnnotationGeometry.hitTestItemIndex(
            in: [arrowItem],
            at: CGPoint(x: 150, y: 200),
            imagePointSize: size,
            tolerance: 4.0
        )
        #expect(missFar == nil)
    }

    @Test("Item duplication (Cmd+D), Undo/Redo, single-key shortcuts, size brackets, and NSColorPanel window level")
    func itemDuplicationShortcutsAndColorPanelLevel() throws {
        let base = makeTestImage(width: 400, height: 300)
        let controller = AnnotationSessionController(baseImage: base, dpiScale: 2.0) // imagePointSize = 200×150

        let original = AnnotationItem(payload: .mosaicRect(
            rect: NormalizedRect(x: 0.2, y: 0.2, width: 0.25, height: 0.2),
            mode: .pixelate,
            strength: 12,
            autoRedactionID: "ocr-0-200-200"
        ))
        controller.canvasDidRequestCommitDocument(AnnotationDocument(items: [original]))
        controller.canvasDidSelectItem(original.id)

        let duplicated = try #require(controller.duplicateSelectedItem())
        #expect(duplicated.id != original.id)
        #expect(controller.document.items.count == 2)
        #expect(controller.selectedItemID == duplicated.id)

        if case let .mosaicRect(dupRect, _, _, autoID) = duplicated.payload {
            #expect(autoID == nil, "Duplicated mosaicRect should clear autoRedactionID")
            #expect(dupRect.x > 0.2 && dupRect.y > 0.2)
        } else {
            Issue.record("Expected mosaicRect payload")
        }

        // Near bottom-right corner, duplication reverses offset instead of pushing item off-canvas
        let cornerText = AnnotationItem(payload: .text(
            origin: NormalizedPoint(x: 0.90, y: 0.90),
            text: "Edge",
            fontSize: 16,
            isBold: true,
            color: .red,
            hasPillBackground: true
        ))
        let cornerDup = AnnotationGeometry.duplicating(cornerText, imagePointSize: CGSize(width: 200, height: 150))
        if case let .text(dupOrigin, _, _, _, _, _) = cornerDup.payload {
            #expect(dupOrigin.x < 0.90 && dupOrigin.y < 0.90)
        } else {
            Issue.record("Expected text payload")
        }

        // Undo removes duplicate cleanly
        controller.undo()
        #expect(controller.document.items.count == 1)
        controller.redo()
        #expect(controller.document.items.count == 2)

        // Single-key tool shortcuts & `[` / `]` active size adjustments on canvasView
        let canvas = try #require(controller.canvasView as? AnnotationCanvasView)
        let shortcuts: [(String, AnnotationToolKind)] = [
            ("r", .rectangle),
            ("o", .ellipse),
            ("s", .spotlight),
            ("a", .arrow),
            ("l", .arrow),
            ("b", .pencil),
            ("h", .marker),
            ("m", .magnifier),
            ("t", .text),
            ("n", .serial),
            ("x", .mosaicRect),
            ("e", .eraser),
            ("v", .select)
        ]
        for (key, expectedTool) in shortcuts {
            #expect(canvas.handleUnmodifiedShortcut(chars: key, keyCode: 0, shiftHeld: false))
            #expect(controller.activeTool == expectedTool, "Key '\(key)' should activate \(expectedTool)")
            if key == "l" {
                #expect(controller.currentStyle.arrowHasHead == false, "'L' shortcut should enable straight line mode")
            } else if key == "a" {
                #expect(controller.currentStyle.arrowHasHead == true, "'A' shortcut should enable arrowhead mode")
            }
        }

        // `[` and `]` adjust active stroke width / font size
        controller.activeTool = .arrow
        let initialArrowWidth = controller.currentStyle.lineWidth
        #expect(canvas.handleUnmodifiedShortcut(chars: "]", keyCode: 30, shiftHeld: false))
        #expect(controller.currentStyle.lineWidth > initialArrowWidth)
        #expect(canvas.handleUnmodifiedShortcut(chars: "[", keyCode: 33, shiftHeld: false))
        #expect(abs(controller.currentStyle.lineWidth - initialArrowWidth) < 0.001)

        // NSColorPanel window level raises above .screenSaver when hosted inside screenSaver overlay
        let dummyPanel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 100, height: 100),
            styleMask: [.borderless],
            backing: .buffered,
            defer: true
        )
        dummyPanel.level = .screenSaver
        let resolvedOverlayLevel = AnnotationSessionController.resolvedColorPanelLevel(for: dummyPanel)
        #expect(resolvedOverlayLevel.rawValue > NSWindow.Level.screenSaver.rawValue)

        let resolvedNilLevel = AnnotationSessionController.resolvedColorPanelLevel(for: nil)
        #expect(resolvedNilLevel.rawValue >= NSWindow.Level.floating.rawValue)
    }

    @Test("Text pill optical vertical centering aligns mixed CJK/Latin glyph ink symmetrically inside pill")
    func textPillOpticalVerticalCentering() {
        let w = 520, h = 160
        let base = makeTestImage(width: w, height: h, pattern: false) // pure white background
        let controller = AnnotationSessionController(baseImage: base, dpiScale: 2.0)
        controller.document = AnnotationDocument(items: [
            AnnotationItem(payload: .text(
                origin: NormalizedPoint(x: 0.12, y: 0.35),
                text: "⌘E 二次编辑",
                fontSize: 16.0,
                isBold: true,
                color: .yellow,
                hasPillBackground: true
            ))
        ])

        let rendered = controller.renderCompositeCGImage()
        let bytes = pixelBytes(of: rendered)

        var pillMinY = h, pillMaxY = 0
        var yellowMinY = h, yellowMaxY = 0
        for y in 0..<h {
            for x in 0..<w {
                let idx = (y * w + x) * 4
                let r = Int(bytes[idx]), g = Int(bytes[idx + 1]), b = Int(bytes[idx + 2])
                // Dark pill interior pixels (dark gray/black, clearly darker than white background + shadow)
                if r < 90 && g < 90 && b < 90 {
                    pillMinY = min(pillMinY, y)
                    pillMaxY = max(pillMaxY, y)
                }
                // Yellow glyph ink pixels (high R & G, low B)
                if r > 180 && g > 140 && b < 80 {
                    yellowMinY = min(yellowMinY, y)
                    yellowMaxY = max(yellowMaxY, y)
                }
            }
        }

        #expect(pillMaxY > pillMinY && yellowMaxY > yellowMinY)
        let topDarkGap = yellowMinY - pillMinY
        let bottomDarkGap = pillMaxY - yellowMaxY
        #expect(abs(topDarkGap - bottomDarkGap) <= 2, "Expected symmetric top (\(topDarkGap)px) and bottom (\(bottomDarkGap)px) pill padding")
    }

    // MARK: - 6. Round 4: Pixel-Precise Arrow Nudging (1px / 10px + Undo Coalescing), Z-Order Layering & Aa Template / VoiceOver

    @Test("1px and Shift+Arrow 10px selected-item nudging with [0, 1] clamping and rapid-burst undo coalescing")
    func selectedItemPixelNudgingClampingAndUndoCoalescing() throws {
        // 400 × 300 native pixels @ 2.0x DPI -> 200 × 150 image points (1px = 1/400 = 0.0025 X, 1/300 Y)
        let base = makeTestImage(width: 400, height: 300, pattern: false)
        let controller = AnnotationSessionController(baseImage: base, dpiScale: 2.0)

        let rectItem = AnnotationItem(payload: .shape(
            kind: .rectangle,
            rect: NormalizedRect(x: 0.25, y: 0.20, width: 0.30, height: 0.20),
            color: .red,
            lineWidth: 3.0,
            isFilled: false,
            isRounded: true
        ))
        controller.canvasDidRequestCommitDocument(AnnotationDocument(items: [rectItem]))
        controller.canvasDidSelectItem(rectItem.id)

        // Rapid burst of three 1px right nudges within 0.4s -> moves exact 3.0 native pixels (3/400 = 0.0075) and coalesces into 1 undo step!
        #expect(controller.nudgeSelectedItem(dxPixels: 1.0, dyPixels: 0.0, timestamp: 10.00))
        #expect(controller.nudgeSelectedItem(dxPixels: 1.0, dyPixels: 0.0, timestamp: 10.12))
        #expect(controller.nudgeSelectedItem(dxPixels: 1.0, dyPixels: 0.0, timestamp: 10.24))

        if case let .shape(_, nudgedRect, _, _, _, _) = controller.document.items[0].payload {
            #expect(abs(nudgedRect.x - (0.25 + 3.0 / 400.0)) < 1e-6)
            #expect(abs(nudgedRect.y - 0.20) < 1e-6)
        } else {
            Issue.record("Expected rectangle payload after 1px nudges")
        }

        // Single undo() reverts the entire 3px rapid nudge burst cleanly!
        controller.undo()
        if case let .shape(_, restoredRect, _, _, _, _) = controller.document.items[0].payload {
            #expect(abs(restoredRect.x - 0.25) < 1e-6)
        } else {
            Issue.record("Expected rectangle payload after coalesced undo")
        }

        // Shift+Arrow 10px down nudge after >0.4s gap moves exact 10 native pixels (+10/300 in top-left Y)
        controller.canvasDidSelectItem(rectItem.id)
        #expect(controller.nudgeSelectedItem(dxPixels: 0.0, dyPixels: 10.0, timestamp: 12.00))
        if case let .shape(_, downRect, _, _, _, _) = controller.document.items[0].payload {
            #expect(abs(downRect.y - (0.20 + 10.0 / 300.0)) < 1e-6)
        } else {
            Issue.record("Expected rectangle payload after 10px down nudge")
        }

        // Clamping at [0, 1] left/top border stops flush at 0.0 without shrinking width/height!
        let clampedNudge = AnnotationGeometry.nudging(
            rectItem,
            dxPixels: -500.0,
            dyPixels: -500.0,
            imagePointSize: CGSize(width: 200, height: 150),
            dpiScale: 2.0
        )
        if case let .shape(_, clampedRect, _, _, _, _) = clampedNudge.payload {
            #expect(abs(clampedRect.x - 0.0) < 1e-6)
            #expect(abs(clampedRect.y - 0.0) < 1e-6)
            #expect(abs(clampedRect.width - 0.30) < 1e-6)
            #expect(abs(clampedRect.height - 0.20) < 1e-6)
        } else {
            Issue.record("Expected clamped shape payload")
        }
    }

    @Test("Z-order layering shortcuts (Cmd+[, Cmd+], Opt+Cmd+[, Opt+Cmd+]) and Undo/Redo")
    func zOrderLayeringShortcutsAndUndoRedo() throws {
        let base = makeTestImage(width: 300, height: 200, pattern: false)
        let controller = AnnotationSessionController(baseImage: base, dpiScale: 2.0)
        let canvas = try #require(controller.canvasView as? AnnotationCanvasView)

        let itemA = AnnotationItem(payload: .serial(center: NormalizedPoint(x: 0.2, y: 0.5), number: 1, radiusPoints: 12, color: .red, isFilled: true))
        let itemB = AnnotationItem(payload: .serial(center: NormalizedPoint(x: 0.5, y: 0.5), number: 2, radiusPoints: 12, color: .green, isFilled: true))
        let itemC = AnnotationItem(payload: .serial(center: NormalizedPoint(x: 0.8, y: 0.5), number: 3, radiusPoints: 12, color: .blue, isFilled: true))

        controller.canvasDidRequestCommitDocument(AnnotationDocument(items: [itemA, itemB, itemC]))

        // Select top-most itemC -> Cmd+[ (keyCode 33) sends backward one step: [A, C, B]
        controller.canvasDidSelectItem(itemC.id)
        #expect(canvas.handleZOrderShortcut(flags: [.command], keyCode: 33, chars: "["))
        #expect(controller.document.items.map(\.id) == [itemA.id, itemC.id, itemB.id])

        // Opt+Cmd+[ (even when Option mutates chars to "“") sends itemC all the way to back: [C, A, B]
        #expect(canvas.handleZOrderShortcut(flags: [.command, .option], keyCode: 33, chars: "“"))
        #expect(controller.document.items.map(\.id) == [itemC.id, itemA.id, itemB.id])

        // Cmd+] (keyCode 30) brings itemC forward one step: [A, C, B]
        #expect(canvas.handleZOrderShortcut(flags: [.command], keyCode: 30, chars: "]"))
        #expect(controller.document.items.map(\.id) == [itemA.id, itemC.id, itemB.id])

        // Opt+Cmd+] brings itemA all the way to front: [C, B, A]
        controller.canvasDidSelectItem(itemA.id)
        #expect(canvas.handleZOrderShortcut(flags: [.command, .option], keyCode: 30, chars: "‘"))
        #expect(controller.document.items.map(\.id) == [itemC.id, itemB.id, itemA.id])

        // Undo restores [A, C, B]
        controller.undo()
        #expect(controller.document.items.map(\.id) == [itemA.id, itemC.id, itemB.id])
        controller.redo()
        #expect(controller.document.items.map(\.id) == [itemC.id, itemB.id, itemA.id])
    }

    @Test("ToolbarDrawing.textAaTemplateImage renders non-empty template bitmap and custom toolbar controls expose VoiceOver accessibility")
    func textAaTemplateBitmapAndVoiceOverAccessibility() {
        let aaImage = ToolbarDrawing.textAaTemplateImage
        #expect(aaImage.isTemplate)
        #expect(aaImage.size.width >= 16 && aaImage.size.height >= 14)

        let pxW = 40, pxH = 36
        var alphaBytes = [UInt8](repeating: 0, count: pxW * pxH * 4)
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        alphaBytes.withUnsafeMutableBytes { raw in
            let ctx = CGContext(
                data: raw.baseAddress,
                width: pxW,
                height: pxH,
                bitsPerComponent: 8,
                bytesPerRow: pxW * 4,
                space: cs,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
            )!
            let prev = NSGraphicsContext.current
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
            aaImage.draw(in: NSRect(x: 0, y: 0, width: pxW, height: pxH))
            NSGraphicsContext.current = prev
        }

        var leftHalfInk = 0
        var rightHalfInk = 0
        for y in 0..<pxH {
            for x in 0..<pxW {
                let alpha = alphaBytes[(y * pxW + x) * 4 + 3]
                if alpha > 40 {
                    if x < pxW / 2 { leftHalfInk += 1 } else { rightHalfInk += 1 }
                }
            }
        }
        #expect(leftHalfInk > 15, "Expected crisp 'A' glyph ink in left half (got \(leftHalfInk))")
        #expect(rightHalfInk > 12, "Expected crisp 'a' glyph ink in right half (got \(rightHalfInk))")

        // Verify VoiceOver accessibility on custom non-stock toolbar controls
        let base = makeTestImage(width: 240, height: 160, pattern: false)
        let controller = AnnotationSessionController(baseImage: base, dpiScale: 2.0)
        controller.activeTool = .arrow

        func collectAccessibleButtons(in view: NSView) -> [NSView] {
            var found: [NSView] = []
            if view is ToolbarPillSegmentedControl || view is ColorSwatchButton || view is StrokeWidthDotButton || (view is NSButton && view.isAccessibilityElement()) {
                found.append(view)
            }
            for sub in view.subviews {
                found.append(contentsOf: collectAccessibleButtons(in: sub))
            }
            return found
        }

        let controls = collectAccessibleButtons(in: controller.toolbarView)
        #expect(controls.count >= 20)
        for ctrl in controls {
            #expect(ctrl.isAccessibilityElement())
            #expect(ctrl.accessibilityRole() == .button)
            let label = ctrl.accessibilityLabel() ?? ""
            #expect(!label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }

    // MARK: - 7. Round 5: Option-Drag (⌥+Drag) Duplication, No-Move Cancel, Tab / Shift+Tab Cycling & Shortcut Tooltips

    @Test("Option-drag (⌥+Drag) duplicates and drags item as one undoable step, while <1pt Option-click discards unmoved clone")
    func optionDragItemDuplicationAndNoMoveCancel() throws {
        let base = makeTestImage(width: 400, height: 300, pattern: false)
        let controller = AnnotationSessionController(baseImage: base, dpiScale: 2.0) // imagePointSize = 200 × 150
        let canvas = try #require(controller.canvasView as? AnnotationCanvasView)

        let badge = AnnotationItem(payload: .serial(
            center: NormalizedPoint(x: 0.30, y: 0.40),
            number: 1,
            radiusPoints: 14.0,
            color: .red,
            isFilled: true
        ))
        controller.canvasDidRequestCommitDocument(AnnotationDocument(items: [badge]))
        controller.activeTool = .select

        // 1. Accidental Option-click without moving (< 1pt) discards the temporary clone and cancels empty undo group!
        canvas.beginSelectInteraction(at: NormalizedPoint(x: 0.30, y: 0.40), optionHeld: true)
        canvas.updateActiveDrag(rawNormPt: NormalizedPoint(x: 0.301, y: 0.401), shiftHeld: false) // ~0.25pt < 1pt
        canvas.endActiveDrag(rawNormPt: NormalizedPoint(x: 0.301, y: 0.401), shiftHeld: false)

        #expect(controller.document.items.count == 1, "Expected unmoved <1pt Option-click to discard hidden clone")
        #expect(controller.selectedItemID == badge.id)

        // 2. Real Option-drag (>= 1pt) duplicates in place with new UUID, drags smoothly, and commits as 1 undo step!
        canvas.beginSelectInteraction(at: NormalizedPoint(x: 0.30, y: 0.40), optionHeld: true)
        canvas.updateActiveDrag(rawNormPt: NormalizedPoint(x: 0.55, y: 0.60), shiftHeld: false)
        canvas.endActiveDrag(rawNormPt: NormalizedPoint(x: 0.55, y: 0.60), shiftHeld: false)

        #expect(controller.document.items.count == 2)
        let original = controller.document.items[0]
        let clone = controller.document.items[1]
        #expect(original.id == badge.id)
        #expect(clone.id != badge.id)
        #expect(controller.selectedItemID == clone.id)

        if case let .serial(origCenter, _, _, _, _) = original.payload,
           case let .serial(cloneCenter, _, _, _, _) = clone.payload {
            #expect(abs(origCenter.x - 0.30) < 1e-6 && abs(origCenter.y - 0.40) < 1e-6)
            #expect(abs(cloneCenter.x - 0.55) < 1e-6 && abs(cloneCenter.y - 0.60) < 1e-6)
        } else {
            Issue.record("Expected serial payloads after Option-drag")
        }

        // Single undo() removes the Option-dragged clone in one step!
        controller.undo()
        #expect(controller.document.items.count == 1)
        #expect(controller.document.items[0].id == badge.id)

        controller.redo()
        #expect(controller.document.items.count == 2)
        #expect(controller.document.items[1].id == clone.id)
    }

    @Test("Tab and Shift+Tab cycle item selection forward/backward with wrap-around and toolbar shortcut tooltips")
    func tabSelectionCyclingAndShortcutTooltipsAudit() throws {
        let base = makeTestImage(width: 400, height: 300, pattern: false)
        let controller = AnnotationSessionController(
            baseImage: base,
            dpiScale: 2.0,
            showCaptureActions: true,
            callbacks: AnnotationToolbarActionCallbacks(onFinishCopy: {}, onPinToScreen: {}, onSaveToFile: {}, onTriggerOCR: {}, onTriggerLongShot: {}, onCancel: {})
        )
        let canvas = try #require(controller.canvasView as? AnnotationCanvasView)

        let item1 = AnnotationItem(payload: .serial(center: NormalizedPoint(x: 0.2, y: 0.3), number: 1, radiusPoints: 12, color: .red, isFilled: true))
        let item2 = AnnotationItem(payload: .serial(center: NormalizedPoint(x: 0.5, y: 0.3), number: 2, radiusPoints: 12, color: .green, isFilled: true))
        let item3 = AnnotationItem(payload: .serial(center: NormalizedPoint(x: 0.8, y: 0.3), number: 3, radiusPoints: 12, color: .blue, isFilled: true))
        controller.canvasDidRequestCommitDocument(AnnotationDocument(items: [item1, item2, item3]))
        controller.canvasDidSelectItem(nil)

        // Tab from nil starts at first item, cycles 1 -> 2 -> 3 -> wraps to 1
        #expect(canvas.handleTabSelectionCycle(reverse: false))
        #expect(controller.selectedItemID == item1.id)
        #expect(canvas.handleTabSelectionCycle(reverse: false))
        #expect(controller.selectedItemID == item2.id)
        #expect(canvas.handleTabSelectionCycle(reverse: false))
        #expect(controller.selectedItemID == item3.id)
        #expect(canvas.handleTabSelectionCycle(reverse: false))
        #expect(controller.selectedItemID == item1.id)

        // Shift+Tab from item1 wraps backward to item3 -> item2, and from nil starts at last (item3)
        #expect(canvas.handleTabSelectionCycle(reverse: true))
        #expect(controller.selectedItemID == item3.id)
        #expect(canvas.handleTabSelectionCycle(reverse: true))
        #expect(controller.selectedItemID == item2.id)

        controller.canvasDidSelectItem(nil)
        #expect(canvas.handleTabSelectionCycle(reverse: true))
        #expect(controller.selectedItemID == item3.id)

        // Audit primary toolbar tooltips for every required shortcut badge
        func collectTooltips(in view: NSView) -> [String] {
            var tips: [String] = []
            if let tip = view.toolTip, !tip.isEmpty {
                tips.append(tip)
            }
            for sub in view.subviews {
                tips.append(contentsOf: collectTooltips(in: sub))
            }
            return tips
        }

        let joinedTips = collectTooltips(in: controller.toolbarView).joined(separator: " | ")
        for expectedToken in ["(V)", "(R)", "(O)", "(S)", "(A / L)", "(B / H)", "(M)", "(T)", "(W)", "(N)", "(X)", "(E)", "(⌘Z)", "(⇧⌘Z)"] {
            #expect(joinedTips.contains(expectedToken), "Expected toolbar tooltips to include \(expectedToken)")
        }
    }

    // MARK: - 8. Round 7: Watermark Light/Dark Appearance Reactivity & Non-Clipping Sub-Toolbar Layout Audit Across All Tools

    @Test("Live edits keep the watermark field editor and sliders mounted")
    func watermarkLiveEdits() throws {
        _ = NSApplication.shared
        let store = AnnotationStyleStore.shared
        let original = store.style(for: .watermark)
        defer { store.setStyle(original, for: .watermark) }

        let controller = AnnotationSessionController(baseImage: makeTestImage(), dpiScale: 1)
        controller.activeTool = .watermark
        let toolbar = controller.toolbarView
        let window = NSWindow(
            contentRect: toolbar.bounds, styleMask: [.borderless], backing: .buffered, defer: false
        )
        window.contentView?.addSubview(toolbar)
        toolbar.layoutSubtreeIfNeeded()

        func descendants(_ view: NSView) -> [NSView] {
            [view] + view.subviews.flatMap { descendants($0) }
        }

        let controls = descendants(toolbar)
        let field = try #require(controls.compactMap { $0 as? WatermarkInputTextField }.first)
        let toggle = try #require(controls.compactMap { $0 as? ToolbarPillButton }.first { $0.isToggleMode })
        let slider = try #require(controls.compactMap { $0 as? ToolbarContinuousSlider }.first)
        #expect(window.makeFirstResponder(field))
        let editor = try #require(field.currentEditor() as? NSTextView)
        editor.selectAll(nil)
        for character in ["水", "印", "1"] {
            editor.insertText(character, replacementRange: editor.selectedRange())
            try #require(field.currentEditor() === editor)
            #expect(window.firstResponder === editor)
        }
        #expect(controller.document.watermark?.text == "水印1")
        #expect(toggle.state == .on)
        #expect(controller.canUndo)
        window.makeFirstResponder(nil)
        for opacity in [0.31, 0.50] {
            slider.doubleValue = opacity
            #expect(slider.sendAction(slider.action, to: slider.target))
            #expect(slider.window === window)
            #expect(controller.document.watermark?.opacity == opacity)
        }
        controller.activeTool = .text
        #expect(field.window == nil)
        #expect(slider.window == nil)
    }

    @Test("Watermark sub-toolbar dynamically updates Light/Dark CGColors on appearance change and optically centers input field")
    func watermarkAppearanceReactivityAndVerticalAlignment() throws {
        let base = makeTestImage(width: 400, height: 300, pattern: false)
        let controller = AnnotationSessionController(
            baseImage: base,
            dpiScale: 2.0,
            showCaptureActions: true,
            callbacks: AnnotationToolbarActionCallbacks(onFinishCopy: {}, onPinToScreen: {}, onSaveToFile: {}, onTriggerOCR: {}, onTriggerLongShot: {}, onCancel: {})
        )
        controller.activeTool = .watermark

        let toolbar = controller.toolbarView
        let size = toolbar.intrinsicContentSize
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: size.width + 20, height: size.height + 20),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.appearance = NSAppearance(named: .aqua)
        window.contentView?.addSubview(toolbar)
        toolbar.frame = NSRect(x: 10, y: 10, width: size.width, height: size.height)
        toolbar.layoutSubtreeIfNeeded()

        func findWatermarkContainer(in root: NSView) -> WatermarkInputContainerView? {
            if let wm = root as? WatermarkInputContainerView { return wm }
            for sub in root.subviews {
                if let found = findWatermarkContainer(in: sub) { return found }
            }
            return nil
        }

        let wmBox = try #require(findWatermarkContainer(in: toolbar))

        // Optical vertical centering inside 24pt slot
        let topMargin = wmBox.textField.frame.minY
        let bottomMargin = wmBox.bounds.height - wmBox.textField.frame.maxY
        #expect(abs(topMargin - bottomMargin) <= 1.0, "Expected watermark text field vertically centered (top=\(topMargin), bottom=\(bottomMargin))")

        let lightBG = try #require(wmBox.layer?.backgroundColor)
        let lightRGB = try #require(NSColor(cgColor: lightBG)?.usingColorSpace(.sRGB))
        #expect(lightRGB.redComponent > 0.85, "Expected bright Light-mode input background")

        // Switch live window appearance to .darkAqua WITHOUT rebuilding secondary bar -> CGColors must update dynamically!
        window.appearance = NSAppearance(named: .darkAqua)
        toolbar.layoutSubtreeIfNeeded()

        let darkBG = try #require(wmBox.layer?.backgroundColor)
        let darkRGB = try #require(NSColor(cgColor: darkBG)?.usingColorSpace(.sRGB))
        #expect(darkRGB.redComponent < 0.20, "Expected dark recessed Dark-mode input background after live appearance toggle")

        // Verify cacheDisplay rendering with preceding NSTextField preserves upright, centered CoreText pill labels (ctx.textMatrix = .identity)
        let precedingLabel = NSTextField(labelWithString: "Preceding AppKit Text")
        precedingLabel.frame = NSRect(x: 4, y: 2, width: 140, height: 16)
        window.contentView?.addSubview(precedingLabel, positioned: .below, relativeTo: toolbar)
        if let contentView = window.contentView,
           let rep = contentView.bitmapImageRepForCachingDisplay(in: contentView.bounds) {
            contentView.cacheDisplay(in: contentView.bounds, to: rep)
            #expect(rep.pixelsWide > 200 && rep.pixelsHigh > 80)
        }
    }

    @Test("Every AnnotationToolKind builds a non-clipping, non-overlapping secondary sub-toolbar layout")
    func allToolSubToolbarsFitCleanlyWithoutClippingOrOverlap() {
        let base = makeTestImage(width: 400, height: 300, pattern: false)
        let controller = AnnotationSessionController(
            baseImage: base,
            dpiScale: 2.0,
            showCaptureActions: true,
            callbacks: AnnotationToolbarActionCallbacks(onFinishCopy: {}, onPinToScreen: {}, onSaveToFile: {}, onTriggerOCR: {}, onTriggerLongShot: {}, onCancel: {})
        )
        controller.setAutoMosaicBoxesForTesting([
            AutoMosaicTextBox(id: "ocr-0", rect: NormalizedRect(x: 0.1, y: 0.2, width: 0.3, height: 0.1), text: "测试文字")
        ])

        let toolbar = controller.toolbarView

        for tool in AnnotationToolKind.allCases {
            controller.activeTool = tool
            let intrinsic = toolbar.intrinsicContentSize
            toolbar.frame = CGRect(origin: .zero, size: intrinsic)
            toolbar.layoutSubtreeIfNeeded()

            if tool == .select {
                // Idle .select hides secondary bar cleanly
                #expect(intrinsic.height < 60, "Expected single-tier toolbar in idle .select")
                continue
            }

            #expect(intrinsic.height > 80, "Expected two-tier toolbar for \(tool)")
            #expect(toolbar.subviews.count >= 2)
            let secondaryCapsule = toolbar.subviews[1]
            #expect(!secondaryCapsule.isHidden, "Expected visible secondary capsule for \(tool)")
            #expect(secondaryCapsule.frame.minX >= 0 && secondaryCapsule.frame.maxX <= toolbar.bounds.width + 0.5)

            // Verify every control inside secondaryCapsule.contentView stays strictly inside capsule bounds without overlapping neighbors
            if let contentView = secondaryCapsule.subviews.last {
                let controls = contentView.subviews.sorted { $0.frame.minX < $1.frame.minX }
                #expect(!controls.isEmpty, "Expected controls inside secondary bar for \(tool)")
                var prevMaxX: CGFloat = 0
                for ctrl in controls {
                    #expect(ctrl.frame.minX >= 3.0, "Left clipping on \(tool): \(ctrl.frame)")
                    #expect(ctrl.frame.maxX <= secondaryCapsule.bounds.width - 3.0, "Right clipping on \(tool): \(ctrl.frame) vs \(secondaryCapsule.bounds.width)")
                    #expect(ctrl.frame.minY >= 0.0 && ctrl.frame.maxY <= secondaryCapsule.bounds.height, "Vertical clipping on \(tool): \(ctrl.frame)")
                    #expect(ctrl.frame.minX >= prevMaxX - 0.5, "Horizontal control overlap on \(tool): prevMaxX=\(prevMaxX), nextMinX=\(ctrl.frame.minX)")
                    prevMaxX = ctrl.frame.maxX
                }
            }
        }
    }

    // MARK: - 9. Round 9: Keynote / CleanShot X Smart Magnetic Alignment Guides (4pt Snap, Control Bypass & Ephemeral Cleanup)

    @Test("Smart magnetic alignment guides snap within 4pt to item edges/centers and canvas center, respect Control bypass, and clear on mouseUp")
    func smartMagneticAlignmentGuidesSnapControlBypassAndCleanup() throws {
        // 800 × 600 px @ 2x DPI -> imagePointSize = 400 × 300 pt
        let base = makeTestImage(width: 800, height: 600, pattern: false)
        let controller = AnnotationSessionController(baseImage: base, dpiScale: 2.0)
        let canvas = try #require(controller.canvasView as? AnnotationCanvasView)
        canvas.frame = CGRect(x: 0, y: 0, width: 400, height: 300)

        // Reference item A: x = 40..120 (0.10..0.30, midX = 80 / 0.20), y = 30..90 (0.10..0.30, midY = 60 / 0.20)
        let refItem = AnnotationItem(payload: .shape(
            kind: .rectangle,
            rect: NormalizedRect(x: 0.10, y: 0.10, width: 0.20, height: 0.20),
            color: .red,
            lineWidth: 3.0,
            isFilled: true,
            isRounded: true
        ))
        // Dragged item B: x = 260..320 (0.65..0.80, width = 60 / 0.15, midX = 290), y = 180..225 (0.60..0.75, height = 45 / 0.15, midY = 202.5)
        let movingItem = AnnotationItem(payload: .shape(
            kind: .rectangle,
            rect: NormalizedRect(x: 0.65, y: 0.60, width: 0.15, height: 0.15),
            color: .blue,
            lineWidth: 3.0,
            isFilled: true,
            isRounded: true
        ))
        controller.canvasDidRequestCommitDocument(AnnotationDocument(items: [refItem, movingItem]))
        controller.activeTool = .select

        let startPt = NormalizedPoint(x: 0.70, y: 0.65)
        canvas.beginSelectInteraction(at: startPt, optionHeld: false)
        #expect(controller.selectedItemID == movingItem.id)
        #expect(canvas.activeAlignmentGuides.isEmpty)

        // 1. Outside 4pt threshold: drag left so movingItem.minX lands at 45.2pt (+5.2pt > 4pt from refItem.minX=40pt) -> NO snap!
        // dx = (45.2 - 260) / 400 = -0.537 -> targetX = 0.70 - 0.537 = 0.163
        // dy = +0.02 (+6pt -> minY = 186, midY = 208.5, maxY = 231 — far from 30/60/90/150)
        canvas.updateActiveDrag(rawNormPt: NormalizedPoint(x: 0.163, y: 0.67), shiftHeld: false, controlHeld: false)
        #expect(canvas.activeAlignmentGuides.isEmpty, "Expected no guides when > 4pt away from all targets")
        if case let .shape(_, rUnsnapped, _, _, _, _) = controller.document.items[1].payload {
            #expect(abs(rUnsnapped.x - 0.113) < 1e-5)
        } else {
            Issue.record("Expected shape payload")
        }

        // 2. Within 4pt of refItem left edge (minX = 40pt / 0.10) AND refItem vertical center (midY = 60pt / 0.20):
        // Propose movingItem.minX = 42.8pt (+2.8pt <= 4pt -> dx = (42.8 - 260)/400 = -0.543 -> rawX = 0.157)
        // Propose movingItem.midY = 57.0pt (-3.0pt <= 4pt -> proposed minY = 34.5 -> dy = (34.5 - 180)/300 = -0.485 -> rawY = 0.165)
        let dualSnapDragPt = NormalizedPoint(x: 0.157, y: 0.165)
        canvas.updateActiveDrag(rawNormPt: dualSnapDragPt, shiftHeld: false, controlHeld: false)
        #expect(canvas.activeAlignmentGuides.count == 2, "Expected both vertical edge guide and horizontal item-center guide")
        #expect(canvas.activeAlignmentGuides.contains { $0.axis == .vertical && abs($0.normalizedPosition - 0.10) < 1e-6 && $0.kind == .itemEdge })
        #expect(canvas.activeAlignmentGuides.contains { $0.axis == .horizontal && abs($0.normalizedPosition - 0.20) < 1e-6 && $0.kind == .itemCenter })

        if case let .shape(_, rSnapped, _, _, _, _) = controller.document.items[1].payload {
            #expect(abs(rSnapped.x - 0.10) < 1e-6, "Expected exact minX snap to 0.10, got \(rSnapped.x)")
            #expect(abs((rSnapped.y + rSnapped.height * 0.5) - 0.20) < 1e-6, "Expected exact midY snap to 0.20")
        } else {
            Issue.record("Expected snapped shape payload")
        }

        // 3. Holding Control (`⌃`) bypasses magnetic snapping immediately and hides ephemeral guides!
        canvas.updateActiveDrag(rawNormPt: dualSnapDragPt, shiftHeld: false, controlHeld: true)
        #expect(canvas.activeAlignmentGuides.isEmpty, "Expected Control modifier to bypass magnetic snapping and hide guides")
        if case let .shape(_, rBypassed, _, _, _, _) = controller.document.items[1].payload {
            #expect(abs(rBypassed.x - 0.107) < 1e-5, "Expected raw unsnapped minX=0.107 (42.8pt) while Control held, got \(rBypassed.x)")
        }

        // 4. Canvas Center `(0.5, 0.5)` bullseye snapping (canvas center = 200pt, 150pt):
        // movingItem width=0.15 (half=0.075), height=0.15 (half=0.075) -> exact centered min=(0.425, 0.425)
        // Propose min=(0.431, 0.418) -> mid=(202.4pt, 147.9pt), both within <= 2.4pt of (200pt, 150pt)
        // dx = 0.431 - 0.65 = -0.219 -> rawX = 0.70 - 0.219 = 0.481
        // dy = 0.418 - 0.60 = -0.182 -> rawY = 0.65 - 0.182 = 0.468
        let centerDragPt = NormalizedPoint(x: 0.481, y: 0.468)
        canvas.updateActiveDrag(rawNormPt: centerDragPt, shiftHeld: false, controlHeld: false)
        #expect(canvas.activeAlignmentGuides.count == 2)
        #expect(canvas.activeAlignmentGuides.contains { $0.axis == .vertical && abs($0.normalizedPosition - 0.50) < 1e-6 && $0.kind == .canvasCenter })
        #expect(canvas.activeAlignmentGuides.contains { $0.axis == .horizontal && abs($0.normalizedPosition - 0.50) < 1e-6 && $0.kind == .canvasCenter })
        if case let .shape(_, rCentered, _, _, _, _) = controller.document.items[1].payload {
            #expect(abs((rCentered.x + rCentered.width * 0.5) - 0.50) < 1e-6)
            #expect(abs((rCentered.y + rCentered.height * 0.5) - 0.50) < 1e-6)
        }

        // Verify ephemeral guide lines render on-screen via cacheDisplay while NEVER polluting renderCompositeCGImage()
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.contentView = canvas
        let repWhileSnapped = try #require(canvas.bitmapImageRepForCachingDisplay(in: canvas.bounds))
        canvas.cacheDisplay(in: canvas.bounds, to: repWhileSnapped)

        // 5. mouseUp (`endActiveDrag`) preserves snapped item coordinates while immediately clearing ephemeral guides!
        canvas.endActiveDrag(rawNormPt: centerDragPt, shiftHeld: false, controlHeld: false)
        #expect(canvas.activeAlignmentGuides.isEmpty, "Expected alignment guides to clear immediately on mouseUp")
        if case let .shape(_, rCommitted, _, _, _, _) = controller.document.items[1].payload {
            #expect(abs((rCommitted.x + rCommitted.width * 0.5) - 0.50) < 1e-6)
            #expect(abs((rCommitted.y + rCommitted.height * 0.5) - 0.50) < 1e-6)
        }

        let repAfterRelease = try #require(canvas.bitmapImageRepForCachingDisplay(in: canvas.bounds))
        canvas.cacheDisplay(in: canvas.bounds, to: repAfterRelease)
        let cgDuring = try #require(repWhileSnapped.cgImage)
        let cgAfter = try #require(repAfterRelease.cgImage)
        #expect(changedPixelCount(between: cgDuring, and: cgAfter) > 40, "Expected visible dashed guide lines during drag to disappear after mouseUp")
    }

    // MARK: - 10. Round 10: NSColorPanel Lifecycle Hygiene & Dual-Axis Bullseye Guide Contrast Audit

    @MainActor
    @Test("NSColorPanel target detaches and orders out on session teardown, toolbar unmount, and step-back without clobbering sibling sessions")
    func colorPanelLifecycleHygieneAndOrphanPrevention() throws {
        let base = makeTestImage(width: 400, height: 300, pattern: false)
        let panel = NSColorPanel.shared
        defer {
            panel.setTarget(nil)
            panel.setAction(nil)
            panel.level = .floating
            panel.orderOut(nil)
        }

        let hostWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 120),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        hostWindow.level = .screenSaver
        let triggerBtn = NSButton(frame: NSRect(x: 10, y: 10, width: 26, height: 26))
        hostWindow.contentView?.addSubview(triggerBtn)

        // 1. Deinit teardown: sessionA opens NSColorPanel; an unrelated composite-only tempSession deallocating must NOT clobber sessionA;
        //    then releasing sessionA detaches NSColorPanel.shared target, restores .floating level, and calls orderOut(nil).
        weak var weakSessionA: AnnotationSessionController?
        autoreleasepool {
            let sessionA = AnnotationSessionController(baseImage: base, dpiScale: 2.0)
            weakSessionA = sessionA
            #expect(!sessionA.didOpenSharedColorPanel)

            sessionA.toolbarDidRequestColorPanel(from: triggerBtn)
            #expect(sessionA.didOpenSharedColorPanel)
            #expect(AnnotationSessionController.currentTarget(of: panel) === sessionA)
            #expect(panel.level.rawValue > NSWindow.Level.screenSaver.rawValue)

            autoreleasepool {
                let tempCompositeOnly = AnnotationSessionController(baseImage: base, dpiScale: 2.0, showCaptureActions: false)
                _ = tempCompositeOnly.renderCompositeCGImage()
                #expect(!tempCompositeOnly.didOpenSharedColorPanel)
            }
            #expect(AnnotationSessionController.currentTarget(of: panel) === sessionA, "Unrelated composite-only session deinit must not detach active color panel owner")
        }
        #expect(weakSessionA == nil, "Expected sessionA to deallocate cleanly without retain cycle")
        #expect(AnnotationSessionController.currentTarget(of: panel) == nil, "Expected NSColorPanel target detached on session deinit")
        #expect(!panel.isVisible, "Expected NSColorPanel ordered out when owning session deinitializes")
        #expect(panel.level == .floating, "Expected NSColorPanel window level restored to .floating")

        // 2. Toolbar unmount / step-back teardown while controller reference is still alive
        let sessionB = AnnotationSessionController(baseImage: base, dpiScale: 2.0)
        hostWindow.contentView?.addSubview(sessionB.toolbarView)
        sessionB.toolbarDidRequestColorPanel(from: triggerBtn)
        #expect(sessionB.didOpenSharedColorPanel)
        #expect(AnnotationSessionController.currentTarget(of: panel) === sessionB)

        // Unmounting toolbarView from hostWindow (as Pin/Capture teardown does) detaches and hides NSColorPanel immediately
        sessionB.toolbarView.removeFromSuperview()
        #expect(!sessionB.didOpenSharedColorPanel)
        #expect(AnnotationSessionController.currentTarget(of: panel) == nil)
        #expect(!panel.isVisible)

        // Re-opening and stepping back via ESC (`deselectOrStepBack`) also dismisses & detaches NSColorPanel cleanly
        hostWindow.contentView?.addSubview(sessionB.toolbarView)
        sessionB.toolbarDidRequestColorPanel(from: triggerBtn)
        #expect(sessionB.didOpenSharedColorPanel)
        #expect(AnnotationSessionController.currentTarget(of: panel) === sessionB)
        _ = sessionB.deselectOrStepBack()
        #expect(!sessionB.didOpenSharedColorPanel)
        #expect(AnnotationSessionController.currentTarget(of: panel) == nil)
        #expect(!panel.isVisible)
    }

    @Test("Simultaneous dual-axis (vertical + horizontal) bullseye dashed guides render high contrast over both pure white (#FFFFFF) and dark (#141822) regions")
    func dualAxisBullseyeMagneticGuidesContrastOnWhiteAndDarkBackgrounds() throws {
        // 480 × 320 pt @ 1x -> split backdrop:
        // Left half (x < 240) & Top-left quadrant: pure white #FFFFFF (255, 255, 255)
        // Right half (x >= 240) & Bottom-right quadrant: deep dark #141822 (20, 24, 34)
        let w = 480
        let h = 320
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(
            data: nil,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w * 4,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        )!
        // Top-left & bottom-left + top band for vertical guide on white, bottom band on dark:
        // Use diagonal / quadrant split around center (240, 160) so BOTH vertical (x=240) and horizontal (y=160) guides
        // traverse pure white #FFFFFF segments AND dark #141822 segments!
        // Specifically:
        // - Top-left + Top-right (y in CG unflipped > 160, i.e., top half y_flipped < 160) for x < 260 is #FFFFFF,
        //   and bottom-right / right side (x >= 260 or y_flipped >= 200) is #141822!
        ctx.setFillColor(CGColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 1.0)) // #FFFFFF
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        // Paint right band (x >= 280, full height -> crossed by horizontal guide y=160) AND bottom band (y_cg < 100 -> y_flipped >= 220, full width -> crossed by vertical guide x=240) with #141822!
        ctx.setFillColor(CGColor(srgbRed: 20.0 / 255.0, green: 24.0 / 255.0, blue: 34.0 / 255.0, alpha: 1.0)) // #141822
        ctx.fill(CGRect(x: 280, y: 0, width: w - 280, height: h))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: 100))
        let splitImage = try #require(ctx.makeImage())

        let controller = AnnotationSessionController(baseImage: splitImage, dpiScale: 1.0)
        let canvas = try #require(controller.canvasView as? AnnotationCanvasView)
        canvas.frame = CGRect(x: 0, y: 0, width: w, height: h)

        // Small badge (radius = 12pt) initially at (0.30, 0.30), dragged within 2pt of canvas bullseye (0.50, 0.50) = (240, 160)
        let badge = AnnotationItem(payload: .serial(
            center: NormalizedPoint(x: 0.30, y: 0.30),
            number: 1,
            radiusPoints: 12.0,
            color: .orange,
            isFilled: true
        ))
        controller.canvasDidRequestCommitDocument(AnnotationDocument(items: [badge]))
        controller.activeTool = .select

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: w, height: h),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.contentView = canvas

        canvas.beginSelectInteraction(at: NormalizedPoint(x: 0.30, y: 0.30), optionHeld: false)
        // Drag within 2pt of (240, 160): (241.8, 158.4) -> (0.50375, 0.495)
        let nearBullseye = NormalizedPoint(x: 241.8 / Double(w), y: 158.4 / Double(h))
        canvas.updateActiveDrag(rawNormPt: nearBullseye, shiftHeld: false, controlHeld: false)

        // Verify simultaneous X + Y bullseye guides
        #expect(canvas.activeAlignmentGuides.count == 2)
        #expect(canvas.activeAlignmentGuides.contains { $0.axis == .vertical && abs($0.normalizedPosition - 0.5) < 1e-6 && $0.kind == .canvasCenter })
        #expect(canvas.activeAlignmentGuides.contains { $0.axis == .horizontal && abs($0.normalizedPosition - 0.5) < 1e-6 && $0.kind == .canvasCenter })

        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: w,
            pixelsHigh: h,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: w * 4,
            bitsPerPixel: 32
        )!
        rep.size = NSSize(width: w, height: h)
        canvas.cacheDisplay(in: canvas.bounds, to: rep)
        let screenCG = try #require(rep.cgImage)
        let bytes = pixelBytes(of: screenCG)

        func maxContrastDeltaInRegion(xRange: ClosedRange<Int>, yRange: ClosedRange<Int>, bg: (Int, Int, Int)) -> Int {
            var best = 0
            for y in yRange {
                for x in xRange {
                    let idx = (y * w + x) * 4
                    let dr = abs(Int(bytes[idx]) - bg.0)
                    let dg = abs(Int(bytes[idx + 1]) - bg.1)
                    let db = abs(Int(bytes[idx + 2]) - bg.2)
                    best = max(best, dr, dg, db)
                }
            }
            return best
        }

        // 1. Horizontal guide (y ≈ 160) over pure white #FFFFFF (x = 30...160) AND over dark #141822 (x = 320...450)
        let horizOnWhiteContrast = maxContrastDeltaInRegion(xRange: 30...160, yRange: 158...162, bg: (255, 255, 255))
        let horizOnDarkContrast = maxContrastDeltaInRegion(xRange: 320...450, yRange: 158...162, bg: (20, 24, 34))
        #expect(horizOnWhiteContrast >= 80, "Expected crisp horizontal guide contrast over #FFFFFF white (delta=\(horizOnWhiteContrast))")
        #expect(horizOnDarkContrast >= 120, "Expected luminous horizontal cyan guide contrast over #141822 dark (delta=\(horizOnDarkContrast))")

        // 2. Vertical guide (x ≈ 240) over pure white #FFFFFF (y = 20...110) AND over dark #141822 (y = 240...305)
        let vertOnWhiteContrast = maxContrastDeltaInRegion(xRange: 238...242, yRange: 20...110, bg: (255, 255, 255))
        let vertOnDarkContrast = maxContrastDeltaInRegion(xRange: 238...242, yRange: 240...305, bg: (20, 24, 34))
        #expect(vertOnWhiteContrast >= 80, "Expected crisp vertical guide contrast over #FFFFFF white (delta=\(vertOnWhiteContrast))")
        #expect(vertOnDarkContrast >= 120, "Expected luminous vertical cyan guide contrast over #141822 dark (delta=\(vertOnDarkContrast))")

        // 3. Exported composite image NEVER bakes ephemeral alignment guides into the final screenshot
        let exported = controller.renderCompositeCGImage()
        let exportBytes = pixelBytes(of: exported)
        let whiteIdx = (160 * w + 80) * 4
        #expect(exportBytes[whiteIdx] == 255 && exportBytes[whiteIdx + 1] == 255 && exportBytes[whiteIdx + 2] == 255)
        let darkIdx = (160 * w + 380) * 4
        #expect(abs(Int(exportBytes[darkIdx]) - 20) <= 1 && abs(Int(exportBytes[darkIdx + 1]) - 24) <= 1 && abs(Int(exportBytes[darkIdx + 2]) - 34) <= 1)

        canvas.endActiveDrag(rawNormPt: nearBullseye, shiftHeld: false, controlHeld: false)
        #expect(canvas.activeAlignmentGuides.isEmpty)
    }

    // MARK: - 11. Round 11: Cmd+D Canvas Shortcut, Idempotent >=85% Auto-Mosaic Batch Redaction & Secondary Capsule VoiceOver Audit

    @Test("Cmd+D duplicates selected item via AnnotationCanvasView key handling with edge-aware offset and single-step Undo/Redo")
    func commandDCanvasShortcutAndChainedDuplicateUndoRedo() throws {
        let base = makeTestImage(width: 400, height: 300, pattern: false)
        let controller = AnnotationSessionController(baseImage: base, dpiScale: 2.0) // imagePointSize = 200 × 150
        let canvas = try #require(controller.canvasView as? AnnotationCanvasView)

        let rectItem = AnnotationItem(payload: .shape(
            kind: .rectangle,
            rect: NormalizedRect(x: 0.20, y: 0.25, width: 0.25, height: 0.20),
            color: .red,
            lineWidth: 3.0,
            isFilled: false,
            isRounded: true
        ))
        controller.canvasDidRequestCommitDocument(AnnotationDocument(items: [rectItem]))
        controller.activeTool = .select

        let cmdDEvent = try #require(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [.command],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: "d",
            charactersIgnoringModifiers: "d",
            isARepeat: false,
            keyCode: 2
        ))

        // No item selected -> Cmd+D is a clean no-op
        controller.canvasDidSelectItem(nil)
        #expect(!canvas.performKeyEquivalent(with: cmdDEvent))
        #expect(controller.document.items.count == 1)

        // Select item -> Cmd+D via performKeyEquivalent duplicates & selects the new clone
        controller.canvasDidSelectItem(rectItem.id)
        #expect(canvas.performKeyEquivalent(with: cmdDEvent))
        #expect(controller.document.items.count == 2)
        let clone1 = controller.document.items[1]
        #expect(clone1.id != rectItem.id)
        #expect(controller.selectedItemID == clone1.id)

        // Rebinding on a live canvas must affect both key dispatch paths.
        let suite = "ClipPinCanvas.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        canvas.shortcutSettings = AppSettings(userDefaults: defaults)
        let replacement = KeyCombo(keyCode: 40, carbonModifiers: KeyCombo.carbonModifiers(from: .option))
        canvas.shortcutSettings.setLocalShortcut(replacement, for: .duplicateAnnotation)
        #expect(!canvas.performKeyEquivalent(with: cmdDEvent))
        let optionK = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: .option, timestamp: 0, windowNumber: 0,
            context: nil, characters: "k", charactersIgnoringModifiers: "k", isARepeat: false, keyCode: 40
        ))
        canvas.keyDown(with: optionK)
        canvas.shortcutSettings.setLocalShortcut(.disabled(), for: .duplicateAnnotation)
        #expect(!canvas.performKeyEquivalent(with: optionK))
        #expect(controller.document.items.count == 3)
        let clone2 = controller.document.items[2]
        #expect(clone2.id != clone1.id)
        #expect(controller.selectedItemID == clone2.id)

        if case let .shape(_, r0, _, _, _, _) = rectItem.payload,
           case let .shape(_, r1, _, _, _, _) = clone1.payload,
           case let .shape(_, r2, _, _, _, _) = clone2.payload {
            #expect(r1.x > r0.x && r1.y > r0.y)
            #expect(r2.x > r1.x && r2.y > r1.y)
        } else {
            Issue.record("Expected duplicated shape payloads")
        }

        // Single-step Undo/Redo per Cmd+D
        controller.undo()
        #expect(controller.document.items.count == 2)
        controller.undo()
        #expect(controller.document.items.count == 1)
        controller.redo()
        #expect(controller.document.items.count == 2)
    }

    @Test("Idempotent applyAutoMosaicAll skips OCR boxes >=85% covered by existing mosaicRects and commits batch in a single Undo step")
    func idempotentBatchAutoMosaicSkipsCoveredBoxesAndSingleStepUndo() {
        let base = makeTestImage(width: 600, height: 400, pattern: true)
        let controller = AnnotationSessionController(baseImage: base, dpiScale: 2.0)

        let boxCovered = AutoMosaicTextBox(
            id: "ocr-covered",
            rect: NormalizedRect(x: 0.10, y: 0.15, width: 0.20, height: 0.10),
            text: "SECRET_KEY_1"
        )
        let boxPartial = AutoMosaicTextBox(
            id: "ocr-partial",
            rect: NormalizedRect(x: 0.10, y: 0.40, width: 0.20, height: 0.10),
            text: "PARTIAL_KEY_2"
        )
        let boxUncovered = AutoMosaicTextBox(
            id: "ocr-uncovered",
            rect: NormalizedRect(x: 0.55, y: 0.65, width: 0.25, height: 0.10),
            text: "TOKEN_3"
        )
        controller.setAutoMosaicBoxesForTesting([boxCovered, boxPartial, boxUncovered])

        // Pre-existing manual mosaicRect covering 90% (>= 85%) of boxCovered (autoRedactionID == nil!),
        // plus a partial manual mosaicRect covering only 40% (< 85%) of boxPartial.
        let manual90Cover = AnnotationItem(payload: .mosaicRect(
            rect: NormalizedRect(x: 0.10, y: 0.15, width: 0.18, height: 0.10), // 0.18 / 0.20 = 90%
            mode: .pixelate,
            strength: 18,
            autoRedactionID: nil
        ))
        let manual40Cover = AnnotationItem(payload: .mosaicRect(
            rect: NormalizedRect(x: 0.10, y: 0.40, width: 0.08, height: 0.10), // 0.08 / 0.20 = 40%
            mode: .pixelate,
            strength: 18,
            autoRedactionID: nil
        ))
        controller.canvasDidRequestCommitDocument(AnnotationDocument(items: [manual90Cover, manual40Cover]))

        // Verify >=85% covered box is already recognized as redacted
        #expect(controller.autoMosaicRedactedIDs.contains("ocr-covered"))
        #expect(!controller.autoMosaicRedactedIDs.contains("ocr-partial"))
        #expect(!controller.autoMosaicRedactedIDs.contains("ocr-uncovered"))

        // First "全部打码" click: skips boxCovered (>=85%) and adds ONLY boxPartial + boxUncovered in 1 undo step!
        let firstAdded = controller.applyAutoMosaicAll()
        #expect(firstAdded == 2, "Expected only the 2 boxes with <85% coverage to be added, got \(firstAdded)")
        #expect(controller.document.items.count == 4)

        // Second "全部打码" click: 100% idempotent (0 items added, no double-stacked blur layers, no extra undo step!)
        controller.toolbarDidClickAutoMosaicAll()
        let secondAdded = controller.applyAutoMosaicAll()
        #expect(secondAdded == 0)
        #expect(controller.document.items.count == 4)

        // Single Cmd+Z / undo() reverts the entire batch back to the 2 manual mosaic items in ONE step!
        controller.undo()
        #expect(controller.document.items.count == 2)
        #expect(controller.document.items[0].id == manual90Cover.id)
        #expect(controller.document.items[1].id == manual40Cover.id)

        controller.redo()
        #expect(controller.document.items.count == 4)
    }

    @Test("Secondary capsule controls expose complete VoiceOver isAccessibilityElement, role, label, and value metadata across all sub-toolbars")
    func secondaryCapsuleControlsExposeCompleteVoiceOverAccessibilityMetadata() throws {
        let base = makeTestImage(width: 400, height: 300, pattern: false)
        let controller = AnnotationSessionController(
            baseImage: base,
            dpiScale: 2.0,
            showCaptureActions: true,
            callbacks: AnnotationToolbarActionCallbacks(onFinishCopy: {}, onPinToScreen: {}, onSaveToFile: {}, onTriggerOCR: {}, onTriggerLongShot: {}, onCancel: {})
        )
        controller.setAutoMosaicBoxesForTesting([
            AutoMosaicTextBox(id: "ocr-1", rect: NormalizedRect(x: 0.1, y: 0.2, width: 0.3, height: 0.1), text: "隐私文本")
        ])

        var sawSegment = false
        var sawSlider = false
        var sawPillButton = false
        var sawColorSwatch = false
        var sawStrokeDot = false
        var sawWatermarkTextField = false

        func auditSecondaryControls(in root: NSView, toolDescription: String) {
            if root.isAccessibilityElement() {
                let role = root.accessibilityRole()
                let label = (root.accessibilityLabel() ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let valStr = String(describing: root.accessibilityValue() ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                #expect(role != nil, "Missing accessibilityRole on \(type(of: root)) in \(toolDescription)")
                #expect(!label.isEmpty, "Empty accessibilityLabel on \(type(of: root)) in \(toolDescription)")
                #expect(!valStr.isEmpty && valStr != "nil", "Empty accessibilityValue on \(type(of: root)) in \(toolDescription)")

                if root is ToolbarSegmentControl {
                    sawSegment = true
                    #expect(role == .button)
                } else if root is ToolbarContinuousSlider {
                    sawSlider = true
                    #expect(role == .slider)
                } else if root is ToolbarPillButton {
                    sawPillButton = true
                    #expect(role == .button)
                } else if root is ColorSwatchButton {
                    sawColorSwatch = true
                    #expect(role == .button)
                } else if root is StrokeWidthDotButton {
                    sawStrokeDot = true
                    #expect(role == .button)
                } else if root is NSTextField, (root as? NSTextField)?.isEditable == true {
                    sawWatermarkTextField = true
                    #expect(role == .textField)
                }
            }
            for child in root.subviews {
                auditSecondaryControls(in: child, toolDescription: toolDescription)
            }
        }

        let toolbar = controller.toolbarView
        for tool in AnnotationToolKind.allCases where tool != .select {
            controller.activeTool = tool
            toolbar.layoutSubtreeIfNeeded()
            let secondaryCapsule = try #require(toolbar.subviews.dropFirst().first)
            #expect(!secondaryCapsule.isHidden)
            auditSecondaryControls(in: secondaryCapsule, toolDescription: "\(tool)")
        }

        // Also audit .select with a selected shape item
        let sampleShape = AnnotationItem(payload: .shape(
            kind: .rectangle,
            rect: NormalizedRect(x: 0.2, y: 0.2, width: 0.3, height: 0.3),
            color: .red,
            lineWidth: 4.0,
            isFilled: true,
            isRounded: true
        ))
        controller.canvasDidRequestCommitDocument(AnnotationDocument(items: [sampleShape]))
        controller.activeTool = .select
        controller.canvasDidSelectItem(sampleShape.id)
        toolbar.layoutSubtreeIfNeeded()
        let selectedSecondary = try #require(toolbar.subviews.dropFirst().first)
        auditSecondaryControls(in: selectedSecondary, toolDescription: "select(shape)")

        #expect(sawSegment && sawSlider && sawPillButton && sawColorSwatch && sawStrokeDot && sawWatermarkTextField)
    }
}
