import Foundation
import PithCore

public struct TocHeading: Equatable, Identifiable {
    public let id: String
    public let blockId: String
    public let level: UInt8
    public let title: String
    public let documentOffset: UInt32?

    public init(
        id: String,
        blockId: String,
        level: UInt8,
        title: String,
        documentOffset: UInt32? = nil
    ) {
        self.id = id
        self.blockId = blockId
        self.level = level
        self.title = title
        self.documentOffset = documentOffset
    }
}

public enum PageTableOfContents {
    public static func fromOutline(rows: [FfiFlatBlockRow]) -> [TocHeading] {
        var out: [TocHeading] = []
        for row in rows {
            guard case let .heading(level) = row.kind else { continue }
            let title = row.display.runs.map(\.display).joined().trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { continue }
            out.append(TocHeading(id: row.id, blockId: row.id, level: level, title: title))
        }
        return out
    }

    public static func fromDocument(view: FfiDocumentView) -> [TocHeading] {
        let scalars = view.text.unicodeScalars
        var out: [TocHeading] = []
        for paragraph in view.paragraphs {
            for line in paragraph.lines {
                guard case let .heading(level) = line.kind else { continue }
                let absStart = Int(paragraph.start + line.start)
                let absEnd = absStart + Int(line.len)
                guard let startIdx = scalars.index(scalars.startIndex, offsetBy: absStart, limitedBy: scalars.endIndex),
                      let endIdx = scalars.index(scalars.startIndex, offsetBy: absEnd, limitedBy: scalars.endIndex) else {
                    continue
                }
                let raw = String(scalars[startIdx..<endIdx])
                let title = stripHeadingPrefix(raw)
                guard !title.isEmpty else { continue }
                out.append(
                    TocHeading(
                        id: "\(paragraph.blockId):\(line.start)",
                        blockId: paragraph.blockId,
                        level: level,
                        title: title,
                        documentOffset: paragraph.start + line.start
                    )
                )
            }
        }
        return out
    }

    public static func activeIndex(headings: [TocHeading], focusedBlockId: String?) -> Int {
        guard !headings.isEmpty, let focusedBlockId else { return 0 }
        return headings.firstIndex { $0.blockId == focusedBlockId } ?? 0
    }

    private static func stripHeadingPrefix(_ raw: String) -> String {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasPrefix("#") {
            trimmed.removeFirst()
        }
        return trimmed.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
