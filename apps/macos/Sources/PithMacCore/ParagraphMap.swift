import Foundation
import PithCore

public struct ParagraphSlot: Equatable {
    public var range: NSRange
    public let depth: UInt32
    public let blockId: String

    public init(range: NSRange, depth: UInt32, blockId: String) {
        self.range = range
        self.depth = depth
        self.blockId = blockId
    }
}

public struct ParagraphMap: Equatable {
    public private(set) var slots: [ParagraphSlot]

    public init(slots: [ParagraphSlot] = []) {
        self.slots = slots
    }

    public init(_ document: FfiDocumentView) {
        let bounds = document.paragraphs.flatMap { [Int($0.start), Int($0.end)] }
        let offsets = TextOffsets.utf16(fromAscendingScalars: bounds, in: document.text)
        slots = document.paragraphs.enumerated().map { index, paragraph in
            let start = offsets[index * 2]
            let end = offsets[index * 2 + 1]
            return ParagraphSlot(
                range: NSRange(location: start, length: max(end - start, 0)),
                depth: paragraph.depth,
                blockId: paragraph.blockId
            )
        }
    }

    public func slot(containing location: Int) -> ParagraphSlot? {
        slots.last { $0.range.location <= location && location <= NSMaxRange($0.range) }
    }

    public func slot(for blockId: String) -> ParagraphSlot? {
        slots.first { $0.blockId == blockId }
    }

    public func isBetweenParagraphs(_ range: NSRange) -> Bool {
        !slots.isEmpty && !slots.contains { $0.range.location <= NSMaxRange(range) && range.location <= NSMaxRange($0.range) }
    }

    public func isWithinOneParagraph(_ range: NSRange) -> Bool {
        slots.contains { $0.range.location <= range.location && NSMaxRange(range) <= NSMaxRange($0.range) }
    }

    public mutating func shift(editing range: NSRange, insertedLength: Int) {
        let delta = insertedLength - range.length
        let editEnd = NSMaxRange(range)
        var shifted: [ParagraphSlot] = []
        shifted.reserveCapacity(slots.count)
        for slot in slots {
            let start = slot.range.location
            let end = NSMaxRange(slot.range)
            var next = slot
            if end < range.location {
                next = slot
            } else if start > editEnd {
                next.range.location += delta
            } else {
                let newStart = min(start, range.location)
                next.range = NSRange(location: newStart, length: max(max(end, editEnd) + delta - newStart, 0))
            }
            if let last = shifted.last, next.range.location <= NSMaxRange(last.range) {
                let merged = max(NSMaxRange(last.range), NSMaxRange(next.range))
                shifted[shifted.count - 1].range.length = merged - last.range.location
            } else {
                shifted.append(next)
            }
        }
        slots = shifted
    }
}
