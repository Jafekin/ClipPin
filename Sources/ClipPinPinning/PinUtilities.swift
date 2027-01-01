import AppKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import ClipPinAnnotation

enum PinConstants {
    static let minZoom: CGFloat = 0.10
    static let maxZoom: CGFloat = 5.00
    /// In square points. The window server cannot draw a surface of 2^28 pixels: the pin turns
    /// invisible and lets clicks through, yet stays open. This is 240 million pixels at 2x.
    static let maxPinArea: CGFloat = 60_000_000
    static let minOpacity: CGFloat = 0.15
    static let maxOpacity: CGFloat = 1.00
    static let minPinDimension: CGFloat = 36.0
    static let miniBadgeHeight: CGFloat = 34.0
    static let imageMiniBadgeWidth: CGFloat = 154.0
    static let textMiniBadgeWidth: CGFloat = 176.0
    static let cornerRadius: CGFloat = 10.0
    static let textCornerRadius: CGFloat = 12.0
    static let defaultTextWidth: CGFloat = 324.0
    static let defaultTextMinHeight: CGFloat = 104.0
    static let defaultTextMaxHeight: CGFloat = 460.0
    static let baseTextFontSize: CGFloat = 13.5
    static let baseCodeFontSize: CGFloat = 12.5
    static let textHeaderHeight: CGFloat = 30.0
    static let toolbarGap: CGFloat = 10.0
    static let toolbarShadowPadding: CGFloat = 14.0
    static let cascadeOffset: CGFloat = 24.0
    static let snapThreshold: CGFloat = 5.0
    static let screenSnapMargin: CGFloat = 12.0
    static let pinSnapGap: CGFloat = 8.0
}

enum PinUtilities {
    static func clamp<T: Comparable>(_ value: T, min minValue: T, max maxValue: T) -> T {
        Swift.max(minValue, Swift.min(maxValue, value))
    }

    static var shouldReduceMotion: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    static func formatPercentage(_ value: CGFloat) -> String {
        "\(Int((value * 100).rounded()))%"
    }

    // MARK: - Continuous Squircle & Capsule Mask Geometry

    /// Generates an Apple G2-continuous rounded rectangle path matching `.continuous` cornerCurve,
    /// degrading smoothly to circular arcs when the radius approaches capsule proportions.
    static func continuousRoundedPath(in rect: CGRect, radius: CGFloat) -> CGPath {
        let r = min(max(0, radius), min(rect.width, rect.height) * 0.5)
        guard r > 0.5 else {
            return CGPath(rect: rect, transform: nil)
        }

        let kLimit: CGFloat = 1.52866483
        guard min(rect.width, rect.height) >= 2.0 * kLimit * r else {
            return CGPath(roundedRect: rect, cornerWidth: r, cornerHeight: r, transform: nil)
        }

        let minX = rect.minX
        let maxX = rect.maxX
        let minY = rect.minY
        let maxY = rect.maxY

        let p  = kLimit * r
        let c1 = 1.08849296 * r
        let c2 = 0.86840694 * r
        let p1 = 0.63149379 * r
        let q1 = 0.07491139 * r
        let c3 = 0.37282383 * r
        let c4 = 0.16905956 * r

        let path = CGMutablePath()

        path.move(to: CGPoint(x: minX + p, y: minY))
        path.addLine(to: CGPoint(x: maxX - p, y: minY))
        path.addCurve(
            to: CGPoint(x: maxX - p1, y: minY + q1),
            control1: CGPoint(x: maxX - c1, y: minY),
            control2: CGPoint(x: maxX - c2, y: minY)
        )
        path.addCurve(
            to: CGPoint(x: maxX - q1, y: minY + p1),
            control1: CGPoint(x: maxX - c3, y: minY + c4),
            control2: CGPoint(x: maxX - c4, y: minY + c3)
        )
        path.addCurve(
            to: CGPoint(x: maxX, y: minY + p),
            control1: CGPoint(x: maxX, y: minY + c2),
            control2: CGPoint(x: maxX, y: minY + c1)
        )

        path.addLine(to: CGPoint(x: maxX, y: maxY - p))
        path.addCurve(
            to: CGPoint(x: maxX - q1, y: maxY - p1),
            control1: CGPoint(x: maxX, y: maxY - c1),
            control2: CGPoint(x: maxX, y: maxY - c2)
        )
        path.addCurve(
            to: CGPoint(x: maxX - p1, y: maxY - q1),
            control1: CGPoint(x: maxX - c4, y: maxY - c3),
            control2: CGPoint(x: maxX - c3, y: maxY - c4)
        )
        path.addCurve(
            to: CGPoint(x: maxX - p, y: maxY),
            control1: CGPoint(x: maxX - c2, y: maxY),
            control2: CGPoint(x: maxX - c1, y: maxY)
        )

        path.addLine(to: CGPoint(x: minX + p, y: maxY))
        path.addCurve(
            to: CGPoint(x: minX + p1, y: maxY - q1),
            control1: CGPoint(x: minX + c1, y: maxY),
            control2: CGPoint(x: minX + c2, y: maxY)
        )
        path.addCurve(
            to: CGPoint(x: minX + q1, y: maxY - p1),
            control1: CGPoint(x: minX + c3, y: maxY - c4),
            control2: CGPoint(x: minX + c4, y: maxY - c3)
        )
        path.addCurve(
            to: CGPoint(x: minX, y: maxY - p),
            control1: CGPoint(x: minX, y: maxY - c2),
            control2: CGPoint(x: minX, y: maxY - c1)
        )

        path.addLine(to: CGPoint(x: minX, y: minY + p))
        path.addCurve(
            to: CGPoint(x: minX + q1, y: minY + p1),
            control1: CGPoint(x: minX, y: minY + c1),
            control2: CGPoint(x: minX, y: minY + c2)
        )
        path.addCurve(
            to: CGPoint(x: minX + p1, y: minY + q1),
            control1: CGPoint(x: minX + c4, y: minY + c3),
            control2: CGPoint(x: minX + c3, y: minY + c4)
        )
        path.addCurve(
            to: CGPoint(x: minX + p, y: minY),
            control1: CGPoint(x: minX + c2, y: minY),
            control2: CGPoint(x: minX + c1, y: minY)
        )

        path.closeSubpath()
        return path
    }

    static func roundedPath(in rect: CGRect, radius: CGFloat, isCapsule: Bool = false) -> CGPath {
        guard rect.width > 0.5, rect.height > 0.5 else {
            return CGPath(rect: rect, transform: nil)
        }
        if isCapsule {
            let r = min(max(0, radius), min(rect.width, rect.height) * 0.5)
            return CGPath(roundedRect: rect, cornerWidth: r, cornerHeight: r, transform: nil)
        }
        return continuousRoundedPath(in: rect, radius: radius)
    }

    /// Generates a `@2x` crisp alpha-mask `NSImage` for `NSVisualEffectView.maskImage` so vibrant
    /// backgrounds never leak rectangular corner triangles in `cacheDisplay(in:to:)` or WindowServer.
    static func makeRoundedMaskImage(
        size: NSSize,
        radius: CGFloat,
        isCapsule: Bool = false,
        scale: CGFloat = 2.0
    ) -> NSImage? {
        guard size.width >= 2, size.height >= 2 else { return nil }
        let safeScale = max(2.0, scale)
        let pxW = max(2, Int((size.width * safeScale).rounded()))
        let pxH = max(2, Int((size.height * safeScale).rounded()))
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pxW,
            pixelsHigh: pxH,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .calibratedRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            return nil
        }
        rep.size = size

        NSGraphicsContext.saveGraphicsState()
        if let gCtx = NSGraphicsContext(bitmapImageRep: rep) {
            NSGraphicsContext.current = gCtx
            let cg = gCtx.cgContext
            cg.clear(CGRect(origin: .zero, size: size))
            let path = roundedPath(
                in: CGRect(origin: .zero, size: size),
                radius: radius,
                isCapsule: isCapsule
            )
            cg.addPath(path)
            cg.setFillColor(NSColor.black.cgColor)
            cg.fillPath()
        }
        NSGraphicsContext.restoreGraphicsState()

        let image = NSImage(size: size)
        image.addRepresentation(rep)
        image.isTemplate = true
        return image
    }

    static func activeScreen(containing point: CGPoint? = nil) -> NSScreen {
        let targetPoint = point ?? NSEvent.mouseLocation
        if let screen = NSScreen.screens.first(where: { NSMouseInRect(targetPoint, $0.frame, false) }) {
            return screen
        }
        return NSScreen.main ?? NSScreen.screens[0]
    }

    static func bestScreen(for rect: CGRect) -> NSScreen {
        let screens = NSScreen.screens
        guard !screens.isEmpty else {
            return NSScreen.main ?? screens[0]
        }

        var bestMatch: NSScreen?
        var bestArea: CGFloat = 0
        for screen in screens {
            let intersection = screen.frame.intersection(rect)
            if !intersection.isNull && !intersection.isEmpty {
                let area = intersection.width * intersection.height
                if area > bestArea {
                    bestArea = area
                    bestMatch = screen
                }
            }
        }
        if let bestMatch {
            return bestMatch
        }

        let center = CGPoint(x: rect.midX, y: rect.midY)
        return screens.min(by: { lhs, rhs in
            let lDist = hypot(lhs.frame.midX - center.x, lhs.frame.midY - center.y)
            let rDist = hypot(rhs.frame.midX - center.x, rhs.frame.midY - center.y)
            return lDist < rDist
        }) ?? activeScreen(containing: center)
    }

    static func clampedOrigin(
        _ origin: CGPoint,
        size: CGSize,
        within visibleFrame: NSRect,
        margin: CGFloat = 0
    ) -> CGPoint {
        let inset = visibleFrame.insetBy(
            dx: min(margin, max(0, (visibleFrame.width - size.width) * 0.5)),
            dy: min(margin, max(0, (visibleFrame.height - size.height) * 0.5))
        )
        var x = origin.x
        var y = origin.y
        if size.width <= inset.width {
            x = clamp(x, min: inset.minX, max: inset.maxX - size.width)
        } else {
            x = visibleFrame.minX + (visibleFrame.width - size.width) * 0.5
        }
        if size.height <= inset.height {
            y = clamp(y, min: inset.minY, max: inset.maxY - size.height)
        } else {
            y = visibleFrame.maxY - size.height
        }
        return CGPoint(x: x.rounded(), y: y.rounded())
    }

    // MARK: - Magnetic Screen & Pin Snapping

    static func snappedOrigin(
        proposedOrigin: CGPoint,
        movingSize: CGSize,
        screenVisibleFrame: CGRect,
        siblingFrames: [CGRect],
        threshold: CGFloat = PinConstants.snapThreshold
    ) -> CGPoint {
        let margin = PinConstants.screenSnapMargin
        let gap = PinConstants.pinSnapGap
        let w = movingSize.width
        let h = movingSize.height

        var xCandidates: [CGFloat] = [
            screenVisibleFrame.minX + margin,
            screenVisibleFrame.maxX - margin - w,
            screenVisibleFrame.minX,
            screenVisibleFrame.maxX - w
        ]
        var yCandidates: [CGFloat] = [
            screenVisibleFrame.minY + margin,
            screenVisibleFrame.maxY - margin - h,
            screenVisibleFrame.minY,
            screenVisibleFrame.maxY - h
        ]

        let proposedMinY = proposedOrigin.y
        let proposedMaxY = proposedOrigin.y + h
        let proposedMinX = proposedOrigin.x
        let proposedMaxX = proposedOrigin.x + w
        let sameScreenBounds = screenVisibleFrame.insetBy(dx: -48, dy: -48)

        for other in siblingFrames where other.width > 1 && other.height > 1 && other.intersects(sameScreenBounds) {
            let verticalProximity = max(0, max(other.minY - proposedMaxY, proposedMinY - other.maxY))
            let horizontalProximity = max(0, max(other.minX - proposedMaxX, proposedMinX - other.maxX))

            // Column edge & center alignment across the active screen
            xCandidates.append(other.minX)
            xCandidates.append(other.maxX - w)
            xCandidates.append((other.midX - w * 0.5).rounded())

            if verticalProximity <= 160 {
                // Side-by-side adjacency (8pt comfortable gap & flush abutment)
                xCandidates.append(other.maxX + gap)
                xCandidates.append(other.minX - gap - w)
                xCandidates.append(other.maxX)
                xCandidates.append(other.minX - w)
            }

            // Row edge & center alignment across the active screen
            yCandidates.append(other.maxY - h)
            yCandidates.append(other.minY)
            yCandidates.append((other.midY - h * 0.5).rounded())

            if horizontalProximity <= 160 {
                // Stacked adjacency (8pt comfortable gap & flush abutment)
                yCandidates.append(other.maxY + gap)
                yCandidates.append(other.minY - gap - h)
                yCandidates.append(other.maxY)
                yCandidates.append(other.minY - h)
            }
        }

        let snappedX = closestSnapCandidate(to: proposedOrigin.x, candidates: xCandidates, threshold: threshold)
        let snappedY = closestSnapCandidate(to: proposedOrigin.y, candidates: yCandidates, threshold: threshold)
        return CGPoint(x: snappedX.rounded(), y: snappedY.rounded())
    }

    private static func closestSnapCandidate(
        to value: CGFloat,
        candidates: [CGFloat],
        threshold: CGFloat
    ) -> CGFloat {
        var bestValue = value
        var bestDistance = threshold + 0.001
        for candidate in candidates {
            let dist = abs(value - candidate)
            if dist <= threshold && dist < bestDistance {
                bestDistance = dist
                bestValue = candidate
            }
        }
        return bestValue
    }

    // MARK: - Placement & Typography

    /// How much a pin of this size must shrink to be drawable. 1 if it already is.
    static func drawableScale(for size: CGSize) -> CGFloat {
        min(1, (PinConstants.maxPinArea / max(size.width * size.height, 1)).squareRoot())
    }

    static func initialImagePlacement(
        basePointSize: CGSize,
        cascadeIndex: Int,
        near point: CGPoint? = nil
    ) -> (frame: CGRect, zoomScale: CGFloat) {
        let screen = activeScreen(containing: point)
        let visible = screen.visibleFrame
        let maxW = max(200, visible.width * 0.72)
        let maxH = max(160, visible.height * 0.72)

        let safeBaseW = max(basePointSize.width, 1)
        let safeBaseH = max(basePointSize.height, 1)
        let fitScale = min(1.0, min(maxW / safeBaseW, maxH / safeBaseH))
        let zoom = clamp(fitScale, min: PinConstants.minZoom, max: PinConstants.maxZoom)

        let displaySize = CGSize(
            width: max(PinConstants.minPinDimension, (safeBaseW * zoom).rounded()),
            height: max(PinConstants.minPinDimension, (safeBaseH * zoom).rounded())
        )
        let step = CGFloat(cascadeIndex % 8) * PinConstants.cascadeOffset
        let centerX = visible.midX - displaySize.width / 2 + step - PinConstants.cascadeOffset * 2
        let centerY = visible.midY - displaySize.height / 2 - step + PinConstants.cascadeOffset * 2
        let origin = clampedOrigin(
            CGPoint(x: centerX, y: centerY),
            size: displaySize,
            within: visible,
            margin: PinConstants.screenSnapMargin
        )
        return (CGRect(origin: origin, size: displaySize), zoom)
    }

    static func looksLikeCodeSnippet(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }

        // JSON / Array payload
        if (trimmed.hasPrefix("{") && trimmed.hasSuffix("}") && trimmed.contains(":"))
            || (trimmed.hasPrefix("[") && trimmed.hasSuffix("]") && (trimmed.contains("{") || trimmed.contains("\""))) {
            return true
        }

        // Shell / CLI / Shebang prefixes
        let shellPrefixes = [
            "#!/", "$ ", "% ", "brew ", "git ", "swift ", "xcodebuild ", "bash ", "zsh ",
            "curl ", "docker ", "npm ", "pnpm ", "yarn ", "cargo ", "python", "pip ",
            "export ", "cd ", "sudo ", "defaults write ", "launchctl "
        ]
        let lower = trimmed.lowercased()
        if shellPrefixes.contains(where: { lower.hasPrefix($0) }) {
            return true
        }

        var score = 0
        let syntaxTokens = [
            "->", "=>", "===", "!==", " == ", " != ", " <= ", " >= ", " += ",
            "&&", "||", "::", "//", "/*", "</", "() {", "};", "#include ", "@MainActor", "@Published"
        ]
        for token in syntaxTokens where trimmed.contains(token) {
            score += 2
            if score >= 2 { return true }
        }

        let lineLeadKeywords = [
            "func ", "let ", "var ", "import ", "struct ", "class ", "enum ", "protocol ",
            "extension ", "return ", "guard ", "public ", "private ", "internal ", "package ",
            "const ", "async ", "await ", "def ", "from ", "print(", "console.log(",
            "select ", "insert ", "update ", "delete "
        ]
        let lines = trimmed.components(separatedBy: .newlines)
        var codeLineHits = 0
        var indentedLines = 0
        var structuralEndingLines = 0

        for rawLine in lines {
            let stripped = rawLine.trimmingCharacters(in: .whitespaces)
            guard !stripped.isEmpty else { continue }
            if rawLine.hasPrefix("  ") || rawLine.hasPrefix("\t") {
                indentedLines += 1
            }
            if stripped.hasPrefix("//")
                || stripped.hasPrefix("#include ")
                || stripped.hasPrefix("#define ")
                || stripped.hasPrefix("#pragma ")
                || (stripped.hasPrefix("@") && !stripped.contains(" ")) {
                codeLineHits += 1
            } else {
                let lowerLine = stripped.lowercased()
                if lineLeadKeywords.contains(where: { lowerLine.hasPrefix($0) }) {
                    codeLineHits += 1
                }
            }
            let looksLikeCallEnd = stripped.hasSuffix(")") && stripped.contains("(") && !stripped.hasPrefix("(")
            if stripped.hasSuffix("{") || stripped.hasSuffix("}") || stripped.hasSuffix(";") || looksLikeCallEnd {
                structuralEndingLines += 1
            }
        }

        if codeLineHits >= 2 { return true }
        if codeLineHits >= 1 && (structuralEndingLines >= 1 || trimmed.contains(" = ")) { return true }
        if lines.count >= 2 && indentedLines >= 2 && structuralEndingLines >= 1 { return true }
        if lines.count >= 2 && structuralEndingLines >= 3 { return true }

        return false
    }

    static func textTypography(for text: String, zoomScale: CGFloat) -> (font: NSFont, lineSpacing: CGFloat, isCode: Bool) {
        let isCode = looksLikeCodeSnippet(text)
        let clampedScale = clamp(zoomScale, min: PinConstants.minZoom, max: PinConstants.maxZoom)
        if isCode {
            let size = max(9.5, PinConstants.baseCodeFontSize * clampedScale)
            return (NSFont.monospacedSystemFont(ofSize: size, weight: .regular), max(2.0, 3.5 * clampedScale), true)
        } else {
            let size = max(10.0, PinConstants.baseTextFontSize * clampedScale)
            return (NSFont.systemFont(ofSize: size, weight: .regular), max(2.5, 4.5 * clampedScale), false)
        }
    }

    static func textMetadataTitle(for text: String) -> String {
        let visibleCount = text.filter { !$0.isNewline }.count
        return "文本贴图 · \(visibleCount) 字"
    }

    static func measureTextPinSize(for text: String, zoomScale: CGFloat, maxScreenWidth: CGFloat) -> CGSize {
        let typo = textTypography(for: text, zoomScale: zoomScale)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = typo.lineSpacing
        paragraph.lineBreakMode = .byWordWrapping

        // Exact horizontal chrome inside PinTextCardView: 12+12 scrollView + 4+4 containerInset + 2+2 lineFragmentPadding = 36pt
        let exactHorizontalChrome: CGFloat = 36.0
        // 30pt metadata header + 6.5pt top + 10pt bottom + 4+4 containerInset + 4pt breathing room
        let verticalChrome: CGFloat = PinConstants.textHeaderHeight + 28.0

        let scaleFactor = max(0.78, min(zoomScale, 2.0))
        let maxWidthCap = min(typo.isCode ? 660.0 : 580.0, max(240.0, maxScreenWidth * 0.68))
        // Allow code pins up to 560pt at 100% zoom so 55-68 col lines fit cleanly on single lines without wrapping
        let baseMaxWidth: CGFloat = typo.isCode ? 560.0 : PinConstants.defaultTextWidth
        let maxCardWidth = clamp(
            baseMaxWidth * scaleFactor,
            min: 204.0,
            max: maxWidthCap
        )

        let rawSample = text.isEmpty ? " " : text
        let displaySample = typo.isCode ? PinCodeSyntaxHighlighter.insertPunctuationSoftBreaks(in: rawSample) : rawSample

        // Measure longest unwrapped line so short snippets stay compact while 55-68 col code lines expand up to maxCardWidth
        let measureFont = typo.isCode
            ? NSFont.monospacedSystemFont(ofSize: typo.font.pointSize, weight: .medium)
            : typo.font
        let maxUnwrappedLineWidth: CGFloat = rawSample
            .components(separatedBy: "\n")
            .map { line -> CGFloat in
                let w = (line as NSString).size(withAttributes: [.font: measureFont]).width
                return ceil(w)
            }
            .max() ?? 120.0

        let desiredWidth = clamp(
            maxUnwrappedLineWidth + exactHorizontalChrome + (typo.isCode ? 28.0 : 12.0),
            min: typo.isCode ? 224.0 : 204.0,
            max: maxCardWidth
        )
        let innerTextWidth = max(120.0, desiredWidth - exactHorizontalChrome)

        let attributed = NSAttributedString(
            string: displaySample,
            attributes: [
                .font: typo.font,
                .paragraphStyle: paragraph
            ]
        )
        let bounding = attributed.boundingRect(
            with: CGSize(width: innerTextWidth, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        )
        let desiredHeight = clamp(
            ceil(bounding.height) + verticalChrome,
            min: PinConstants.defaultTextMinHeight,
            max: PinConstants.defaultTextMaxHeight
        )
        return CGSize(width: desiredWidth.rounded(), height: desiredHeight.rounded())
    }

    static func initialTextPlacement(
        text: String,
        near point: CGPoint?,
        cascadeIndex: Int
    ) -> CGRect {
        let screen = activeScreen(containing: point)
        let visible = screen.visibleFrame
        let size = measureTextPinSize(for: text, zoomScale: 1.0, maxScreenWidth: visible.width)
        let step = CGFloat(cascadeIndex % 8) * PinConstants.cascadeOffset
        let rawOrigin: CGPoint
        if let point {
            rawOrigin = CGPoint(x: point.x - size.width / 2, y: point.y - size.height / 2)
        } else {
            rawOrigin = CGPoint(
                x: visible.midX - size.width / 2 + step - PinConstants.cascadeOffset * 2,
                y: visible.midY - size.height / 2 - step + PinConstants.cascadeOffset * 2
            )
        }
        let origin = clampedOrigin(
            rawOrigin,
            size: size,
            within: visible,
            margin: PinConstants.screenSnapMargin
        )
        return CGRect(origin: origin, size: size)
    }

    // MARK: - Image & Drag-Out Export

    static func pngData(from cgImage: CGImage, dpiScale: CGFloat) -> Data? {
        let dpi = max(72.0, Double(dpiScale) * 72.0)
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(
            data,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            return nil
        }
        let props: [CFString: Any] = [
            kCGImagePropertyDPIWidth: dpi,
            kCGImagePropertyDPIHeight: dpi
        ]
        CGImageDestinationAddImage(dest, cgImage, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return data as Data
    }

    static func writeDragOutTempPNG(cgImage: CGImage, dpiScale: CGFloat) -> (fileURL: URL, pngData: Data)? {
        guard let data = pngData(from: cgImage, dpiScale: dpiScale) else { return nil }
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("ClipPinDragOut", isDirectory: true)
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        } catch {
            return nil
        }

        // Prune temporary drag-out files older than 30 minutes to keep disk footprint tidy.
        let cutoff = Date().addingTimeInterval(-1800)
        if let existing = try? fm.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) {
            for url in existing {
                if let modDate = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate,
                   modDate < cutoff {
                    try? fm.removeItem(at: url)
                }
            }
        }

        let baseName = (defaultPNGFileName() as NSString).deletingPathExtension
        var fileURL = dir.appendingPathComponent("\(baseName).png")
        var suffix = 2
        while fm.fileExists(atPath: fileURL.path) {
            fileURL = dir.appendingPathComponent("\(baseName)-\(suffix).png")
            suffix += 1
        }

        do {
            try data.write(to: fileURL, options: .atomic)
            return (fileURL, data)
        } catch {
            return nil
        }
    }

    static func makeDragPreviewImage(from cgImage: CGImage, fitting maxSize: CGSize) -> NSImage {
        let srcW = max(1, CGFloat(cgImage.width))
        let srcH = max(1, CGFloat(cgImage.height))
        let ratio = min(maxSize.width / srcW, maxSize.height / srcH)
        let logicalSize = NSSize(
            width: max(28, (srcW * ratio).rounded()),
            height: max(28, (srcH * ratio).rounded())
        )
        return NSImage(size: logicalSize, flipped: false) { rect in
            let path = NSBezierPath(roundedRect: rect, xRadius: 8, yRadius: 8)
            path.addClip()
            if let ctx = NSGraphicsContext.current?.cgContext {
                ctx.interpolationQuality = .high
                ctx.draw(cgImage, in: rect)
            }
            NSColor.white.withAlphaComponent(0.35).setStroke()
            path.lineWidth = 1.0
            path.stroke()
            return true
        }
    }

    static func makeTextDragPreviewImage(snippet: String) -> NSImage {
        let previewText = singleLineSnippet(from: snippet, maxLength: 26)
        let size = NSSize(width: 210, height: 40)
        return NSImage(size: size, flipped: false) { rect in
            let card = rect.insetBy(dx: 1, dy: 1)
            let path = NSBezierPath(roundedRect: card, xRadius: 10, yRadius: 10)
            NSColor(calibratedWhite: 0.14, alpha: 0.90).setFill()
            path.fill()
            NSColor.white.withAlphaComponent(0.22).setStroke()
            path.lineWidth = 1.0
            path.stroke()

            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 12, weight: .medium),
                .foregroundColor: NSColor.white
            ]
            let attrStr = NSAttributedString(string: previewText, attributes: attrs)
            let textSize = attrStr.size()
            let drawRect = NSRect(
                x: 12,
                y: (size.height - textSize.height) * 0.5,
                width: size.width - 24,
                height: textSize.height
            )
            attrStr.draw(with: drawRect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
            return true
        }
    }

    static func loadCGImageAndDPI(from url: URL) -> (image: CGImage, dpiScale: CGFloat)? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return nil
        }
        var dpiScale: CGFloat = 2.0
        if let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let dpiWidth = props[kCGImagePropertyDPIWidth] as? Double,
           dpiWidth >= 72.0 {
            dpiScale = CGFloat((dpiWidth / 72.0).rounded())
            if dpiScale < 1.0 { dpiScale = 1.0 }
        }
        return (cgImage, dpiScale)
    }

    static func defaultPNGFileName() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        return "ClipPin_Pin_\(formatter.string(from: Date())).png"
    }

    static func singleLineSnippet(from text: String, maxLength: Int = 18) -> String {
        let collapsed = text
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\t", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if collapsed.isEmpty { return "空文本" }
        if collapsed.count <= maxLength { return collapsed }
        return String(collapsed.prefix(maxLength)) + "…"
    }

    static func makeThumbnail(from cgImage: CGImage, maxPixelSize: CGFloat = 48) -> NSImage {
        let side = max(2, Int(maxPixelSize.rounded()))
        let srcW = CGFloat(max(1, cgImage.width))
        let srcH = CGFloat(max(1, cgImage.height))
        // Aspect-fill center crop so circular/rounded mini-pill thumbnails fill cleanly edge-to-edge
        let fillScale = max(CGFloat(side) / srcW, CGFloat(side) / srcH)
        let drawW = srcW * fillScale
        let drawH = srcH * fillScale
        let drawRect = CGRect(
            x: (CGFloat(side) - drawW) * 0.5,
            y: (CGFloat(side) - drawH) * 0.5,
            width: drawW,
            height: drawH
        )

        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: side,
            pixelsHigh: side,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .calibratedRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        )
        let logicalSide = max(1.0, CGFloat(side) / 2.0)
        let image = NSImage(size: NSSize(width: logicalSide, height: logicalSide))
        if let rep, let ctx = NSGraphicsContext(bitmapImageRep: rep) {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = ctx
            ctx.cgContext.interpolationQuality = .high
            ctx.cgContext.draw(cgImage, in: drawRect)
            NSGraphicsContext.restoreGraphicsState()
            rep.size = NSSize(width: logicalSide, height: logicalSide)
            image.addRepresentation(rep)
        } else {
            return NSImage(cgImage: cgImage, size: NSSize(width: 22, height: 22))
        }
        return image
    }

    static func viewRect(fromVisionNormalized rect: CGRect, in bounds: CGRect) -> CGRect {
        CGRect(
            x: bounds.minX + rect.origin.x * bounds.width,
            y: bounds.minY + rect.origin.y * bounds.height,
            width: rect.width * bounds.width,
            height: rect.height * bounds.height
        )
    }

    static func visionTimestamp() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm:ss"
        return formatter.string(from: Date())
    }

    // MARK: - Lossless 90° Image & Vector Annotation Rotation

    /// Losslessly rotates `cgImage` by exact 90° clockwise or counter-clockwise pixel transposition.
    static func rotateCGImage90(_ cgImage: CGImage, clockwise: Bool) -> CGImage? {
        let srcW = cgImage.width
        let srcH = cgImage.height
        guard srcW >= 1, srcH >= 1 else { return nil }

        let dstW = srcH
        let dstH = srcW
        let colorSpace: CGColorSpace = {
            if let cs = cgImage.colorSpace, cs.model == .rgb {
                return cs
            }
            return CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        }()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue

        guard let ctx = CGContext(
            data: nil,
            width: dstW,
            height: dstH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return nil
        }

        ctx.interpolationQuality = .none
        ctx.setAllowsAntialiasing(false)
        ctx.setShouldAntialias(false)

        // Exact integer-coefficient orthonormal transform (zero sin/cos floating-point drift):
        // Bottom-left CGContext space:
        //   CW:  (x, y) -> (y, srcW - x)
        //   CCW: (x, y) -> (srcH - y, x)
        let transform: CGAffineTransform
        if clockwise {
            transform = CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: CGFloat(srcW))
        } else {
            transform = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: CGFloat(srcH), ty: 0)
        }
        ctx.concatenate(transform)
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: srcW, height: srcH))
        return ctx.makeImage()
    }

    /// Rotates a top-left-origin normalized point `(0...1, 0...1)` by 90°.
    /// - Clockwise: `(x, y) -> (1 - y, x)`
    /// - Counter-clockwise: `(x, y) -> (y, 1 - x)`
    static func rotateNormalizedPoint(_ point: NormalizedPoint, clockwise: Bool) -> NormalizedPoint {
        if clockwise {
            return NormalizedPoint(x: 1.0 - point.y, y: point.x)
        } else {
            return NormalizedPoint(x: point.y, y: 1.0 - point.x)
        }
    }

    /// Rotates a top-left-origin normalized rectangle by 90°, swapping normalized `width` and `height`.
    static func rotateNormalizedRect(_ rect: NormalizedRect, clockwise: Bool) -> NormalizedRect {
        let s = rect.standardized
        if clockwise {
            return NormalizedRect(
                x: 1.0 - (s.y + s.height),
                y: s.x,
                width: s.height,
                height: s.width
            )
        } else {
            return NormalizedRect(
                x: s.y,
                y: 1.0 - (s.x + s.width),
                width: s.height,
                height: s.width
            )
        }
    }

    /// Transforms every vector item in `AnnotationDocument` around a 90° rotation without flattening.
    static func rotateAnnotationDocument90(
        _ document: AnnotationDocument,
        clockwise: Bool,
        oldImagePointSize: CGSize? = nil
    ) -> AnnotationDocument {
        guard !document.items.isEmpty else { return document }
        let rotatedItems = document.items.map { item -> AnnotationItem in
            let nextPayload: AnnotationItemPayload
            switch item.payload {
            case let .shape(kind, rect, color, lineWidth, isFilled, isRounded):
                nextPayload = .shape(
                    kind: kind,
                    rect: rotateNormalizedRect(rect, clockwise: clockwise),
                    color: color,
                    lineWidth: lineWidth,
                    isFilled: isFilled,
                    isRounded: isRounded
                )

            case let .spotlight(mode, rect, color, opacity, isRounded):
                nextPayload = .spotlight(
                    mode: mode,
                    rect: rotateNormalizedRect(rect, clockwise: clockwise),
                    color: color,
                    opacity: opacity,
                    isRounded: isRounded
                )

            case let .arrow(start, end, color, lineWidth, hasArrowhead):
                nextPayload = .arrow(
                    start: rotateNormalizedPoint(start, clockwise: clockwise),
                    end: rotateNormalizedPoint(end, clockwise: clockwise),
                    color: color,
                    lineWidth: lineWidth,
                    hasArrowhead: hasArrowhead
                )

            case let .polyline(points, color, lineWidth, hasArrowhead):
                nextPayload = .polyline(
                    points: points.map { rotateNormalizedPoint($0, clockwise: clockwise) },
                    color: color,
                    lineWidth: lineWidth,
                    hasArrowhead: hasArrowhead
                )

            case let .stroke(points, isMarker, color, lineWidth):
                nextPayload = .stroke(
                    points: points.map { rotateNormalizedPoint($0, clockwise: clockwise) },
                    isMarker: isMarker,
                    color: color,
                    lineWidth: lineWidth
                )

            case let .magnifier(
                sourceCenter,
                sourceRadiusRatio,
                lensCenter,
                lensRadiusRatio,
                zoom,
                shape,
                borderColor,
                borderWidth
            ):
                nextPayload = .magnifier(
                    sourceCenter: rotateNormalizedPoint(sourceCenter, clockwise: clockwise),
                    sourceRadiusRatio: sourceRadiusRatio,
                    lensCenter: rotateNormalizedPoint(lensCenter, clockwise: clockwise),
                    lensRadiusRatio: lensRadiusRatio,
                    zoom: zoom,
                    shape: shape,
                    borderColor: borderColor,
                    borderWidth: borderWidth
                )

            case let .text(origin, text, fontSize, isBold, color, hasPillBackground):
                let rotatedOrigin: NormalizedPoint
                if let oldSize = oldImagePointSize, oldSize.width > 4, oldSize.height > 4 {
                    let font = NSFont.systemFont(
                        ofSize: max(8.0, CGFloat(fontSize)),
                        weight: isBold ? .bold : .medium
                    )
                    let rawTextSize = (text as NSString).size(withAttributes: [.font: font])
                    let padX: CGFloat = hasPillBackground ? max(8.0, CGFloat(fontSize) * 0.45) : 2.0
                    let padY: CGFloat = hasPillBackground ? max(4.0, CGFloat(fontSize) * 0.24) : 1.0
                    let boxW = Double(rawTextSize.width + padX * 2.0)
                    let boxH = Double(rawTextSize.height + padY * 2.0)
                    let oldW = Double(oldSize.width)
                    let oldH = Double(oldSize.height)
                    let newW = oldH
                    let newH = oldW

                    let oldCenter = NormalizedPoint(
                        x: origin.x + 0.5 * (boxW / oldW),
                        y: origin.y + 0.5 * (boxH / oldH)
                    )
                    let newCenter = rotateNormalizedPoint(oldCenter, clockwise: clockwise)
                    let unclampedX = newCenter.x - 0.5 * (boxW / newW)
                    let unclampedY = newCenter.y - 0.5 * (boxH / newH)
                    let maxX = max(0.0, 1.0 - min(1.0, boxW / newW))
                    let maxY = max(0.0, 1.0 - min(1.0, boxH / newH))
                    rotatedOrigin = NormalizedPoint(
                        x: min(max(unclampedX, 0.0), maxX),
                        y: min(max(unclampedY, 0.0), maxY)
                    )
                } else {
                    rotatedOrigin = rotateNormalizedPoint(origin, clockwise: clockwise).clamped()
                }
                nextPayload = .text(
                    origin: rotatedOrigin,
                    text: text,
                    fontSize: fontSize,
                    isBold: isBold,
                    color: color,
                    hasPillBackground: hasPillBackground
                )

            case let .serial(center, number, radiusPoints, color, isFilled):
                nextPayload = .serial(
                    center: rotateNormalizedPoint(center, clockwise: clockwise),
                    number: number,
                    radiusPoints: radiusPoints,
                    color: color,
                    isFilled: isFilled
                )

            case let .mosaicRect(rect, mode, strength, autoRedactionID):
                nextPayload = .mosaicRect(
                    rect: rotateNormalizedRect(rect, clockwise: clockwise),
                    mode: mode,
                    strength: strength,
                    autoRedactionID: autoRedactionID
                )

            case let .mosaicBrush(points, mode, strength, brushWidth):
                nextPayload = .mosaicBrush(
                    points: points.map { rotateNormalizedPoint($0, clockwise: clockwise) },
                    mode: mode,
                    strength: strength,
                    brushWidth: brushWidth
                )
            }
            return AnnotationItem(id: item.id, payload: nextPayload)
        }

        return AnnotationDocument(
            items: rotatedItems,
            watermark: document.watermark,
            serialNextNumber: document.serialNextNumber
        )
    }
}
