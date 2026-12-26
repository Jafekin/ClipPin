import AppKit
import Foundation

enum ClipboardSyntaxHighlighter {
    private static let codeKeywords: Set<String> = [
        // Swift / C-family / JS / TS / Rust / Python / Go
        "import", "package", "public", "private", "internal", "fileprivate", "open",
        "final", "class", "struct", "enum", "protocol", "extension", "actor",
        "func", "init", "deinit", "subscript", "typealias", "associatedtype",
        "let", "var", "const", "static", "lazy", "weak", "unowned", "inout",
        "if", "else", "guard", "switch", "case", "default", "for", "in", "while",
        "repeat", "do", "break", "continue", "return", "throw", "throws", "rethrows",
        "try", "catch", "defer", "async", "await", "some", "any", "where", "as", "is",
        "true", "false", "nil", "null", "self", "Self", "super",
        "function", "export", "from", "interface", "type", "implements", "extends",
        "def", "lambda", "yield", "with", "pass", "None", "True", "False",
        "fn", "mut", "pub", "impl", "trait", "match", "use", "mod", "crate",
        // Shell
        "bash", "zsh", "sh", "git", "swift", "swiftc", "xcodebuild", "brew",
        "npm", "pnpm", "yarn", "cargo", "python", "python3", "curl", "cd", "ls",
        "mkdir", "rm", "cp", "mv", "chmod", "sudo", "defaults", "then", "fi", "done",
        // SQL
        "SELECT", "FROM", "WHERE", "INSERT", "INTO", "VALUES", "UPDATE", "SET",
        "DELETE", "CREATE", "TABLE", "INDEX", "IF", "NOT", "EXISTS", "ORDER",
        "BY", "LIMIT", "OFFSET", "JOIN", "LEFT", "INNER", "GROUP", "PRAGMA"
    ]

    static func formatCodeAttributedString(
        _ source: String,
        languageBadge: String,
        isDark: Bool
    ) -> NSAttributedString {
        let codeFont = NSFont.monospacedSystemFont(ofSize: 12.0, weight: .regular)
        let keywordFont = NSFont.monospacedSystemFont(ofSize: 12.0, weight: .medium)
        let lineNumFont = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .regular)

        let baseTextColor: NSColor = isDark
            ? NSColor(srgbRed: 0.91, green: 0.93, blue: 0.96, alpha: 1.0)
            : NSColor(srgbRed: 0.13, green: 0.15, blue: 0.19, alpha: 1.0)
        let lineNumColor: NSColor = isDark
            ? NSColor.white.withAlphaComponent(0.30)
            : NSColor.black.withAlphaComponent(0.30)
        let commentColor: NSColor = isDark
            ? NSColor(srgbRed: 0.53, green: 0.60, blue: 0.68, alpha: 1.0)
            : NSColor(srgbRed: 0.42, green: 0.47, blue: 0.53, alpha: 1.0)
        let keywordColor: NSColor = isDark
            ? NSColor(srgbRed: 1.00, green: 0.48, blue: 0.70, alpha: 1.0)
            : NSColor(srgbRed: 0.61, green: 0.14, blue: 0.58, alpha: 1.0)
        let stringColor: NSColor = isDark
            ? NSColor(srgbRed: 1.00, green: 0.55, blue: 0.45, alpha: 1.0)
            : NSColor(srgbRed: 0.76, green: 0.18, blue: 0.12, alpha: 1.0)
        let numberColor: NSColor = isDark
            ? NSColor(srgbRed: 0.85, green: 0.78, blue: 0.47, alpha: 1.0)
            : NSColor(srgbRed: 0.11, green: 0.27, blue: 0.72, alpha: 1.0)
        let typeColor: NSColor = isDark
            ? NSColor(srgbRed: 0.44, green: 0.84, blue: 0.98, alpha: 1.0)
            : NSColor(srgbRed: 0.04, green: 0.40, blue: 0.49, alpha: 1.0)
        let jsonKeyColor: NSColor = isDark
            ? NSColor(srgbRed: 0.48, green: 0.76, blue: 1.00, alpha: 1.0)
            : NSColor(srgbRed: 0.03, green: 0.32, blue: 0.68, alpha: 1.0)

        let rawLines = source.components(separatedBy: "\n")
        let showLineNumbers = rawLines.count > 1
        let digitsWidth = max(2, String(rawLines.count).count)
        let sampleGutter = String(repeating: "8", count: digitsWidth) + "   "
        let gutterIndent = showLineNumbers
            ? ceil((sampleGutter as NSString).size(withAttributes: [.font: lineNumFont]).width)
            : 0

        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 4.0
        paragraph.lineBreakMode = .byWordWrapping
        if showLineNumbers {
            paragraph.firstLineHeadIndent = 0
            paragraph.headIndent = gutterIndent
            paragraph.tabStops = [NSTextTab(textAlignment: .left, location: gutterIndent)]
        }

        let isJSON = (languageBadge == "JSON")
        let isShell = (languageBadge == "终端命令")
        let result = NSMutableAttributedString()

        for (lineIdx, line) in rawLines.enumerated() {
            if lineIdx > 0 {
                result.append(NSAttributedString(
                    string: "\n",
                    attributes: [
                        .font: codeFont,
                        .foregroundColor: baseTextColor,
                        .paragraphStyle: paragraph,
                    ]
                ))
            }

            if showLineNumbers {
                let numStr = String(format: "%\(digitsWidth)d\t", lineIdx + 1)
                result.append(NSAttributedString(
                    string: numStr,
                    attributes: [
                        .font: lineNumFont,
                        .foregroundColor: lineNumColor,
                        .paragraphStyle: paragraph,
                    ]
                ))
            }

            let softWrapLine = insertPunctuationSoftBreaks(in: line)
            let lineAttr = highlightSingleLine(
                softWrapLine,
                isJSON: isJSON,
                isShell: isShell,
                codeFont: codeFont,
                keywordFont: keywordFont,
                paragraph: paragraph,
                baseColor: baseTextColor,
                commentColor: commentColor,
                keywordColor: keywordColor,
                stringColor: stringColor,
                numberColor: numberColor,
                typeColor: typeColor,
                jsonKeyColor: jsonKeyColor
            )
            result.append(lineAttr)
        }

        return result
    }

    private static func highlightSingleLine(
        _ line: String,
        isJSON: Bool,
        isShell: Bool,
        codeFont: NSFont,
        keywordFont: NSFont,
        paragraph: NSParagraphStyle,
        baseColor: NSColor,
        commentColor: NSColor,
        keywordColor: NSColor,
        stringColor: NSColor,
        numberColor: NSColor,
        typeColor: NSColor,
        jsonKeyColor: NSColor
    ) -> NSAttributedString {
        let baseAttrs: [NSAttributedString.Key: Any] = [
            .font: codeFont,
            .foregroundColor: baseColor,
            .paragraphStyle: paragraph,
        ]
        let attr = NSMutableAttributedString(string: line, attributes: baseAttrs)
        let nsLine = line as NSString
        let length = nsLine.length
        guard length > 0 else { return attr }

        // Full-line shell comment (#...)
        let trimmedLead = line.drop(while: { $0 == " " || $0 == "\t" })
        if isShell && trimmedLead.hasPrefix("#") {
            attr.addAttribute(.foregroundColor, value: commentColor, range: NSRange(location: 0, length: length))
            return attr
        }

        var idx = 0
        while idx < length {
            let cu = nsLine.character(at: idx)

            // 1. Line comment //...
            if !isJSON, cu == 0x2F /* / */, idx + 1 < length, nsLine.character(at: idx + 1) == 0x2F {
                // Avoid matching :// inside URLs
                let isURLScheme = (idx > 0 && nsLine.character(at: idx - 1) == 0x3A /* : */)
                if !isURLScheme {
                    attr.addAttribute(
                        .foregroundColor,
                        value: commentColor,
                        range: NSRange(location: idx, length: length - idx)
                    )
                    break
                }
            }

            // 2. String literal "..." or '...'
            if cu == 0x22 /* " */ || (!isJSON && cu == 0x27 /* ' */) {
                let quote = cu
                let start = idx
                idx += 1
                var interpRanges: [NSRange] = []

                while idx < length {
                    let c = nsLine.character(at: idx)
                    if c == 0x5C /* \ */ {
                        // Swift string interpolation \(...)
                        if quote == 0x22, idx + 1 < length, nsLine.character(at: idx + 1) == 0x28 /* ( */ {
                            let interpStart = idx
                            idx += 2
                            var depth = 1
                            while idx < length && depth > 0 {
                                let ic = nsLine.character(at: idx)
                                if ic == 0x28 { depth += 1 }
                                else if ic == 0x29 { depth -= 1 }
                                idx += 1
                            }
                            interpRanges.append(NSRange(location: interpStart, length: idx - interpStart))
                            continue
                        }
                        idx = min(length, idx + 2)
                        continue
                    }
                    if c == quote {
                        idx += 1
                        break
                    }
                    idx += 1
                }

                let strRange = NSRange(location: start, length: idx - start)
                var isJSONKey = false
                if isJSON && quote == 0x22 {
                    var look = idx
                    while look < length && (nsLine.character(at: look) == 0x20 || nsLine.character(at: look) == 0x09) {
                        look += 1
                    }
                    if look < length && nsLine.character(at: look) == 0x3A /* : */ {
                        isJSONKey = true
                    }
                }

                attr.addAttribute(.foregroundColor, value: isJSONKey ? jsonKeyColor : stringColor, range: strRange)
                for interp in interpRanges {
                    attr.addAttribute(.foregroundColor, value: baseColor, range: interp)
                }
                continue
            }

            // 3. CLI flag (--flag or -f after space)
            if isShell,
               cu == 0x2D /* - */,
               (idx == 0 || nsLine.character(at: idx - 1) == 0x20),
               idx + 1 < length,
               isIdentifierStart(nsLine.character(at: idx + 1)) || nsLine.character(at: idx + 1) == 0x2D {
                let start = idx
                idx += 1
                while idx < length {
                    let c = nsLine.character(at: idx)
                    if isIdentifierPart(c) || c == 0x2D {
                        idx += 1
                    } else {
                        break
                    }
                }
                attr.addAttribute(.foregroundColor, value: typeColor, range: NSRange(location: start, length: idx - start))
                continue
            }

            // 4. Identifier / Keyword / Type
            if isIdentifierStart(cu) || cu == 0x40 /* @attribute */ {
                let start = idx
                let startsWithAt = (cu == 0x40)
                idx += 1
                while idx < length && isIdentifierPart(nsLine.character(at: idx)) {
                    idx += 1
                }
                let tokenRange = NSRange(location: start, length: idx - start)
                let token = nsLine.substring(with: tokenRange)

                if startsWithAt && token.count > 1 {
                    attr.addAttributes([.foregroundColor: keywordColor, .font: keywordFont], range: tokenRange)
                } else if codeKeywords.contains(token) {
                    attr.addAttributes([.foregroundColor: keywordColor, .font: keywordFont], range: tokenRange)
                } else if let firstScalar = token.unicodeScalars.first,
                          CharacterSet.uppercaseLetters.contains(firstScalar) {
                    attr.addAttribute(.foregroundColor, value: typeColor, range: tokenRange)
                }
                continue
            }

            // 5. Numeric literal (including leading minus sign such as -10.4)
            let isNegativeNumberStart = (
                cu == 0x2D /* - */
                && idx + 1 < length
                && isDigit(nsLine.character(at: idx + 1))
                && (idx == 0 || !isIdentifierPart(nsLine.character(at: idx - 1)))
            )
            if isNegativeNumberStart || (isDigit(cu) && (idx == 0 || !isIdentifierPart(nsLine.character(at: idx - 1)))) {
                let start = idx
                idx += isNegativeNumberStart ? 2 : 1
                while idx < length {
                    let c = nsLine.character(at: idx)
                    if isDigit(c) || c == 0x2E /* . */ || c == 0x5F /* _ */ || c == 0x78 /* x */
                        || c == 0x2B /* + */ || c == 0x2D /* - */
                        || (c >= 0x41 && c <= 0x46) || (c >= 0x61 && c <= 0x66) {
                        idx += 1
                    } else {
                        break
                    }
                }
                attr.addAttribute(.foregroundColor, value: numberColor, range: NSRange(location: start, length: idx - start))
                continue
            }

            idx += 1
        }

        return attr
    }

    /// Inserts zero-width break opportunities after `(`, `,`, `[` and before `.` in long code tokens
    /// so AppKit wraps cleanly at syntax punctuation boundaries rather than mid-identifier.
    private static func insertPunctuationSoftBreaks(in line: String) -> String {
        guard line.count > 44 else { return line }
        var out = String()
        out.reserveCapacity(line.count + 8)
        let scalars = Array(line.unicodeScalars)
        for i in 0..<scalars.count {
            let s = scalars[i]
            if s == "." && i > 0 && i + 1 < scalars.count {
                let prev = scalars[i - 1]
                let next = scalars[i + 1]
                let prevIsCode = CharacterSet.alphanumerics.contains(prev) || prev == ")" || prev == "]"
                let nextIsIdent = CharacterSet.letters.contains(next) || next == "_"
                if prevIsCode && nextIsIdent {
                    out.unicodeScalars.append("\u{200B}")
                }
            }
            out.unicodeScalars.append(s)
            if (s == "(" || s == "{") && i + 1 < scalars.count {
                let next = scalars[i + 1]
                if next != ")" && next != "}" && next != " " {
                    out.unicodeScalars.append("\u{200B}")
                }
            }
        }
        return out
    }

    private static func isIdentifierStart(_ c: unichar) -> Bool {
        (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A) || c == 0x5F
    }

    private static func isIdentifierPart(_ c: unichar) -> Bool {
        isIdentifierStart(c) || isDigit(c)
    }

    private static func isDigit(_ c: unichar) -> Bool {
        c >= 0x30 && c <= 0x39
    }
}
