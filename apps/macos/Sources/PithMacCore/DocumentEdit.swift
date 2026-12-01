import Foundation
import PithCore

public struct DocumentEdit: Equatable {
    public let start: Int
    public let end: Int
    public let replacement: String

    public init(start: Int, end: Int, replacement: String) {
        self.start = start
        self.end = end
        self.replacement = replacement
    }

    public static func between(_ old: String, _ new: String) -> DocumentEdit? {
        guard old != new else { return nil }
        let ends = Ends(old, new)
        return DocumentEdit(
            start: ends.prefix,
            end: ends.prefix + ends.oldMiddle,
            replacement: String(new.unicodeScalars[ends.newMiddleStart..<ends.newMiddleEnd])
        )
    }

    public static func mapOffset(_ offset: Int, from old: String, to new: String) -> Int {
        let ends = Ends(old, new)
        let oldCount = ends.prefix + ends.oldMiddle + ends.suffix
        let newCount = ends.prefix + ends.newMiddle + ends.suffix
        let clamped = max(0, min(offset, oldCount))
        if clamped <= ends.prefix { return clamped }
        if clamped >= oldCount - ends.suffix { return clamped + newCount - oldCount }
        return newCount - ends.suffix
    }

    public func rebased(from old: String, onto new: String) -> (text: String, overlapped: Bool) {
        let ends = Ends(old, new)
        let changedEnd = ends.prefix + ends.oldMiddle
        let overlapped = start < changedEnd && end > ends.prefix
        let mappedEnd = Self.mapOffset(end, from: old, to: new)
        let mappedStart = overlapped ? mappedEnd : Self.mapOffset(start, from: old, to: new)
        let scalars = new.unicodeScalars
        let from = scalars.index(scalars.startIndex, offsetBy: mappedStart)
        let to = scalars.index(from, offsetBy: mappedEnd - mappedStart)
        return (String(scalars[..<from]) + replacement + String(scalars[to...]), overlapped)
    }

    public func typingParagraph(in paragraphs: [FfiDocumentParagraph]) -> String? {
        guard !replacement.contains("\n\n") else { return nil }
        return paragraphs.first { Int($0.start) <= start && end <= Int($0.end) }?.blockId
    }

    private struct Ends {
        let prefix: Int
        let suffix: Int
        let oldMiddle: Int
        let newMiddle: Int
        let newMiddleStart: String.UnicodeScalarView.Index
        let newMiddleEnd: String.UnicodeScalarView.Index

        init(_ old: String, _ new: String) {
            let a = old.unicodeScalars
            let b = new.unicodeScalars
            var i = a.startIndex
            var j = b.startIndex
            var prefix = 0
            while i != a.endIndex, j != b.endIndex, a[i] == b[j] {
                a.formIndex(after: &i)
                b.formIndex(after: &j)
                prefix += 1
            }
            var k = a.endIndex
            var l = b.endIndex
            var suffix = 0
            while k > i, l > j {
                let previousK = a.index(before: k)
                let previousL = b.index(before: l)
                guard a[previousK] == b[previousL] else { break }
                k = previousK
                l = previousL
                suffix += 1
            }
            self.prefix = prefix
            self.suffix = suffix
            oldMiddle = a.distance(from: i, to: k)
            newMiddle = b.distance(from: j, to: l)
            newMiddleStart = j
            newMiddleEnd = l
        }
    }
}
