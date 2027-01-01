import AppKit
import ClipPinCore
import Foundation
import UniformTypeIdentifiers

// MARK: - Filter Category

enum ClipboardFilterCategory: Int, CaseIterable, Equatable {
    case all = 0
    case text = 1
    case image = 2
    case file = 3
    case pinned = 4

    var title: String {
        switch self {
        case .all: return "全部"
        case .text: return "文本"
        case .image: return "图片"
        case .file: return "文件"
        case .pinned: return "已固定"
        }
    }

    var symbolName: String {
        switch self {
        case .all: return "square.grid.2x2"
        case .text: return "text.alignleft"
        case .image: return "photo"
        case .file: return "folder"
        case .pinned: return "pin.fill"
        }
    }

    var shortcutIndex: Int {
        rawValue + 1
    }

    var tooltipText: String {
        "\(title) (⌘\(shortcutIndex) / ⌃\(shortcutIndex))"
    }

    func matches(record: ClipboardItemRecord, semantic: ClipboardSemanticContent) -> Bool {
        switch self {
        case .all:
            return true
        case .text:
            return record.contentType == .text && !semantic.isFile
        case .image:
            return record.contentType == .image
        case .file:
            return record.contentType == .file || semantic.isFile
        case .pinned:
            return record.isPinned
        }
    }

    func emptyStateMessage(hasSearchQuery: Bool) -> String {
        if hasSearchQuery {
            switch self {
            case .all: return "没有匹配的剪贴板记录"
            case .text: return "没有匹配的文本记录"
            case .image: return "没有匹配的图片或图中文字"
            case .file: return "没有匹配的文件记录"
            case .pinned: return "没有匹配的已固定记录"
            }
        }
        switch self {
        case .all: return "复制内容后将自动显示在这里"
        case .text: return "暂无文本记录"
        case .image: return "暂无图片记录"
        case .file: return "暂无文件记录"
        case .pinned:
            let combo = AppSettings.shared.localShortcut(for: .clipboardTogglePin)
            return combo.isDisabled ? "暂无已固定记录" : "暂无已固定记录（按 \(combo.displayString) 可固定）"
        }
    }
}

// MARK: - Semantic Classification Models

struct ClipboardParsedColor: Equatable {
    let rawText: String
    let red: Double
    let green: Double
    let blue: Double
    let alpha: Double

    var nsColor: NSColor {
        NSColor(srgbRed: red, green: green, blue: blue, alpha: alpha)
    }

    var r255: Int { Int(round(max(0, min(1, red)) * 255.0)) }
    var g255: Int { Int(round(max(0, min(1, green)) * 255.0)) }
    var b255: Int { Int(round(max(0, min(1, blue)) * 255.0)) }
    var a255: Int { Int(round(max(0, min(1, alpha)) * 255.0)) }

    var hexString: String {
        if alpha < 0.999 {
            return String(format: "#%02X%02X%02X%02X", a255, r255, g255, b255)
        }
        return String(format: "#%02X%02X%02X", r255, g255, b255)
    }

    var rgbString: String {
        if alpha < 0.999 {
            return String(format: "rgba(%d, %d, %d, %.2f)", r255, g255, b255, alpha)
        }
        return "rgb(\(r255), \(g255), \(b255))"
    }

    var compactRGBBadge: String {
        if alpha < 0.999 {
            return "RGBA(\(r255), \(g255), \(b255), \(Int(round(alpha * 100)))%)"
        }
        return "RGB(\(r255), \(g255), \(b255))"
    }

    var hslString: String {
        let (h, s, l) = computeHSL()
        if alpha < 0.999 {
            return String(format: "hsla(%d, %d%%, %d%%, %.2f)", h, s, l, alpha)
        }
        return "hsl(\(h), \(s)%, \(l)%)"
    }

    var swiftColorString: String {
        if alpha < 0.999 {
            return String(
                format: "Color(red: %.2f, green: %.2f, blue: %.2f, opacity: %.2f)",
                red,
                green,
                blue,
                alpha
            )
        }
        return String(
            format: "Color(red: %.2f, green: %.2f, blue: %.2f)",
            red,
            green,
            blue
        )
    }

    var prefersDarkForeground: Bool {
        func linearize(_ c: Double) -> Double {
            c <= 0.03928 ? (c / 12.92) : pow((c + 0.055) / 1.055, 2.4)
        }
        let lum = 0.2126 * linearize(red) + 0.7152 * linearize(green) + 0.0722 * linearize(blue)
        let effectiveLum = lum * alpha + 0.85 * (1.0 - alpha)
        return effectiveLum > 0.42
    }

    private func computeHSL() -> (Int, Int, Int) {
        let maxC = max(red, green, blue)
        let minC = min(red, green, blue)
        let delta = maxC - minC
        let l = (maxC + minC) / 2.0

        guard delta > 0.00001 else {
            return (0, 0, Int(round(l * 100)))
        }

        let s = delta / (1.0 - abs(2.0 * l - 1.0))
        var h: Double
        if maxC == red {
            h = ((green - blue) / delta).truncatingRemainder(dividingBy: 6.0)
        } else if maxC == green {
            h = ((blue - red) / delta) + 2.0
        } else {
            h = ((red - green) / delta) + 4.0
        }
        h *= 60.0
        if h < 0 { h += 360.0 }

        return (
            Int(round(h)) % 360,
            Int(round(max(0, min(1, s)) * 100)),
            Int(round(max(0, min(1, l)) * 100))
        )
    }
}

struct ClipboardFileEntry: Equatable {
    let path: String
    let displayPath: String
    let fileName: String
    let directoryDisplayPath: String
    let exists: Bool
    let isDirectory: Bool
    let byteSize: Int64?
    let isImageFile: Bool
    /// Whether ClipPin may read the file while the user only looks at the history.
    let canPreview: Bool

    var fileURL: URL {
        URL(fileURLWithPath: path, isDirectory: isDirectory)
    }
}

struct ClipboardFileSummary: Equatable {
    let entries: [ClipboardFileEntry]

    var primaryEntry: ClipboardFileEntry {
        entries[0]
    }

    var existingURLs: [URL] {
        entries.filter(\.exists).map(\.fileURL)
    }

    var anyExists: Bool {
        entries.contains(where: \.exists)
    }

    var allExist: Bool {
        !entries.isEmpty && entries.allSatisfy(\.exists)
    }

    /// The file to show a picture of. A single file may be an image under any name, which only its
    /// content tells.
    var previewImagePath: String? {
        let entry = entries.count == 1 ? entries[0] : entries.first(where: { $0.exists && $0.isImageFile })
        guard let entry, entry.exists, !entry.isDirectory, entry.canPreview else { return nil }
        return entry.path
    }
}

struct ClipboardURLSummary: Equatable {
    let url: URL
    let rawString: String
    let host: String
    let pathSummary: String
    let isSecureHTTPS: Bool
}

struct ClipboardParsedTimestamp: Equatable {
    let rawText: String
    let isMilliseconds: Bool
    let epochSeconds: Int64
    let epochMilliseconds: Int64
    let date: Date
    let localFormattedString: String
    let utcISO8601String: String
    let localTimeZoneBadge: String

    func relativeDescription(relativeTo now: Date = Date()) -> String {
        ClipboardTimestampParser.formatRelativeOffset(from: now, to: date)
    }
}

struct ClipboardParsedJWT: Equatable {
    enum ExpirationState: Equatable {
        case unexpired(Date)
        case expired(Date)
        case none
    }

    let rawText: String
    let headerPrettyJSON: String
    let payloadPrettyJSON: String
    let combinedDecodedJSON: String
    let algorithm: String?
    let tokenType: String?
    let subject: String?
    let issuer: String?
    let issuedAtDate: Date?
    let expirationDate: Date?

    func expirationState(relativeTo now: Date = Date()) -> ExpirationState {
        guard let exp = expirationDate else { return .none }
        return exp > now ? .unexpired(exp) : .expired(exp)
    }

    func compactRowSubtitle(relativeTo now: Date = Date()) -> String {
        let alg = algorithm ?? "JWT"
        switch expirationState(relativeTo: now) {
        case .unexpired:
            return "\(alg) · 未过期"
        case .expired:
            return "\(alg) · 已过期"
        case .none:
            return alg
        }
    }

    func expirationBadgeText(relativeTo now: Date = Date()) -> String {
        switch expirationState(relativeTo: now) {
        case .unexpired(let exp):
            return "\(ClipboardTimestampParser.formatShortLocalDateTime(exp)) 到期"
        case .expired(let exp):
            return "已过期 · \(ClipboardTimestampParser.formatShortLocalDateTime(exp))"
        case .none:
            return "未指定过期时间"
        }
    }

    var claimsSummaryTitle: String {
        var parts: [String] = []
        if let alg = algorithm, !alg.isEmpty {
            parts.append("算法 \(alg)")
        } else {
            parts.append("JWT 令牌")
        }
        if let sub = subject, !sub.isEmpty {
            parts.append("sub: \(sub)")
        } else if let iss = issuer, !iss.isEmpty {
            parts.append("iss: \(iss)")
        } else if let typ = tokenType, !typ.isEmpty {
            parts.append("typ: \(typ)")
        }
        return parts.joined(separator: " · ")
    }
}

enum ClipboardTextFlavor: Equatable {
    case prose
    case code(languageBadge: String)

    var badgeTitle: String {
        switch self {
        case .prose:
            return "纯文本"
        case .code(let lang):
            return lang
        }
    }

    var isMonospaced: Bool {
        switch self {
        case .prose: return false
        case .code: return true
        }
    }
}

enum ClipboardSemanticContent: Equatable {
    case image
    case file(ClipboardFileSummary)
    case color(ClipboardParsedColor)
    case timestamp(ClipboardParsedTimestamp)
    case jwt(ClipboardParsedJWT)
    case url(ClipboardURLSummary)
    case text(flavor: ClipboardTextFlavor, charCount: Int, lineCount: Int)

    var isFile: Bool {
        if case .file = self { return true }
        return false
    }

    var typeBadgeTitle: String {
        switch self {
        case .image:
            return "图片"
        case .file(let summary):
            return summary.entries.count > 1 ? "文件 (\(summary.entries.count))" : "文件"
        case .color:
            return "颜色"
        case .timestamp:
            return "时间戳"
        case .jwt:
            return "JWT 令牌"
        case .url:
            return "网页链接"
        case .text(let flavor, _, _):
            return flavor.badgeTitle
        }
    }

    var typeBadgeSymbol: String {
        switch self {
        case .image:
            return "photo"
        case .file(let summary):
            return summary.primaryEntry.isDirectory ? "folder.fill" : "doc.fill"
        case .color:
            return "paintpalette.fill"
        case .timestamp:
            return "clock"
        case .jwt:
            return "key.horizontal"
        case .url(let summary):
            return summary.isSecureHTTPS ? "lock.fill" : "globe"
        case .text(let flavor, _, _):
            return flavor.isMonospaced ? "chevron.left.forwardslash.chevron.right" : "text.alignleft"
        }
    }
}

// MARK: - Classifier

enum ClipboardContentClassifier {
    private static let imageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "webp", "heic", "heif", "gif", "tiff", "tif", "bmp", "icns"
    ]

    static func classify(_ record: ClipboardItemRecord, access: SilentFileAccess) -> ClipboardSemanticContent {
        switch record.contentType {
        case .image:
            return .image

        case .file:
            let raw = record.textContent ?? ""
            if let summary = buildFileSummary(from: raw, requireExistence: false, access: access) {
                return .file(summary)
            }
            return .text(flavor: .prose, charCount: raw.count, lineCount: max(1, countLines(raw)))

        case .text:
            let raw = record.textContent ?? ""
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)

            if let color = ClipboardColorParser.parse(trimmed) {
                return .color(color)
            }

            if let timestamp = ClipboardTimestampParser.parse(trimmed) {
                return .timestamp(timestamp)
            }

            if let jwt = ClipboardJWTParser.parse(trimmed) {
                return .jwt(jwt)
            }

            if let urlSummary = parseHTTPURL(trimmed) {
                return .url(urlSummary)
            }

            if let fileSummary = detectTextAsFilePaths(trimmed, access: access) {
                return .file(fileSummary)
            }

            let charCount = raw.count
            let lineCount = max(1, countLines(raw))
            let flavor = detectTextFlavor(raw: raw, trimmed: trimmed)
            return .text(flavor: flavor, charCount: charCount, lineCount: lineCount)
        }
    }

    // MARK: - URL Detection

    private static func parseHTTPURL(_ trimmed: String) -> ClipboardURLSummary? {
        guard !trimmed.isEmpty,
              trimmed.count <= 2048,
              !trimmed.contains(where: { $0.isWhitespace || $0.isNewline }) else {
            return nil
        }
        let lower = trimmed.lowercased()
        guard lower.hasPrefix("https://") || lower.hasPrefix("http://") else {
            return nil
        }
        guard let components = URLComponents(string: trimmed),
              let url = components.url,
              let host = components.host,
              !host.isEmpty else {
            return nil
        }
        let pathPart: String
        let rawPath = components.percentEncodedPath
        if rawPath.isEmpty || rawPath == "/" {
            if let q = components.percentEncodedQuery, !q.isEmpty {
                pathPart = "/?\(q)"
            } else {
                pathPart = "/"
            }
        } else {
            pathPart = rawPath.removingPercentEncoding ?? rawPath
        }
        return ClipboardURLSummary(
            url: url,
            rawString: trimmed,
            host: host,
            pathSummary: pathPart,
            isSecureHTTPS: lower.hasPrefix("https://")
        )
    }

    // MARK: - File Path Detection

    private static func detectTextAsFilePaths(_ trimmed: String, access: SilentFileAccess) -> ClipboardFileSummary? {
        guard !trimmed.isEmpty, trimmed.count <= 4096 else { return nil }
        guard trimmed.hasPrefix("/") || trimmed.hasPrefix("~/") else { return nil }
        guard !trimmed.contains("://") else { return nil }

        let lines = trimmed
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard !lines.isEmpty, lines.count <= 32 else { return nil }
        guard lines.allSatisfy({ $0.hasPrefix("/") || $0.hasPrefix("~/") }) else { return nil }

        return buildFileSummary(from: lines.joined(separator: "\n"), requireExistence: true, access: access)
    }

    private static func buildFileSummary(
        from rawText: String,
        requireExistence: Bool,
        access: SilentFileAccess
    ) -> ClipboardFileSummary? {
        let lines = rawText
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard !lines.isEmpty else { return nil }

        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path
        var entries: [ClipboardFileEntry] = []
        entries.reserveCapacity(lines.count)

        for rawLine in lines {
            let expanded = (rawLine as NSString).expandingTildeInPath
            guard expanded.hasPrefix("/") else {
                if requireExistence { return nil }
                continue
            }

            var isDirObj: ObjCBool = false
            let exists = fm.fileExists(atPath: expanded, isDirectory: &isDirObj)
            if requireExistence && !exists {
                return nil
            }

            let isDir = exists && isDirObj.boolValue
            var byteSize: Int64?
            if exists && !isDir {
                // `attributesOfItem` also reads extended attributes, which macOS protects.
                let values = try? URL(fileURLWithPath: expanded).resourceValues(forKeys: [.fileSizeKey])
                byteSize = values?.fileSize.map(Int64.init)
            }

            let displayPath = abbreviateWithTilde(expanded, home: home)
            let fileName = (expanded as NSString).lastPathComponent
            let dirRaw = (expanded as NSString).deletingLastPathComponent
            let dirDisplay = abbreviateWithTilde(dirRaw, home: home)
            let ext = (fileName as NSString).pathExtension.lowercased()
            let isImage = !isDir && imageExtensions.contains(ext)

            entries.append(
                ClipboardFileEntry(
                    path: expanded,
                    displayPath: displayPath,
                    fileName: fileName.isEmpty ? expanded : fileName,
                    directoryDisplayPath: dirDisplay,
                    exists: exists,
                    isDirectory: isDir,
                    byteSize: byteSize,
                    isImageFile: isImage,
                    canPreview: exists && access.allows(expanded)
                )
            )
        }

        guard !entries.isEmpty else { return nil }
        return ClipboardFileSummary(entries: entries)
    }

    private static func abbreviateWithTilde(_ path: String, home: String) -> String {
        guard !home.isEmpty, path.hasPrefix(home) else { return path }
        let suffix = path.dropFirst(home.count)
        if suffix.isEmpty { return "~" }
        if suffix.first == "/" { return "~\(suffix)" }
        return path
    }

    // MARK: - Code vs Prose Detection

    private static func detectTextFlavor(raw: String, trimmed: String) -> ClipboardTextFlavor {
        guard !trimmed.isEmpty else { return .prose }

        // 1. JSON object or array
        if ((trimmed.hasPrefix("{") && trimmed.hasSuffix("}")) ||
            (trimmed.hasPrefix("[") && trimmed.hasSuffix("]"))),
           trimmed.count >= 2,
           let data = trimmed.data(using: .utf8),
           (try? JSONSerialization.jsonObject(with: data)) != nil {
            return .code(languageBadge: "JSON")
        }

        // 2. Shell / CLI command
        let shellPrefixes = [
            "#!/", "bash ", "sh ", "zsh ", "git ", "swift ", "xcodebuild ",
            "brew ", "npm ", "pnpm ", "yarn ", "bun ", "cargo ", "python ",
            "python3 ", "pip ", "pip3 ", "curl ", "wget ", "ssh ", "scp ",
            "docker ", "kubectl ", "cd ", "ls ", "mkdir ", "chmod ", "chown ",
            "export ", "sudo ", "defaults ", "killall ", "open ", "./"
        ]
        if shellPrefixes.contains(where: { trimmed.hasPrefix($0) }) ||
            ((trimmed.contains(" && ") || trimmed.contains(" | ")) && !trimmed.contains("。")) {
            return .code(languageBadge: "终端命令")
        }

        // 3. HTML / XML / SVG
        if (trimmed.hasPrefix("<!DOCTYPE") || trimmed.hasPrefix("<html") ||
            trimmed.hasPrefix("<svg") || trimmed.hasPrefix("<?xml") ||
            (trimmed.hasPrefix("<") && trimmed.hasSuffix(">") && trimmed.contains("</"))) {
            return .code(languageBadge: "HTML / XML")
        }

        // 4. SQL
        let upperPrefix = String(trimmed.prefix(24)).uppercased()
        if ["SELECT ", "INSERT INTO ", "UPDATE ", "DELETE FROM ", "CREATE TABLE ", "ALTER TABLE ", "PRAGMA "]
            .contains(where: { upperPrefix.hasPrefix($0) }) {
            return .code(languageBadge: "SQL")
        }

        // 5. Reverse-DNS / identifier token (e.g. com.depthpicture.pixpin.metadata)
        if !trimmed.contains(where: \.isWhitespace),
           trimmed.split(separator: ".").count >= 3,
           trimmed.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-" || $0 == "_") }) {
            return .code(languageBadge: "标识符")
        }

        // 6. General source code (Swift, JS/TS, Python, Rust, C/C++, Go)
        var score = 0
        let codeLinePrefixes = [
            "//", "/*", "import ", "package ", "public ", "private ", "internal ",
            "final class ", "class ", "struct ", "enum ", "protocol ", "extension ",
            "func ", "let ", "var ", "const ", "function ", "export ", "interface ",
            "type ", "def ", "async ", "return ", "#include", "@objc", "@MainActor", "@Published"
        ]
        let lines = trimmed.components(separatedBy: .newlines)
        for line in lines.prefix(25) {
            let l = line.trimmingCharacters(in: .whitespaces)
            if codeLinePrefixes.contains(where: { l.hasPrefix($0) }) {
                score += 2
            }
            if l.hasSuffix("{") || l == "}" || l.hasSuffix("};") || l.hasSuffix(";") {
                score += 1
            }
            if line.hasPrefix("    ") || line.hasPrefix("\t") {
                score += 1
            }
        }
        if trimmed.contains("->") || trimmed.contains("=>") || trimmed.contains("::") || trimmed.contains(" != ") || trimmed.contains(" == ") {
            score += 2
        }
        if trimmed.contains("\\(") || (trimmed.contains("(") && trimmed.contains(")") && trimmed.contains("=")) {
            score += 1
        }

        if score >= 3 {
            let isSwift = trimmed.contains("let ") || trimmed.contains("func ") || trimmed.contains("guard ") || trimmed.contains("import AppKit") || trimmed.contains("import Foundation") || trimmed.contains("\\(")
            return .code(languageBadge: isSwift ? "Swift · 代码" : "代码片段")
        }

        return .prose
    }

    private static func countLines(_ text: String) -> Int {
        guard !text.isEmpty else { return 1 }
        var count = 1
        for ch in text where ch == "\n" {
            count += 1
        }
        return count
    }
}

// MARK: - Lossless RFC-8259 JSON Pretty-Printer & Minifier

struct ClipboardJSONInspection: Equatable {
    let rawText: String
    let prettyPrinted: String
    let minified: String
    let wasOriginallyMinified: Bool
    let prettyLineCount: Int
}

enum ClipboardJSONFormatter {
    static func inspect(_ rawText: String) -> ClipboardJSONInspection? {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2,
              ((trimmed.hasPrefix("{") && trimmed.hasSuffix("}")) ||
               (trimmed.hasPrefix("[") && trimmed.hasSuffix("]"))),
              let data = trimmed.data(using: .utf8),
              (try? JSONSerialization.jsonObject(with: data, options: [])) != nil else {
            return nil
        }

        let compact = minifyValidJSON(trimmed)
        let pretty = prettyPrintMinifiedJSON(compact)
        let isSingleLineInput = !trimmed.contains("\n") && !trimmed.contains("\r")
        let prettyLines = max(1, pretty.reduce(into: 1) { count, ch in
            if ch == "\n" { count += 1 }
        })

        return ClipboardJSONInspection(
            rawText: rawText,
            prettyPrinted: pretty,
            minified: compact,
            wasOriginallyMinified: isSingleLineInput,
            prettyLineCount: prettyLines
        )
    }

    private static func minifyValidJSON(_ trimmed: String) -> String {
        var out = String()
        out.reserveCapacity(trimmed.count)
        var inString = false
        var escaped = false

        for scalar in trimmed.unicodeScalars {
            if inString {
                out.unicodeScalars.append(scalar)
                if escaped {
                    escaped = false
                } else if scalar == "\\" {
                    escaped = true
                } else if scalar == "\"" {
                    inString = false
                }
            } else {
                if scalar == "\"" {
                    inString = true
                    out.unicodeScalars.append(scalar)
                } else if scalar == " " || scalar == "\t" || scalar == "\n" || scalar == "\r" {
                    continue
                } else {
                    out.unicodeScalars.append(scalar)
                }
            }
        }
        return out
    }

    private static func prettyPrintMinifiedJSON(_ compact: String) -> String {
        let scalars = Array(compact.unicodeScalars)
        var out = String()
        out.reserveCapacity(compact.count + min(compact.count, 512))

        var inString = false
        var escaped = false
        var indent = 0
        var i = 0

        func appendNewlineAndIndent(_ level: Int) {
            out.unicodeScalars.append("\n")
            if level > 0 {
                for _ in 0..<(level * 2) {
                    out.unicodeScalars.append(" ")
                }
            }
        }

        while i < scalars.count {
            let s = scalars[i]
            if inString {
                out.unicodeScalars.append(s)
                if escaped {
                    escaped = false
                } else if s == "\\" {
                    escaped = true
                } else if s == "\"" {
                    inString = false
                }
                i += 1
                continue
            }

            switch s {
            case "\"":
                inString = true
                out.unicodeScalars.append(s)

            case "{":
                if i + 1 < scalars.count && scalars[i + 1] == "}" {
                    out.append("{}")
                    i += 2
                    continue
                }
                out.unicodeScalars.append("{")
                indent += 1
                appendNewlineAndIndent(indent)

            case "[":
                if i + 1 < scalars.count && scalars[i + 1] == "]" {
                    out.append("[]")
                    i += 2
                    continue
                }
                out.unicodeScalars.append("[")
                indent += 1
                appendNewlineAndIndent(indent)

            case "}", "]":
                indent = max(0, indent - 1)
                appendNewlineAndIndent(indent)
                out.unicodeScalars.append(s)

            case ",":
                out.unicodeScalars.append(",")
                appendNewlineAndIndent(indent)

            case ":":
                out.append(": ")

            default:
                out.unicodeScalars.append(s)
            }

            i += 1
        }

        return out
    }
}

// MARK: - Strict Unix Epoch Timestamp Parser (10-digit s / 13-digit ms, Years 2000...2100)

enum ClipboardTimestampParser {
    private static let minSeconds: Int64 = 946_684_800         // 2000-01-01T00:00:00Z
    private static let maxSeconds: Int64 = 4_102_444_800       // 2100-01-01T00:00:00Z
    private static let minMilliseconds: Int64 = 946_684_800_000
    private static let maxMilliseconds: Int64 = 4_102_444_800_000

    static func parse(_ trimmed: String) -> ClipboardParsedTimestamp? {
        guard trimmed.count == 10 || trimmed.count == 13,
              trimmed.first != "0",
              trimmed.unicodeScalars.allSatisfy({ $0.value >= 0x30 && $0.value <= 0x39 }),
              let rawValue = Int64(trimmed) else {
            return nil
        }

        let isMillis = (trimmed.count == 13)
        let seconds: Int64
        let millis: Int64
        let date: Date

        if !isMillis, (minSeconds...maxSeconds).contains(rawValue) {
            seconds = rawValue
            millis = rawValue * 1_000
            date = Date(timeIntervalSince1970: TimeInterval(rawValue))
        } else if isMillis, (minMilliseconds...maxMilliseconds).contains(rawValue) {
            seconds = rawValue / 1_000
            millis = rawValue
            date = Date(timeIntervalSince1970: TimeInterval(rawValue) / 1_000.0)
        } else {
            return nil
        }

        let localFmt = DateFormatter()
        localFmt.locale = Locale(identifier: "en_US_POSIX")
        localFmt.timeZone = .current
        localFmt.dateFormat = isMillis ? "yyyy-MM-dd HH:mm:ss.SSS" : "yyyy-MM-dd HH:mm:ss"

        let utcFmt = DateFormatter()
        utcFmt.locale = Locale(identifier: "en_US_POSIX")
        utcFmt.timeZone = TimeZone(secondsFromGMT: 0)
        utcFmt.dateFormat = isMillis ? "yyyy-MM-dd'T'HH:mm:ss.SSS'Z'" : "yyyy-MM-dd'T'HH:mm:ss'Z'"

        let offsetSec = TimeZone.current.secondsFromGMT(for: date)
        let sign = offsetSec >= 0 ? "+" : "-"
        let absOffset = abs(offsetSec)
        let tzBadge = String(format: "UTC%@%02d:%02d", sign, absOffset / 3600, (absOffset % 3600) / 60)

        return ClipboardParsedTimestamp(
            rawText: trimmed,
            isMilliseconds: isMillis,
            epochSeconds: seconds,
            epochMilliseconds: millis,
            date: date,
            localFormattedString: localFmt.string(from: date),
            utcISO8601String: utcFmt.string(from: date),
            localTimeZoneBadge: tzBadge
        )
    }

    static func formatShortLocalDateTime(_ date: Date) -> String {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.timeZone = .current
        fmt.dateFormat = "yyyy-MM-dd HH:mm"
        return fmt.string(from: date)
    }

    static func formatRelativeOffset(from now: Date, to target: Date) -> String {
        let delta = target.timeIntervalSince(now)
        let absDelta = abs(delta)
        if absDelta < 5 {
            return "刚刚"
        }
        let suffix = delta > 0 ? "后" : "前"
        if absDelta < 60 {
            return "\(max(1, Int(round(absDelta)))) 秒\(suffix)"
        }
        if absDelta < 3600 {
            return "\(max(1, Int(round(absDelta / 60.0)))) 分钟\(suffix)"
        }
        if absDelta < 86400 {
            return "\(max(1, Int(round(absDelta / 3600.0)))) 小时\(suffix)"
        }
        if absDelta < 86400 * 365 {
            return "\(max(1, Int(round(absDelta / 86400.0)))) 天\(suffix)"
        }
        let years = absDelta / (86400.0 * 365.25)
        if abs(years - round(years)) < 0.08 {
            return "\(max(1, Int(round(years)))) 年\(suffix)"
        }
        return String(format: "%.1f 年%@", years, suffix)
    }
}

// MARK: - Offline 3-Part Base64URL JWT Inspector

enum ClipboardJWTParser {
    static func parse(_ trimmed: String) -> ClipboardParsedJWT? {
        guard !trimmed.isEmpty, trimmed.count >= 24, trimmed.count <= 16_384 else {
            return nil
        }

        let tokenCandidate: String
        if trimmed.lowercased().hasPrefix("bearer ") {
            tokenCandidate = String(trimmed.dropFirst(7)).trimmingCharacters(in: .whitespaces)
        } else {
            tokenCandidate = trimmed
        }

        guard tokenCandidate.hasPrefix("eyJ"),
              !tokenCandidate.contains(where: { $0.isWhitespace || $0.isNewline }) else {
            return nil
        }

        let segments = tokenCandidate.split(separator: ".", omittingEmptySubsequences: false)
        guard segments.count == 3 else { return nil }

        let headerSeg = String(segments[0])
        let payloadSeg = String(segments[1])
        let signatureSeg = String(segments[2])

        guard headerSeg.hasPrefix("eyJ"),
              payloadSeg.count >= 4,
              isBase64URLSegment(headerSeg),
              isBase64URLSegment(payloadSeg),
              (signatureSeg.isEmpty || isBase64URLSegment(signatureSeg)),
              let headerData = decodeBase64URL(headerSeg),
              let payloadData = decodeBase64URL(payloadSeg),
              let headerRawStr = String(data: headerData, encoding: .utf8),
              let payloadRawStr = String(data: payloadData, encoding: .utf8),
              let headerObj = (try? JSONSerialization.jsonObject(with: headerData, options: [])) as? [String: Any],
              let payloadObj = (try? JSONSerialization.jsonObject(with: payloadData, options: [])) as? [String: Any],
              let headerPretty = ClipboardJSONFormatter.inspect(headerRawStr)?.prettyPrinted,
              let payloadPretty = ClipboardJSONFormatter.inspect(payloadRawStr)?.prettyPrinted else {
            return nil
        }

        let indentedHeader = indentMultilineJSON(headerPretty, spaces: 2)
        let indentedPayload = indentMultilineJSON(payloadPretty, spaces: 2)
        let combined = """
        {
          "header": \(indentedHeader),
          "payload": \(indentedPayload)
        }
        """

        return ClipboardParsedJWT(
            rawText: trimmed,
            headerPrettyJSON: headerPretty,
            payloadPrettyJSON: payloadPretty,
            combinedDecodedJSON: combined,
            algorithm: headerObj["alg"] as? String,
            tokenType: headerObj["typ"] as? String,
            subject: payloadObj["sub"] as? String,
            issuer: payloadObj["iss"] as? String,
            issuedAtDate: numericClaimDate(payloadObj["iat"]),
            expirationDate: numericClaimDate(payloadObj["exp"])
        )
    }

    private static func isBase64URLSegment(_ segment: String) -> Bool {
        segment.unicodeScalars.allSatisfy { s in
            let v = s.value
            return (v >= 0x41 && v <= 0x5A) // A-Z
                || (v >= 0x61 && v <= 0x7A) // a-z
                || (v >= 0x30 && v <= 0x39) // 0-9
                || v == 0x2D                // -
                || v == 0x5F                // _
                || v == 0x3D                // =
        }
    }

    private static func decodeBase64URL(_ segment: String) -> Data? {
        var b64 = segment
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        while b64.hasSuffix("=") {
            b64.removeLast()
        }
        let rem = b64.count % 4
        if rem == 1 {
            return nil
        } else if rem == 2 {
            b64.append("==")
        } else if rem == 3 {
            b64.append("=")
        }
        return Data(base64Encoded: b64)
    }

    private static func numericClaimDate(_ raw: Any?) -> Date? {
        let numeric: Double?
        if let num = raw as? NSNumber {
            // Avoid matching JSON booleans bridged as NSNumber (CFBoolean)
            if CFGetTypeID(num) == CFBooleanGetTypeID() {
                return nil
            }
            numeric = num.doubleValue
        } else if let str = raw as? String, let parsed = Double(str) {
            numeric = parsed
        } else {
            numeric = nil
        }
        guard let val = numeric, val.isFinite, val > 0 else { return nil }
        let seconds = val > 100_000_000_000 ? (val / 1_000.0) : val
        return Date(timeIntervalSince1970: seconds)
    }

    private static func indentMultilineJSON(_ json: String, spaces: Int) -> String {
        let pad = String(repeating: " ", count: spaces)
        let lines = json.components(separatedBy: "\n")
        guard lines.count > 1 else { return json }
        return ([lines[0]] + lines.dropFirst().map { pad + $0 }).joined(separator: "\n")
    }
}

// MARK: - CSS & Hex Color Parser

enum ClipboardColorParser {
    static func parse(_ trimmed: String) -> ClipboardParsedColor? {
        guard !trimmed.isEmpty,
              trimmed.count <= 64,
              !trimmed.contains(where: \.isNewline) else {
            return nil
        }

        if trimmed.hasPrefix("#") {
            return parseHex(trimmed)
        }

        let lower = trimmed.lowercased()
        if lower.hasPrefix("rgb(") || lower.hasPrefix("rgba(") {
            return parseRGB(raw: trimmed, lower: lower)
        }
        if lower.hasPrefix("hsl(") || lower.hasPrefix("hsla(") {
            return parseHSL(raw: trimmed, lower: lower)
        }
        return nil
    }

    private static func parseHex(_ raw: String) -> ClipboardParsedColor? {
        let hex = String(raw.dropFirst())
        guard hex.allSatisfy(\.isHexDigit) else { return nil }

        switch hex.count {
        case 3: // #RGB
            let chars = Array(hex)
            guard let r = hexNibble(chars[0]),
                  let g = hexNibble(chars[1]),
                  let b = hexNibble(chars[2]) else { return nil }
            return ClipboardParsedColor(
                rawText: raw,
                red: Double(r * 17) / 255.0,
                green: Double(g * 17) / 255.0,
                blue: Double(b * 17) / 255.0,
                alpha: 1.0
            )

        case 4: // #RGBA
            let chars = Array(hex)
            guard let r = hexNibble(chars[0]),
                  let g = hexNibble(chars[1]),
                  let b = hexNibble(chars[2]),
                  let a = hexNibble(chars[3]) else { return nil }
            return ClipboardParsedColor(
                rawText: raw,
                red: Double(r * 17) / 255.0,
                green: Double(g * 17) / 255.0,
                blue: Double(b * 17) / 255.0,
                alpha: Double(a * 17) / 255.0
            )

        case 6: // #RRGGBB
            guard let value = UInt32(hex, radix: 16) else { return nil }
            let r = Double((value >> 16) & 0xFF) / 255.0
            let g = Double((value >> 8) & 0xFF) / 255.0
            let b = Double(value & 0xFF) / 255.0
            return ClipboardParsedColor(rawText: raw, red: r, green: g, blue: b, alpha: 1.0)

        case 8: // #AARRGGBB
            guard let value = UInt64(hex, radix: 16) else { return nil }
            let a = Double((value >> 24) & 0xFF) / 255.0
            let r = Double((value >> 16) & 0xFF) / 255.0
            let g = Double((value >> 8) & 0xFF) / 255.0
            let b = Double(value & 0xFF) / 255.0
            return ClipboardParsedColor(rawText: raw, red: r, green: g, blue: b, alpha: a)

        default:
            return nil
        }
    }

    private static func hexNibble(_ ch: Character) -> Int? {
        Int(String(ch), radix: 16)
    }

    private static func parseRGB(raw: String, lower: String) -> ClipboardParsedColor? {
        guard let inner = extractFunctionArguments(lower, prefixes: ["rgba(", "rgb("]) else {
            return nil
        }
        let tokens = tokenizeCSSColorArgs(inner)
        guard tokens.count == 3 || tokens.count == 4 else { return nil }

        guard let r = parseChannel255(tokens[0]),
              let g = parseChannel255(tokens[1]),
              let b = parseChannel255(tokens[2]) else {
            return nil
        }
        let a: Double
        if tokens.count == 4 {
            guard let parsedAlpha = parseAlpha(tokens[3]) else { return nil }
            a = parsedAlpha
        } else {
            a = 1.0
        }
        return ClipboardParsedColor(rawText: raw, red: r, green: g, blue: b, alpha: a)
    }

    private static func parseHSL(raw: String, lower: String) -> ClipboardParsedColor? {
        guard let inner = extractFunctionArguments(lower, prefixes: ["hsla(", "hsl("]) else {
            return nil
        }
        let tokens = tokenizeCSSColorArgs(inner)
        guard tokens.count == 3 || tokens.count == 4 else { return nil }

        var hueToken = tokens[0]
        if hueToken.hasSuffix("deg") {
            hueToken = String(hueToken.dropLast(3))
        }
        guard let rawHue = Double(hueToken),
              let s = parsePercentage(tokens[1]),
              let l = parsePercentage(tokens[2]) else {
            return nil
        }
        let a: Double
        if tokens.count == 4 {
            guard let parsedAlpha = parseAlpha(tokens[3]) else { return nil }
            a = parsedAlpha
        } else {
            a = 1.0
        }

        var h = rawHue.truncatingRemainder(dividingBy: 360.0)
        if h < 0 { h += 360.0 }

        let c = (1.0 - abs(2.0 * l - 1.0)) * s
        let x = c * (1.0 - abs(((h / 60.0).truncatingRemainder(dividingBy: 2.0)) - 1.0))
        let m = l - c / 2.0

        let (r1, g1, b1): (Double, Double, Double)
        switch h {
        case 0..<60: (r1, g1, b1) = (c, x, 0)
        case 60..<120: (r1, g1, b1) = (x, c, 0)
        case 120..<180: (r1, g1, b1) = (0, c, x)
        case 180..<240: (r1, g1, b1) = (0, x, c)
        case 240..<300: (r1, g1, b1) = (x, 0, c)
        default: (r1, g1, b1) = (c, 0, x)
        }

        return ClipboardParsedColor(
            rawText: raw,
            red: max(0, min(1, r1 + m)),
            green: max(0, min(1, g1 + m)),
            blue: max(0, min(1, b1 + m)),
            alpha: a
        )
    }

    private static func extractFunctionArguments(_ lower: String, prefixes: [String]) -> String? {
        guard lower.hasSuffix(")") else { return nil }
        for prefix in prefixes where lower.hasPrefix(prefix) {
            return String(lower.dropFirst(prefix.count).dropLast())
        }
        return nil
    }

    private static func tokenizeCSSColorArgs(_ inner: String) -> [String] {
        let normalized = inner
            .replacingOccurrences(of: "/", with: " ")
            .replacingOccurrences(of: ",", with: " ")
        return normalized
            .split(whereSeparator: \.isWhitespace)
            .map(String.init)
    }

    private static func parseChannel255(_ token: String) -> Double? {
        if token.hasSuffix("%") {
            return parsePercentage(token)
        }
        guard let val = Double(token), val.isFinite, val >= 0, val <= 255 else {
            return nil
        }
        return val / 255.0
    }

    private static func parsePercentage(_ token: String) -> Double? {
        guard token.hasSuffix("%"),
              let val = Double(token.dropLast()),
              val.isFinite,
              val >= 0,
              val <= 100 else {
            return nil
        }
        return val / 100.0
    }

    private static func parseAlpha(_ token: String) -> Double? {
        if token.hasSuffix("%") {
            return parsePercentage(token)
        }
        guard let val = Double(token), val.isFinite, val >= 0, val <= 1.0 else {
            return nil
        }
        return val
    }
}
