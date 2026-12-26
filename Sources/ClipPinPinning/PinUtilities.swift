import AppKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

enum PinConstants {
    static let minZoom: CGFloat = 0.10
    static let maxZoom: CGFloat = 5.00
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
    static let snapThreshold: CGFloat = 7.0
    static let screenSnapMargin: CGFloat = 8.0
    static let pinSnapGap: CGFloat = 8.0
}

enum PinUtilities {
    static func clamp<T: Comparable>(_ value: T, min minValue: T, max maxValue: T) -> T {
        Swift.max(minValue, Swift.min(maxValue, value))
    }

    static func formatPercentage(_ value: CGFloat) -> String {
        "\(Int((value * 100).rounded()))%"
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

        for other in siblingFrames where other.width > 1 && other.height > 1 {
            let verticalProximity = max(0, max(other.minY - proposedMaxY, proposedMinY - other.maxY))
            let horizontalProximity = max(0, max(other.minX - proposedMaxX, proposedMinX - other.maxX))

            if verticalProximity <= 96 {
                // Side-by-side adjacency (8pt gap & flush edge)
                xCandidates.append(other.maxX + gap)
                xCandidates.append(other.minX - gap - w)
                xCandidates.append(other.maxX)
                xCandidates.append(other.minX - w)
            }
            if verticalProximity <= 640 {
                // Column alignment (left, right, center)
                xCandidates.append(other.minX)
                xCandidates.append(other.maxX - w)
                xCandidates.append((other.midX - w * 0.5).rounded())
            }

            if horizontalProximity <= 96 {
                // Stacked adjacency (8pt gap & flush edge)
                yCandidates.append(other.maxY + gap)
                yCandidates.append(other.minY - gap - h)
                yCandidates.append(other.maxY)
                yCandidates.append(other.minY - h)
            }
            if horizontalProximity <= 640 {
                // Row alignment (top, bottom, center)
                yCandidates.append(other.maxY - h)
                yCandidates.append(other.minY)
                yCandidates.append((other.midY - h * 0.5).rounded())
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

        // 14pt left + 14pt right + 8pt NSTextView container padding + scroller breathing room
        let horizontalChrome: CGFloat = 40.0
        // 30pt metadata header + 10pt top + 14pt bottom + text container inset
        let verticalChrome: CGFloat = PinConstants.textHeaderHeight + 28.0

        let baseWidth: CGFloat = typo.isCode ? 360.0 : PinConstants.defaultTextWidth
        let maxWidthCap = min(600.0, max(240.0, maxScreenWidth * 0.66))
        let targetWidth = clamp(
            baseWidth * max(0.78, min(zoomScale, 2.0)),
            min: 204.0,
            max: maxWidthCap
        )
        let innerWidth = max(120.0, targetWidth - horizontalChrome)
        let sampleText = text.isEmpty ? " " : text
        let attributed = NSAttributedString(
            string: sampleText,
            attributes: [
                .font: typo.font,
                .paragraphStyle: paragraph
            ]
        )
        let bounding = attributed.boundingRect(
            with: CGSize(width: innerWidth, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        )
        let desiredWidth = clamp(
            max(min(ceil(bounding.width) + horizontalChrome + 6.0, targetWidth), 204.0),
            min: 204.0,
            max: targetWidth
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
}
