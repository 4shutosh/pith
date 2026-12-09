import AppKit
import Foundation

public enum CodeHighlighter {
    private static let keywords: Set<String> = [
        "fn", "let", "mut", "pub", "struct", "enum", "impl", "trait", "for", "in", "while", "loop",
        "if", "else", "match", "return", "use", "mod", "crate", "where", "async", "await", "move",
        "ref", "const", "static", "type", "unsafe", "extern", "as", "break", "continue", "self", "Self",
        "func", "var", "class", "actor", "protocol", "extension", "guard", "switch", "case", "default",
        "import", "private", "fileprivate", "internal", "public", "open", "throws", "throw", "try",
        "catch", "defer", "init", "deinit", "some", "any", "weak", "unowned", "override", "final",
        "def", "lambda", "from", "with", "yield", "pass", "raise", "except", "finally", "and", "or", "not", "elif", "is",
        "function", "export", "new", "this", "super", "extends", "implements", "interface", "readonly", "typeof", "keyof", "void",
        "package", "go", "chan", "select", "range", "map", "make", "len", "do", "then", "fi", "done", "esac",
        "SELECT", "FROM", "WHERE", "INSERT", "INTO", "UPDATE", "DELETE", "CREATE", "TABLE", "INDEX",
        "JOIN", "LEFT", "RIGHT", "INNER", "ON", "GROUP", "ORDER", "BY", "LIMIT", "VALUES", "SET", "AND", "OR", "NOT", "AS",
        "select", "from", "where", "insert", "into", "update", "delete", "create", "table", "index",
    ]

    private static let literals: Set<String> = [
        "true", "false", "nil", "null", "undefined", "None", "True", "False", "NULL",
    ]

    private static let hashCommentLanguages: Set<String> = [
        "", "py", "python", "sh", "bash", "zsh", "shell", "yaml", "yml", "toml", "rb", "ruby", "r", "dockerfile", "makefile",
    ]

    private static let dashCommentLanguages: Set<String> = ["sql", "lua", "haskell", "hs"]

    private static let commentFont: NSFont = {
        let base = BlockStyle.codeAttributes[.font] as? NSFont ?? BlockStyle.font
        return NSFontManager.shared.convert(base, toHaveTrait: .italicFontMask)
    }()

    public static func apply(to storage: NSTextStorage, range: NSRange, language: String?) {
        guard range.length > 0, range.location + range.length <= storage.length else { return }
        let lang = language?.lowercased() ?? ""
        let text = (storage.string as NSString).substring(with: range)
        let scalars = Array(text.utf16)
        let count = scalars.count
        var i = 0

        func paint(_ start: Int, _ end: Int, _ color: NSColor, italic: Bool = false) {
            guard end > start else { return }
            let target = NSRange(location: range.location + start, length: end - start)
            storage.addAttribute(.foregroundColor, value: color, range: target)
            if italic {
                storage.addAttribute(.font, value: commentFont, range: target)
            }
        }

        let hashComments = hashCommentLanguages.contains(lang)
        let dashComments = dashCommentLanguages.contains(lang)

        while i < count {
            let c = scalars[i]
            if c == 0x2F, i + 1 < count, scalars[i + 1] == 0x2F {
                let start = i
                while i < count, scalars[i] != 0x0A { i += 1 }
                paint(start, i, Theme.nsSyntaxComment, italic: true)
                continue
            }
            if c == 0x2F, i + 1 < count, scalars[i + 1] == 0x2A {
                let start = i
                i += 2
                while i + 1 < count, !(scalars[i] == 0x2A && scalars[i + 1] == 0x2F) { i += 1 }
                i = min(i + 2, count)
                paint(start, i, Theme.nsSyntaxComment, italic: true)
                continue
            }
            if hashComments, c == 0x23, i + 1 >= count || scalars[i + 1] != 0x5B {
                let start = i
                while i < count, scalars[i] != 0x0A { i += 1 }
                paint(start, i, Theme.nsSyntaxComment, italic: true)
                continue
            }
            if dashComments, c == 0x2D, i + 1 < count, scalars[i + 1] == 0x2D {
                let start = i
                while i < count, scalars[i] != 0x0A { i += 1 }
                paint(start, i, Theme.nsSyntaxComment, italic: true)
                continue
            }
            if c == 0x40 || c == 0x24 {
                let start = i
                i += 1
                while i < count, isIdentContinue(scalars[i]) { i += 1 }
                if i > start + 1 {
                    paint(start, i, Theme.nsSyntaxProperty)
                    continue
                }
                i = start + 1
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
                var lookahead = i
                while lookahead < count, scalars[lookahead] == 0x20 || scalars[lookahead] == 0x09 {
                    lookahead += 1
                }
                let isObjectKey = quote == 0x22 && lookahead < count && scalars[lookahead] == 0x3A
                paint(start, i, isObjectKey ? Theme.nsSyntaxProperty : Theme.nsSyntaxString)
                continue
            }
            if isDigit(c), i == 0 || !isIdentContinue(scalars[i - 1]) {
                let start = i
                while i < count, isDigit(scalars[i]) || scalars[i] == 0x2E || scalars[i] == 0x5F || scalars[i] == 0x78 || scalars[i] == 0x58 || isHexLetter(scalars[i]) {
                    i += 1
                }
                paint(start, i, Theme.nsSyntaxNumber)
                continue
            }
            if isIdentStart(c) {
                let start = i
                while i < count, isIdentContinue(scalars[i]) { i += 1 }
                let word = String(utf16CodeUnits: Array(scalars[start..<i]), count: i - start)
                var lookahead = i
                while lookahead < count, scalars[lookahead] == 0x20 || scalars[lookahead] == 0x09 {
                    lookahead += 1
                }
                let nextChar = lookahead < count ? scalars[lookahead] : 0
                if keywords.contains(word) {
                    paint(start, i, Theme.nsSyntaxKeyword)
                } else if literals.contains(word) {
                    paint(start, i, Theme.nsSyntaxNumber)
                } else if nextChar == 0x28 {
                    paint(start, i, Theme.nsSyntaxFunction)
                } else if nextChar == 0x3A, lookahead + 1 >= count || scalars[lookahead + 1] != 0x3A {
                    paint(start, i, Theme.nsSyntaxProperty)
                } else if word.count > 1, word.allSatisfy({ $0.isUppercase || $0.isNumber || $0 == "_" }), word.contains(where: \.isUppercase) {
                    paint(start, i, Theme.nsSyntaxNumber)
                } else if isUpper(scalars[start]), word.count > 1 {
                    paint(start, i, Theme.nsSyntaxType)
                } else if start > 0, scalars[start - 1] == 0x2E {
                    paint(start, i, Theme.nsSyntaxProperty)
                }
                continue
            }
            if isOperator(c) {
                paint(i, i + 1, Theme.nsSyntaxKeyword)
            } else if isPunctuation(c) {
                paint(i, i + 1, Theme.nsSyntaxPunctuation)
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

    private static func isOperator(_ c: UInt16) -> Bool {
        switch c {
        case 0x21, 0x25, 0x26, 0x2A, 0x2B, 0x2D, 0x2F, 0x3C, 0x3D, 0x3E, 0x3F, 0x5E, 0x7C, 0x7E:
            return true
        default:
            return false
        }
    }

    private static func isPunctuation(_ c: UInt16) -> Bool {
        switch c {
        case 0x28, 0x29, 0x2C, 0x2E, 0x3A, 0x3B, 0x5B, 0x5D, 0x7B, 0x7D:
            return true
        default:
            return false
        }
    }
}
