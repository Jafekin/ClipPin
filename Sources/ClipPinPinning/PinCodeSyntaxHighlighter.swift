import AppKit
import Foundation

enum PinCodeSyntaxHighlighter {
    private static let keywords: Set<String> = [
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
        "bash", "zsh", "sh", "git", "swift", "swiftc", "xcodebuild", "brew",
        "npm", "pnpm", "yarn", "cargo", "python", "python3", "curl", "docker",
        "cd", "ls", "mkdir", "rm", "cp", "mv", "chmod", "sudo", "defaults",
        "SELECT", "FROM", "WHERE", "INSERT", "INTO", "VALUES", "UPDATE", "SET",
        "DELETE", "CREATE", "TABLE", "INDEX", "ORDER", "BY", "LIMIT", "JOIN", "PRAGMA"
    ]

    static func stripSoftBreaks(_ text: String) -> String {
        text.replacingOccurrences(of: "\u{200B}", with: "")
    }

    /// Inserts zero-width break hints before `.` in chained calls and after `,` / non-empty `(`
    /// on long lines so code wraps at clean syntax boundaries and never orphans a trailing `)`.
    static func insertPunctuationSoftBreaks(in source: String) -> String {
        let lines = source.components(separatedBy: "\n")
        var transformed: [String] = []
        transformed.reserveCapacity(lines.count)

        for line in lines {
            guard line.count > 46 else {
                transformed.append(line)
                continue
            }
            var out = String()
            out.reserveCapacity(line.count + 8)
            let scalars = Array(line.unicodeScalars)
            var inDoubleQuote = false
            var prevWasBackslash = false
            for i in 0..<scalars.count {
                let s = scalars[i]
                if s == "\"" && !prevWasBackslash {
                    inDoubleQuote.toggle()
                }
                prevWasBackslash = (s == "\\" && !prevWasBackslash)

                if !inDoubleQuote && s == "." && i > 0 && i + 1 < scalars.count {
                    let prev = scalars[i - 1]
                    let next = scalars[i + 1]
                    let prevIsCode = CharacterSet.alphanumerics.contains(prev) || prev == ")" || prev == "]"
                    let nextIsIdent = CharacterSet.letters.contains(next) || next == "_"
                    if prevIsCode && nextIsIdent {
                        out.unicodeScalars.append("\u{200B}")
                    }
                }
                out.unicodeScalars.append(s)
                if !inDoubleQuote && (s == "(" || s == "{") && i + 2 < scalars.count {
                    let next = scalars[i + 1]
                    let afterNext = scalars[i + 2]
                    // Never insert a break inside empty `()` or single-char `(x)`
                    if next != ")" && next != "}" && next != " " && afterNext != ")" && afterNext != "}" {
                        out.unicodeScalars.append("\u{200B}")
                    }
                }
            }
            transformed.append(out)
        }
        return transformed.joined(separator: "\n")
    }

    static func highlight(
        _ rawSource: String,
        fontSize: CGFloat,
        lineSpacing: CGFloat,
        isDark: Bool
    ) -> NSAttributedString {
        let codeFont = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
        let keywordFont = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .medium)

        let baseColor: NSColor = isDark
            ? NSColor(srgbRed: 0.91, green: 0.93, blue: 0.96, alpha: 1.0)
            : NSColor(srgbRed: 0.13, green: 0.15, blue: 0.19, alpha: 1.0)
        let commentColor: NSColor = isDark
            ? NSColor(srgbRed: 0.53, green: 0.60, blue: 0.68, alpha: 1.0)
            : NSColor(srgbRed: 0.43, green: 0.48, blue: 0.54, alpha: 1.0)
        let keywordColor: NSColor = isDark
            ? NSColor(srgbRed: 1.00, green: 0.48, blue: 0.70, alpha: 1.0)
            : NSColor(srgbRed: 0.61, green: 0.14, blue: 0.58, alpha: 1.0)
        let stringColor: NSColor = isDark
            ? NSColor(srgbRed: 1.00, green: 0.56, blue: 0.45, alpha: 1.0)
            : NSColor(srgbRed: 0.76, green: 0.18, blue: 0.12, alpha: 1.0)
        let numberColor: NSColor = isDark
            ? NSColor(srgbRed: 0.86, green: 0.79, blue: 0.48, alpha: 1.0)
            : NSColor(srgbRed: 0.11, green: 0.27, blue: 0.72, alpha: 1.0)
        let typeColor: NSColor = isDark
            ? NSColor(srgbRed: 0.44, green: 0.84, blue: 0.98, alpha: 1.0)
            : NSColor(srgbRed: 0.04, green: 0.40, blue: 0.49, alpha: 1.0)
        let jsonKeyColor: NSColor = isDark
            ? NSColor(srgbRed: 0.48, green: 0.76, blue: 1.00, alpha: 1.0)
            : NSColor(srgbRed: 0.03, green: 0.32, blue: 0.68, alpha: 1.0)

        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = lineSpacing
        paragraph.lineBreakMode = .byWordWrapping

        let trimmed = rawSource.trimmingCharacters(in: .whitespacesAndNewlines)
        let isJSON = (trimmed.hasPrefix("{") && trimmed.hasSuffix("}"))
            || (trimmed.hasPrefix("[") && trimmed.hasSuffix("]"))
        let softWrapped = insertPunctuationSoftBreaks(in: rawSource)
        let lines = softWrapped.components(separatedBy: "\n")

        let result = NSMutableAttributedString()
        let newlineAttr = NSAttributedString(
            string: "\n",
            attributes: [
                .font: codeFont,
                .foregroundColor: baseColor,
                .paragraphStyle: paragraph
            ]
        )

        for (lineIdx, line) in lines.enumerated() {
            if lineIdx > 0 {
                result.append(newlineAttr)
            }
            result.append(highlightLine(
                line,
                isJSON: isJSON,
                codeFont: codeFont,
                keywordFont: keywordFont,
                paragraph: paragraph,
                baseColor: baseColor,
                commentColor: commentColor,
                keywordColor: keywordColor,
                stringColor: stringColor,
                numberColor: numberColor,
                typeColor: typeColor,
                jsonKeyColor: jsonKeyColor
            ))
        }

        return result
    }

    private static func highlightLine(
        _ line: String,
        isJSON: Bool,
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
            .paragraphStyle: paragraph
        ]
        let attr = NSMutableAttributedString(string: line, attributes: baseAttrs)
        let nsLine = line as NSString
        let length = nsLine.length
        guard length > 0 else { return attr }

        let trimmedLead = line.drop(while: { $0 == " " || $0 == "\t" })
        if !isJSON && trimmedLead.hasPrefix("#") && !trimmedLead.hasPrefix("#include") && !trimmedLead.hasPrefix("#define") {
            attr.addAttribute(.foregroundColor, value: commentColor, range: NSRange(location: 0, length: length))
            return attr
        }

        var idx = 0
        while idx < length {
            let cu = nsLine.character(at: idx)
            if cu == 0x200B {
                idx += 1
                continue
            }

            // 1. Line comment //...
            if !isJSON, cu == 0x2F, idx + 1 < length, nsLine.character(at: idx + 1) == 0x2F {
                let isURLScheme = (idx > 0 && nsLine.character(at: idx - 1) == 0x3A)
                if !isURLScheme {
                    attr.addAttribute(.foregroundColor, value: commentColor, range: NSRange(location: idx, length: length - idx))
                    break
                }
            }

            // 2. String literal "..." or '...'
            if cu == 0x22 || (!isJSON && cu == 0x27) {
                let quote = cu
                let start = idx
                idx += 1
                var interpRanges: [NSRange] = []

                while idx < length {
                    let c = nsLine.character(at: idx)
                    if c == 0x5C {
                        if quote == 0x22, idx + 1 < length, nsLine.character(at: idx + 1) == 0x28 {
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
                    if look < length && nsLine.character(at: look) == 0x3A {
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
            if cu == 0x2D,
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

            // 4. Identifier / Keyword / Type / @Attribute
            if isIdentifierStart(cu) || cu == 0x40 || cu == 0x23 {
                let start = idx
                let isDirective = (cu == 0x40 || cu == 0x23)
                idx += 1
                while idx < length && isIdentifierPart(nsLine.character(at: idx)) {
                    idx += 1
                }
                let tokenRange = NSRange(location: start, length: idx - start)
                let rawToken = nsLine.substring(with: tokenRange)
                let token = stripSoftBreaks(rawToken)

                if isDirective && token.count > 1 {
                    attr.addAttributes([.foregroundColor: keywordColor, .font: keywordFont], range: tokenRange)
                } else if keywords.contains(token) {
                    attr.addAttributes([.foregroundColor: keywordColor, .font: keywordFont], range: tokenRange)
                } else if let firstScalar = token.unicodeScalars.first,
                          CharacterSet.uppercaseLetters.contains(firstScalar) {
                    attr.addAttribute(.foregroundColor, value: typeColor, range: tokenRange)
                }
                continue
            }

            // 5. Numeric literal
            if isDigit(cu) && (idx == 0 || !isIdentifierPart(nsLine.character(at: idx - 1))) {
                let start = idx
                idx += 1
                while idx < length {
                    let c = nsLine.character(at: idx)
                    if isDigit(c) || c == 0x2E || c == 0x5F || c == 0x78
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
