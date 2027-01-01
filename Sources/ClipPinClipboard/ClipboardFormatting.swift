import AppKit
import ClipPinCore
import Foundation
import UniformTypeIdentifiers

enum ClipboardFormatting {
    private static let chineseDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter
    }()

    static func formatChineseDate(_ date: Date, relativeTo now: Date = Date()) -> String {
        let full = chineseDateFormatter.string(from: date)
        let elapsed = now.timeIntervalSince(date)
        guard elapsed >= 0 else { return full }
        if elapsed < 45 {
            return "刚刚 · \(full)"
        } else if elapsed < 3600 {
            return "\(max(1, Int(elapsed / 60))) 分钟前 · \(full)"
        } else if elapsed < 86400 {
            return "\(max(1, Int(elapsed / 3600))) 小时前 · \(full)"
        }
        return full
    }

    static func formatBytes(_ byteCount: Int64) -> String {
        guard byteCount > 0 else { return "0 B" }
        if byteCount < 1024 {
            return "\(byteCount) B"
        }
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useKB, .useMB, .useGB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: byteCount)
    }

    static func singleLinePreview(
        for record: ClipboardItemRecord,
        semantic: ClipboardSemanticContent
    ) -> String {
        switch semantic {
        case .color(let color):
            return color.rawText

        case .timestamp(let ts):
            return ts.rawText

        case .jwt(let jwt):
            return jwt.rawText

        case .file(let summary):
            let primary = summary.primaryEntry.fileName
            if summary.entries.count > 1 {
                return "\(primary) 等 \(summary.entries.count) 个项目"
            }
            return primary

        case .url(let summary):
            return summary.rawString

        case .image:
            if let ocr = record.ocrText, !ocr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return collapseWhitespace(ocr)
            }
            if record.imageWidth > 0 && record.imageHeight > 0 {
                return "图片 \(record.imageWidth) × \(record.imageHeight)"
            }
            return "图片"

        case .text:
            let raw = record.textContent ?? ""
            let collapsed = collapseWhitespace(raw)
            return collapsed.isEmpty ? "（空白文本）" : collapsed
        }
    }

    static func rowInlineSubtitle(
        for record: ClipboardItemRecord,
        semantic: ClipboardSemanticContent
    ) -> String? {
        switch semantic {
        case .color(let color):
            return color.compactRGBBadge
        case .timestamp(let ts):
            return ts.localFormattedString
        case .jwt(let jwt):
            return jwt.compactRowSubtitle()
        case .file(let summary):
            if !summary.anyExists {
                return "未找到"
            }
            if summary.entries.count == 1, let size = summary.primaryEntry.byteSize, size > 0 {
                return formatBytes(size)
            }
            return nil
        case .image:
            return imageMetadataSummary(for: record)
        case .url, .text:
            return nil
        }
    }

    static func previewHeaderSummary(
        for record: ClipboardItemRecord,
        semantic: ClipboardSemanticContent
    ) -> String {
        switch semantic {
        case .image:
            var parts: [String] = []
            if record.imageWidth > 0 && record.imageHeight > 0 {
                parts.append("\(record.imageWidth) × \(record.imageHeight)")
            }
            if record.byteSize > 0 {
                parts.append(formatBytes(Int64(record.byteSize)))
            }
            return parts.joined(separator: " · ")

        case .color(let color):
            if color.alpha < 0.999 {
                return "sRGB · 透明度 \(Int(round(color.alpha * 100)))%"
            }
            return "sRGB 色值"

        case .timestamp(let ts):
            return ts.isMilliseconds ? "毫秒级 (13 位)" : "秒级 (10 位)"

        case .jwt:
            return "未验证签名"

        case .file(let summary):
            if summary.entries.count > 1 {
                let existingCount = summary.existingURLs.count
                return "\(existingCount)/\(summary.entries.count) 项就绪"
            }
            let entry = summary.primaryEntry
            if entry.exists, let size = entry.byteSize, size > 0 {
                return formatBytes(size)
            }
            return entry.exists ? "已就绪" : "未找到"

        case .url(let summary):
            return summary.isSecureHTTPS ? "HTTPS" : "HTTP 明文"

        case .text(_, let charCount, let lineCount):
            var parts = ["\(charCount) 字符", "\(lineCount) 行"]
            if record.byteSize > 0 {
                parts.append(formatBytes(Int64(record.byteSize)))
            }
            return parts.joined(separator: " · ")
        }
    }

    static func collapseWhitespace(_ input: String) -> String {
        let components = input.components(separatedBy: .whitespacesAndNewlines)
        return components.filter { !$0.isEmpty }.joined(separator: " ")
    }

    static func shortcutLabel(forRow index: Int) -> String? {
        guard index >= 0 && index < 9 else { return nil }
        return "⇧⌘\(index + 1)"
    }

    static func rowHeight(
        for record: ClipboardItemRecord,
        thumbnail: NSImage?,
        fileImageSize: NSSize?,
        maxWidth: CGFloat,
        maxHeight: CGFloat
    ) -> CGFloat {
        guard record.contentType == .image || fileImageSize != nil else {
            return ClipboardRowCellView.textRowHeight
        }
        let thumb = thumbnailDisplaySize(
            record: record,
            imageSize: fileImageSize ?? thumbnail?.size,
            maxWidth: maxWidth,
            maxHeight: maxHeight
        )
        return max(44, thumb.height + 12)
    }

    static func matchesQuery(_ record: ClipboardItemRecord, query: String) -> Bool {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }
        let needle = trimmed.lowercased()
        if let text = record.textContent, text.lowercased().contains(needle) {
            return true
        }
        if let appName = record.sourceAppName, appName.lowercased().contains(needle) {
            return true
        }
        if let bundleID = record.sourceAppBundleID, bundleID.lowercased().contains(needle) {
            return true
        }
        if let ocr = record.ocrText, ocr.lowercased().contains(needle) {
            return true
        }
        return false
    }

    static func thumbnailDisplaySize(
        record: ClipboardItemRecord,
        imageSize: NSSize?,
        maxWidth: CGFloat,
        maxHeight: CGFloat
    ) -> NSSize {
        let pixelW: CGFloat
        let pixelH: CGFloat
        if record.imageWidth > 0 && record.imageHeight > 0 {
            pixelW = CGFloat(record.imageWidth)
            pixelH = CGFloat(record.imageHeight)
        } else if let size = imageSize, size.width > 0 && size.height > 0 {
            pixelW = size.width
            pixelH = size.height
        } else {
            return NSSize(width: min(68, maxWidth), height: maxHeight)
        }

        let aspect = max(0.15, min(pixelW / max(pixelH, 1), 8.0))
        var targetH = maxHeight
        var targetW = targetH * aspect

        if targetW > maxWidth {
            targetW = maxWidth
            targetH = targetW / aspect
        }
        if targetH < 28 {
            targetH = 28
            targetW = min(maxWidth, max(32, targetH * aspect))
        }
        if targetW < 32 {
            targetW = 32
        }
        return NSSize(width: round(targetW), height: round(targetH))
    }

    static func appIcon(for bundleID: String?) -> NSImage {
        if let bundleID, !bundleID.isEmpty,
           let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            let icon = NSWorkspace.shared.icon(forFile: appURL.path)
            if let copy = icon.copy() as? NSImage {
                copy.size = NSSize(width: 16, height: 16)
                copy.isTemplate = false
                return copy
            }
        }
        if let bundleID, !bundleID.isEmpty, let synthesized = synthesizedAppBadgeIcon(for: bundleID) {
            return synthesized
        }
        let fallback = NSImage(systemSymbolName: "macwindow", accessibilityDescription: "应用图标")
            ?? NSImage(systemSymbolName: "app", accessibilityDescription: "应用图标")
            ?? NSImage()
        fallback.size = NSSize(width: 16, height: 16)
        fallback.isTemplate = true
        return fallback
    }

    private static func synthesizedAppBadgeIcon(for bundleID: String) -> NSImage? {
        let lower = bundleID.lowercased()
        let spec: (top: NSColor, bottom: NSColor, symbol: String)
        if lower.contains("xcode") {
            spec = (
                NSColor(srgbRed: 0.14, green: 0.62, blue: 0.99, alpha: 1.0),
                NSColor(srgbRed: 0.05, green: 0.38, blue: 0.90, alpha: 1.0),
                "hammer.fill"
            )
        } else if lower.contains("terminal") || lower.contains("iterm") {
            spec = (
                NSColor(srgbRed: 0.24, green: 0.26, blue: 0.30, alpha: 1.0),
                NSColor(srgbRed: 0.11, green: 0.12, blue: 0.15, alpha: 1.0),
                "apple.terminal.fill"
            )
        } else {
            return nil
        }

        let size = NSSize(width: 16, height: 16)
        let img = NSImage(size: size, flipped: false) { rect in
            let box = rect.insetBy(dx: 0.5, dy: 0.5)
            let path = NSBezierPath(roundedRect: box, xRadius: 3.8, yRadius: 3.8)
            if let gradient = NSGradient(starting: spec.top, ending: spec.bottom) {
                gradient.draw(in: path, angle: -90)
            } else {
                spec.bottom.setFill()
                path.fill()
            }
            NSColor.white.withAlphaComponent(0.22).setStroke()
            path.lineWidth = 0.5
            path.stroke()

            let cfg = NSImage.SymbolConfiguration(pointSize: 9.5, weight: .bold)
            if let sym = NSImage(systemSymbolName: spec.symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(cfg) {
                let symSize = sym.size
                let drawOrigin = NSPoint(
                    x: (rect.width - symSize.width) / 2,
                    y: (rect.height - symSize.height) / 2
                )
                let tinted = NSImage(size: symSize, flipped: false) { symRect in
                    sym.draw(in: symRect)
                    NSColor.white.setFill()
                    symRect.fill(using: .sourceAtop)
                    return true
                }
                tinted.draw(in: NSRect(origin: drawOrigin, size: symSize))
            }
            return true
        }
        img.isTemplate = false
        return img
    }

    static func fileIcon(for entry: ClipboardFileEntry, size: CGFloat = 16) -> NSImage {
        let baseIcon: NSImage
        if entry.canPreview {
            // This reads the file.
            baseIcon = NSWorkspace.shared.icon(forFile: entry.path)
        } else if entry.isDirectory {
            let ext = (entry.fileName as NSString).pathExtension
            let package = UTType(filenameExtension: ext, conformingTo: .package).flatMap { $0.isDynamic ? nil : $0 }
            baseIcon = NSWorkspace.shared.icon(for: package ?? .folder)
        } else {
            let ext = (entry.fileName as NSString).pathExtension
            if !ext.isEmpty, let utType = UTType(filenameExtension: ext) {
                baseIcon = NSWorkspace.shared.icon(for: utType)
            } else {
                baseIcon = NSWorkspace.shared.icon(for: .data)
            }
        }

        if let copy = baseIcon.copy() as? NSImage {
            copy.size = NSSize(width: size, height: size)
            copy.isTemplate = false
            return copy
        }
        baseIcon.size = NSSize(width: size, height: size)
        return baseIcon
    }

    static func imageMetadataSummary(for record: ClipboardItemRecord) -> String? {
        guard record.contentType == .image else { return nil }
        return imageMetadataSummary(
            width: record.imageWidth, height: record.imageHeight, byteSize: Int64(record.byteSize)
        )
    }

    static func imageMetadataSummary(width: Int, height: Int, byteSize: Int64) -> String? {
        var parts: [String] = []
        if width > 0 && height > 0 {
            parts.append("\(width) × \(height)")
        }
        if byteSize > 0 {
            parts.append(formatBytes(byteSize))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    // MARK: - Spotlight Search Substring Highlighting

    static func searchWindowedPreview(
        _ fullSingleLine: String,
        query: String,
        visibleLeadThreshold: Int = 18,
        leadContextChars: Int = 10
    ) -> String {
        guard let firstMatch = highlightRanges(in: fullSingleLine, query: query).first,
              let swiftRange = Range(firstMatch, in: fullSingleLine) else {
            return fullSingleLine
        }
        let charsBefore = fullSingleLine.distance(from: fullSingleLine.startIndex, to: swiftRange.lowerBound)
        guard charsBefore > visibleLeadThreshold else {
            return fullSingleLine
        }
        let sliceStart = fullSingleLine.index(
            swiftRange.lowerBound,
            offsetBy: -min(leadContextChars, charsBefore)
        )
        let tail = String(fullSingleLine[sliceStart...]).drop(while: { $0 == " " })
        return "…\(tail)"
    }

    static func highlightRanges(in text: String, query: String) -> [NSRange] {
        let trimmed = collapseWhitespace(query)
        guard !trimmed.isEmpty, !text.isEmpty else { return [] }

        let nsText = text as NSString
        let fullLen = nsText.length
        guard fullLen > 0 else { return [] }

        var ranges: [NSRange] = []
        var searchStart = 0
        while searchStart < fullLen {
            let remaining = NSRange(location: searchStart, length: fullLen - searchStart)
            let found = nsText.range(
                of: trimmed,
                options: [.caseInsensitive, .diacriticInsensitive],
                range: remaining
            )
            guard found.location != NSNotFound, found.length > 0 else {
                break
            }
            ranges.append(found)
            searchStart = NSMaxRange(found)
        }
        return ranges
    }

    static func makeHighlightedRowAttributedString(
        text: String,
        query: String,
        pointSize: CGFloat,
        isMonospaced: Bool,
        baseWeight: NSFont.Weight,
        lineBreakMode: NSLineBreakMode,
        baseUnselectedColor: NSColor,
        isSelected: Bool,
        isDark: Bool
    ) -> NSAttributedString? {
        let ranges = highlightRanges(in: text, query: query)
        guard !ranges.isEmpty else { return nil }

        let baseFont: NSFont = isMonospaced
            ? NSFont.monospacedSystemFont(ofSize: pointSize, weight: baseWeight)
            : NSFont.systemFont(ofSize: pointSize, weight: baseWeight)
        let matchWeight: NSFont.Weight = isSelected ? .bold : .semibold
        let matchFont: NSFont = isMonospaced
            ? NSFont.monospacedSystemFont(ofSize: pointSize, weight: matchWeight)
            : NSFont.systemFont(ofSize: pointSize, weight: matchWeight)

        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = lineBreakMode

        let baseColor: NSColor = isSelected
            ? NSColor.white.withAlphaComponent(0.88)
            : baseUnselectedColor

        let result = NSMutableAttributedString(
            string: text,
            attributes: [
                .font: baseFont,
                .foregroundColor: baseColor,
                .paragraphStyle: paragraph,
            ]
        )

        let matchForeground: NSColor
        let matchBackground: NSColor
        if isSelected {
            matchForeground = .white
            matchBackground = NSColor.white.withAlphaComponent(0.26)
        } else if isDark {
            matchForeground = NSColor(srgbRed: 0.44, green: 0.76, blue: 1.0, alpha: 1.0)
            matchBackground = NSColor.controlAccentColor.withAlphaComponent(0.24)
        } else {
            matchForeground = .controlAccentColor
            matchBackground = NSColor.controlAccentColor.withAlphaComponent(0.14)
        }

        for range in ranges {
            result.addAttributes(
                [
                    .font: matchFont,
                    .foregroundColor: matchForeground,
                    .backgroundColor: matchBackground,
                ],
                range: range
            )
        }
        return result
    }
}
