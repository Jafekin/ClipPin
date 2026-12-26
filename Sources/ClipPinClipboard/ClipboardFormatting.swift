import AppKit
import ClipPinCore
import Foundation

enum ClipboardFormatting {
    private static let chineseDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateStyle = .long
        formatter.timeStyle = .short
        return formatter
    }()

    static func formatChineseDate(_ date: Date) -> String {
        chineseDateFormatter.string(from: date)
    }

    static func singleLinePreview(for record: ClipboardItemRecord) -> String {
        switch record.contentType {
        case .text:
            let raw = record.textContent ?? ""
            let collapsed = collapseWhitespace(raw)
            return collapsed.isEmpty ? "（空白文本）" : collapsed
        case .file:
            let raw = record.textContent ?? ""
            let collapsed = collapseWhitespace(raw)
            return collapsed.isEmpty ? "（文件）" : collapsed
        case .image:
            if let ocr = record.ocrText, !ocr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return collapseWhitespace(ocr)
            }
            if record.imageWidth > 0 && record.imageHeight > 0 {
                return "图片 \(record.imageWidth) × \(record.imageHeight)"
            }
            return "图片"
        }
    }

    static func collapseWhitespace(_ input: String) -> String {
        let components = input.components(separatedBy: .whitespacesAndNewlines)
        return components.filter { !$0.isEmpty }.joined(separator: " ")
    }

    static func shortcutLabel(forRow index: Int) -> String? {
        guard index >= 0 && index < 9 else { return nil }
        return "⇧⌘ \(index + 1)"
    }

    static func rowHeight(
        for record: ClipboardItemRecord,
        thumbnail: NSImage?,
        maxWidth: CGFloat,
        maxHeight: CGFloat
    ) -> CGFloat {
        guard record.contentType == .image else { return 29 }
        let thumb = thumbnailDisplaySize(
            record: record,
            image: thumbnail,
            maxWidth: maxWidth,
            maxHeight: maxHeight
        )
        return max(36, thumb.height + 10)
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
        image: NSImage?,
        maxWidth: CGFloat,
        maxHeight: CGFloat
    ) -> NSSize {
        let pixelW: CGFloat
        let pixelH: CGFloat
        if record.imageWidth > 0 && record.imageHeight > 0 {
            pixelW = CGFloat(record.imageWidth)
            pixelH = CGFloat(record.imageHeight)
        } else if let size = image?.size, size.width > 0 && size.height > 0 {
            pixelW = size.width
            pixelH = size.height
        } else {
            return NSSize(width: min(72, maxWidth), height: maxHeight)
        }

        let aspect = pixelW / pixelH
        var targetH = maxHeight
        var targetW = targetH * aspect

        if targetW > maxWidth {
            targetW = maxWidth
            targetH = targetW / aspect
        }
        if targetH < 24 {
            targetH = 24
            targetW = min(maxWidth, max(28, targetH * aspect))
        }
        if targetW < 28 {
            targetW = 28
        }
        return NSSize(width: round(targetW), height: round(targetH))
    }

    static func appIcon(for bundleID: String?) -> NSImage {
        if let bundleID = bundleID, !bundleID.isEmpty,
           let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            let icon = NSWorkspace.shared.icon(forFile: appURL.path)
            if let copy = icon.copy() as? NSImage {
                copy.size = NSSize(width: 14, height: 14)
                return copy
            }
        }
        let fallback = NSImage(systemSymbolName: "app", accessibilityDescription: "应用图标") ?? NSImage()
        fallback.size = NSSize(width: 14, height: 14)
        fallback.isTemplate = true
        return fallback
    }

    static func imageMetadataSummary(for record: ClipboardItemRecord) -> String? {
        guard record.contentType == .image, record.imageWidth > 0, record.imageHeight > 0 else {
            return nil
        }
        var parts = ["\(record.imageWidth) × \(record.imageHeight)"]
        if record.byteSize > 0 {
            let formatter = ByteCountFormatter()
            formatter.allowedUnits = [.useKB, .useMB]
            formatter.countStyle = .file
            parts.append(formatter.string(fromByteCount: Int64(record.byteSize)))
        }
        return parts.joined(separator: " · ")
    }
}
