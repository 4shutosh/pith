import AppKit
import Foundation

public enum CodeHighlighter {
    private static let keywords: Set<String> = [
        "fn", "let", "mut", "pub", "struct", "enum", "impl", "trait", "for", "in", "while", "loop",
        "if", "else", "match", "return", "use", "mod", "crate", "where", "async", "await", "move",
        "ref", "const", "static", "type", "unsafe", "extern", "as", "break", "continue", "self", "Self",
        "func", "var", "class", "actor", "protocol", "extension", "guard", "switch", "case", "default",
        "import", "private", "fileprivate", "internal", "public", "open", "throws", "throw", "try",
        "catch", "defer", "init", "deinit", "nil", "true", "false", "null", "undefined", "None", "True", "False",
        "def", "lambda", "from", "with", "yield", "pass", "raise", "except", "finally", "and", "or", "not",
        "function", "export", "new", "this", "super", "extends", "implements", "interface", "readonly",
        "package", "go", "chan", "select", "range", "map", "make", "len",
        "SELECT", "FROM", "WHERE", "INSERT", "INTO", "UPDATE", "DELETE", "CREATE", "TABLE", "INDEX",
        "JOIN", "LEFT", "RIGHT", "INNER", "ON", "GROUP", "ORDER", "BY", "LIMIT", "VALUES", "SET", "AND", "OR", "NOT", "NULL",
    ]

    private static let hashCommentLanguages: Set<String> = [
        "py", "python", "sh", "bash", "zsh", "shell", "yaml", "yml", "toml", "rb", "ruby", "r", "dockerfile", "makefile",
    ]

    private static let dashCommentLanguages: Set<String> = ["sql", "lua", "haskell", "hs"]

    public static func apply(to storage: NSTextStorage, range: NSRange, language: String?) {
        guard range.length > 0, range.location + range.length <= storage.length else { return }
        let lang = language?.lowercased() ?? ""
        let text = (storage.string as NSString).substring(with: range)
        let scalars = Array(text.utf16)
        let count = scalars.count
        var i = 0

        func paint(_ start: Int, _ end: Int, _ color: NSColor) {
            guard end > start else { return }
            storage.addAttribute(.foregroundColor, value: color, range: NSRange(location: range.location + start, length: end - start))
        }

        let hashComments = hashCommentLanguages.contains(lang)
        let dashComments = dashCommentLanguages.contains(lang)

        while i < count {
            let c = scalars[i]
            if c == 0x2F, i + 1 < count, scalars[i + 1] == 0x2F {
                let start = i
                while i < count, scalars[i] != 0x0A { i += 1 }
                paint(start, i, Theme.nsTextTertiary)
                continue
            }
            if c == 0x2F, i + 1 < count, scalars[i + 1] == 0x2A {
                let start = i
                i += 2
                while i + 1 < count, !(scalars[i] == 0x2A && scalars[i + 1] == 0x2F) { i += 1 }
                i = min(i + 2, count)
                paint(start, i, Theme.nsTextTertiary)
                continue
            }
            if hashComments, c == 0x23 {
                let start = i
                while i < count, scalars[i] != 0x0A { i += 1 }
                paint(start, i, Theme.nsTextTertiary)
                continue
            }
            if dashComments, c == 0x2D, i + 1 < count, scalars[i + 1] == 0x2D {
                let start = i
                while i < count, scalars[i] != 0x0A { i += 1 }
                paint(start, i, Theme.nsTextTertiary)
                continue
            }
            if c == 0x22 || c == 0x27 || c == 0x60 {
                let quote = c
                let start = i
                i += 1
                while i < count {
                    if scalars[i] == 0x5C, i + 1 < count {
                        i += 2
                        continue
                    }
                    if scalars[i] == quote {
                        i += 1
                        break
                    }
                    if scalars[i] == 0x0A, quote != 0x60 {
                        break
                    }
                    i += 1
                }
                paint(start, i, Theme.nsTag)
                continue
            }
            if isDigit(c), i == 0 || !isIdentContinue(scalars[i - 1]) {
                let start = i
                while i < count, isDigit(scalars[i]) || scalars[i] == 0x2E || scalars[i] == 0x5F || scalars[i] == 0x78 || scalars[i] == 0x58 || isHexLetter(scalars[i]) {
                    i += 1
                }
                paint(start, i, Theme.nsDone)
                continue
            }
            if isIdentStart(c) {
                let start = i
                while i < count, isIdentContinue(scalars[i]) { i += 1 }
                let word = String(utf16CodeUnits: Array(scalars[start..<i]), count: i - start)
                if keywords.contains(word) {
                    paint(start, i, Theme.nsLink)
                } else if isUpper(scalars[start]), word.count > 1, !word.allSatisfy({ $0.isUppercase || $0 == "_" }) {
                    paint(start, i, Theme.nsCodeText)
                }
                continue
            }
            i += 1
        }
    }

    private static func isDigit(_ c: UInt16) -> Bool {
        c >= 0x30 && c <= 0x39
    }

    private static func isUpper(_ c: UInt16) -> Bool {
        c >= 0x41 && c <= 0x5A
    }

    private static func isHexLetter(_ c: UInt16) -> Bool {
        (c >= 0x41 && c <= 0x46) || (c >= 0x61 && c <= 0x66)
    }

    private static func isIdentStart(_ c: UInt16) -> Bool {
        (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A) || c == 0x5F
    }

    private static func isIdentContinue(_ c: UInt16) -> Bool {
        isIdentStart(c) || isDigit(c)
    }
}
