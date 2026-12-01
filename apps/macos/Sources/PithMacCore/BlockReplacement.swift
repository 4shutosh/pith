import AppKit
import PithCore

public final class BlockReplacement: NSObject {
    public enum Content {
        case table(FfiDocumentTable, naturalWidths: [CGFloat])
        case diagram(NSImage)
        case diagramError(String)
    }

    public let content: Content
    public let height: CGFloat

    public init(content: Content, height: CGFloat) {
        self.content = content
        self.height = height
    }

    public static func table(_ table: FfiDocumentTable) -> BlockReplacement {
        BlockReplacement(
            content: .table(table, naturalWidths: TableLayout.naturalWidths(table)),
            height: CGFloat(table.rows.count) * DocumentLayout.tableRowHeight + 1
        )
    }

    public static func diagram(_ outcome: MermaidRenderer.Outcome, width: CGFloat) -> BlockReplacement {
        switch outcome {
        case let .image(image):
            let scale = min(1, max(width, 1) / max(image.size.width, 1))
            return BlockReplacement(content: .diagram(image), height: ceil(image.size.height * scale) + DocumentLayout.codePanelPadding * 2)
        case let .failure(message):
            return BlockReplacement(content: .diagramError(message), height: DocumentLayout.tableRowHeight * 2)
        }
    }
}

public enum TableLayout {
    public static func columnWidths(natural: [CGFloat], available: CGFloat, minimum: CGFloat) -> [CGFloat] {
        let total = natural.reduce(0, +)
        guard total > available, !natural.isEmpty else { return natural }
        let floor = min(minimum, available / CGFloat(natural.count))
        let flexible = natural.map { max($0 - floor, 0) }
        let flexibleTotal = flexible.reduce(0, +)
        let room = max(available - floor * CGFloat(natural.count), 0)
        return flexible.map { floor + (flexibleTotal > 0 ? $0 / flexibleTotal * room : 0) }
    }

    static let headerFont = BlockStyle.boldAttributes[.font] as? NSFont ?? BlockStyle.font

    public static func naturalWidths(_ table: FfiDocumentTable) -> [CGFloat] {
        let padding = DocumentLayout.tableCellPadding
        return (0..<table.alignments.count).map { column in
            table.rows.enumerated().map { index, row in
                let text = column < row.count ? row[column] : ""
                let font = index == 0 ? headerFont : BlockStyle.font
                return ceil((text as NSString).size(withAttributes: [.font: font]).width) + padding * 2
            }.max() ?? padding * 2
        }
    }

    public static func draw(_ table: FfiDocumentTable, naturalWidths natural: [CGFloat], in rect: NSRect) {
        let font = BlockStyle.font
        let headerFont = Self.headerFont
        let padding = DocumentLayout.tableCellPadding
        let columns = table.alignments.count
        guard columns > 0, natural.count == columns else { return }
        let widths = columnWidths(natural: natural, available: rect.width, minimum: DocumentLayout.tableMinimumColumn)
        let tableWidth = widths.reduce(0, +)
        let rowHeight = DocumentLayout.tableRowHeight
        let frame = NSRect(x: rect.minX, y: rect.minY, width: tableWidth, height: rowHeight * CGFloat(table.rows.count))

        Theme.nsCodeBg.setFill()
        NSRect(x: frame.minX, y: frame.minY, width: frame.width, height: rowHeight).fill()
        Theme.nsDivider.setStroke()
        let border = NSBezierPath(rect: frame.insetBy(dx: 0.5, dy: 0.5))
        border.lineWidth = 1
        border.stroke()
        for row in 1..<max(table.rows.count, 1) {
            let y = frame.minY + rowHeight * CGFloat(row) + 0.5
            NSBezierPath.strokeLine(from: NSPoint(x: frame.minX, y: y), to: NSPoint(x: frame.maxX, y: y))
        }
        var x = frame.minX
        for width in widths.dropLast() {
            x += width
            NSBezierPath.strokeLine(from: NSPoint(x: x + 0.5, y: frame.minY), to: NSPoint(x: x + 0.5, y: frame.maxY))
        }

        for (index, row) in table.rows.enumerated() {
            var cellX = frame.minX
            for column in 0..<columns {
                let text = column < row.count ? row[column] : ""
                let paragraph = NSMutableParagraphStyle()
                paragraph.lineBreakMode = .byTruncatingTail
                paragraph.alignment = alignment(table.alignments[column])
                let attributes: [NSAttributedString.Key: Any] = [
                    .font: index == 0 ? headerFont : font,
                    .foregroundColor: index == 0 ? Theme.nsTextStrong : Theme.nsTextPrimary,
                    .paragraphStyle: paragraph,
                ]
                let lineHeight = ceil((index == 0 ? headerFont : font).boundingRectForFont.height)
                let cell = NSRect(
                    x: cellX + padding,
                    y: frame.minY + rowHeight * CGFloat(index) + (rowHeight - lineHeight) / 2,
                    width: max(widths[column] - padding * 2, 0),
                    height: lineHeight
                )
                (text as NSString).draw(with: cell, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: attributes)
                cellX += widths[column]
            }
        }
    }

    private static func alignment(_ align: FfiColumnAlign) -> NSTextAlignment {
        switch align {
        case .default, .left: return .left
        case .center: return .center
        case .right: return .right
        }
    }
}
