import AppKit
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
            ("serial", base, AnnotationDocument(items: [
                AnnotationItem(payload: .serial(center: NormalizedPoint(x: 0.5, y: 0.5), number: 1, radiusPoints: 16, color: .red, isFilled: true))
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

    @Test("Pin-mode toolbar omits capture-only actions")
    func pinModeToolbarOmitsLongShotAndPinActions() {
        let base = makeTestImage(width: 200, height: 150)
        let pinController = AnnotationSessionController(
            baseImage: base,
            dpiScale: 2.0,
            showCaptureActions: false,
            callbacks: AnnotationToolbarActionCallbacks(onFinishCopy: {}, onSaveToFile: {}, onTriggerOCR: {})
        )
        #expect(pinController.toolbarView.intrinsicContentSize.width > 200)
        #expect(pinController.toolbarView.intrinsicContentSize.height > 60)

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
}
