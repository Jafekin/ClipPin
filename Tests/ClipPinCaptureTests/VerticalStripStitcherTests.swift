import CoreGraphics
import Foundation
import Testing
import ClipPinAnnotation
@testable import ClipPinCapture

struct VerticalStripStitcherTests {
    // A list of short, distinct labels with the same line spacing and long runs of white.
    // Render a whole page and a viewport with the same code so we can check every pixel.
    private func list(
        offset: Int = 0, height: Int = 900, footer: Int = 7, highlight: Int? = nil,
        commonPrefix: Bool = false
    ) throws -> CGImage {
        let width = 802
        let ctx = try #require(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: 1, y: -1)
        func fill(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ white: CGFloat) {
            ctx.setFillColor(gray: white, alpha: 1)
            ctx.fill(CGRect(x: x, y: y, width: w, height: h))
        }
        fill(0, 0, width, height, 1)
        for i in (offset / 80)...((height + offset) / 80) {
            let y = 6 + 80 * i - offset
            if i == highlight { fill(0, y, width, 80, 0.90) }
            if commonPrefix {
                fill(34, y + 36, 180, 14, 0.13)
                fill(240 + i * 9 % 127, y + 39, 10, 10, 0.20)
            } else {
                for j in 0..<(15 + i * 11 % 25) {
                    let h = 8 + ((j + 3) * (i + 5)) % 16
                    fill(34 + j * 13, y + 50 - h, 6, h, 0.13)
                }
            }
            fill(34, y + 79, width - 34, 1, 0.92)
        }
        fill(0, 0, width, 6, 0.97)
        if footer > 0 {
            fill(0, height - footer, width, footer, 0.97)
            fill(0, height - 1, width, 1, 0.77)
        }
        return try #require(ctx.makeImage())
    }

    private func pixels(_ image: CGImage) throws -> Data {
        let ctx = try #require(CGContext(
            data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return Data(bytes: try #require(ctx.data), count: ctx.bytesPerRow * image.height)
    }

    @Test("A thin fixed bottom edge is present only once after scrolling a sparse list")
    func thinWindowBorder() throws {
        let stitcher = VerticalStripStitcher()
        let first = try list()
        let next = try list(offset: 75, highlight: 11)
        #expect(stitcher.ingest(frame: first))
        try #require(stitcher.ingest(frame: next))
        let result = try #require(stitcher.makeStitchedImage())
        #expect(result.height == 975)
        let expected = try list(height: 975, highlight: 11)
        #expect(try pixels(result) == pixels(expected))
    }

    @Test("Odd scroll distances and a flat footer keep every row across many captures")
    func variableScrollSteps() throws {
        let stitcher = VerticalStripStitcher()
        var offset = 0
        for step in [0, 13, 80, 152, 45, 219, 5, 61, 38, 96, 403, 119, 129, 59, 33] {
            offset += step
            let frame = try list(offset: offset, height: 863, footer: 53)
            try #require(stitcher.ingest(frame: frame), "Failed at offset \(offset)")
            try #require(stitcher.stitchedPixelSize.height == CGFloat(863 + offset))
        }
        let result = try #require(stitcher.makeStitchedImage())
        let expected = try list(height: 863 + offset, footer: 53)
        #expect(try pixels(result) == pixels(expected))
    }

    @Test("A changing hover highlight or a reverse scroll must not append content")
    func ignoresNonScrollingChanges() throws {
        let stitcher = VerticalStripStitcher()
        let start = try list(offset: 240)
        let hover = try list(offset: 240, highlight: 7)
        let previous = try list(offset: 160)
        let next = try list(offset: 320)
        #expect(stitcher.ingest(frame: start))
        #expect(!stitcher.ingest(frame: start))
        #expect(!stitcher.ingest(frame: hover))
        #expect(!stitcher.ingest(frame: previous))
        #expect(stitcher.ingest(frame: next))
        #expect(stitcher.stitchedPixelSize.height == 980)
    }

    @Test("Matching only the repeated prefix would skip one 80-pixel row")
    func distinctSuffixes() throws {
        let stitcher = VerticalStripStitcher()
        let first = try list(offset: 160, commonPrefix: true)
        let reverse = try list(offset: 145, commonPrefix: true)
        let forward = try list(offset: 252, commonPrefix: true)
        #expect(stitcher.ingest(frame: first))
        #expect(!stitcher.ingest(frame: reverse))
        try #require(stitcher.ingest(frame: forward))
        let result = try #require(stitcher.makeStitchedImage())
        let expected = try list(offset: 160, height: 992, commonPrefix: true)
        #expect(try pixels(result) == pixels(expected))
    }

    @Test("Annotations below the seam remain in the first viewport on every export")
    func firstFrameAnnotations() throws {
        let stitcher = VerticalStripStitcher()
        let document = AnnotationDocument(items: [AnnotationItem(payload: .shape(
            kind: .rectangle, rect: NormalizedRect(x: 0, y: 0.8, width: 1, height: 0.1),
            color: .black, lineWidth: 2, isFilled: true, isRounded: false
        ))])
        stitcher.renderFirstFrame = {
            AnnotationRenderer().renderCompositeCGImage(baseImage: $0, dpiScale: 1, document: document)
        }
        let first = try list()
        let next = try list(offset: 75)
        #expect(stitcher.ingest(frame: first))
        let preview = try #require(stitcher.makeStitchedImage())
        try #require(stitcher.ingest(frame: next))
        let result = try #require(stitcher.makeStitchedImage())
        let top = CGRect(x: 0, y: 0, width: first.width, height: 870)
        let before = try #require(preview.cropping(to: top))
        let after = try #require(result.cropping(to: top))
        #expect(try pixels(before) == pixels(after))
        let unmarked = try #require(first.cropping(to: top))
        #expect(try pixels(after) != pixels(unmarked))
        stitcher.reset()
        #expect(stitcher.makeStitchedImage() == nil)
        #expect(stitcher.renderFirstFrame == nil)
    }

    @Test("The height limit clips the last strip without stretching or skipping rows")
    func heightLimit() throws {
        let cap = VerticalStripStitcher.maxHeightPixels
        let ctx = try #require(CGContext(
            data: nil, width: 24, height: cap + 40, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        for y in 0..<ctx.height {
            ctx.setFillColor(gray: CGFloat((y * y / 7 + y / 43) % 251) / 255, alpha: 1)
            ctx.fill(CGRect(x: 0, y: y, width: ctx.width, height: 1))
        }
        let page = try #require(ctx.makeImage())
        let stitcher = VerticalStripStitcher()
        let viewport = CGRect(x: 0, y: 0, width: ctx.width, height: 4000)
        for offset in stride(from: 0, through: 12040, by: 2408) {
            let frame = try #require(page.cropping(to: viewport.offsetBy(dx: 0, dy: CGFloat(offset))))
            try #require(stitcher.ingest(frame: frame))
        }
        let result = try #require(stitcher.makeStitchedImage())
        let expected = try #require(page.cropping(to: CGRect(x: 0, y: 0, width: ctx.width, height: cap)))
        #expect(try pixels(result) == pixels(expected))
        #expect(stitcher.reachedHeightCap)
        #expect(!stitcher.ingest(frame: page))
        stitcher.reset()
        #expect(!stitcher.reachedHeightCap)
        #expect(stitcher.stitchedPixelSize == .zero)
    }
}
