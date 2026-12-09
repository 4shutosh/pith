import AppKit
import PithCore

public final class BlockReplacement: NSObject {
    public enum Content {
        case table(FfiDocumentTable, naturalWidths: [CGFloat], rowHeights: [CGFloat])
        case diagram(NSImage)
        case diagramError(String)
        case image(NSImage)
        case imageAlt(String)
    }

    public let content: Content
    public let height: CGFloat

    public init(content: Content, height: CGFloat) {
        self.content = content
        self.height = height
    }

    public static func table(_ table: FfiDocumentTable, width: CGFloat = EditorLayout.maximumContentWidth) -> BlockReplacement {
        let natural = TableLayout.naturalWidths(table)
        let widths = TableLayout.columnWidths(natural: natural, available: max(width, DocumentLayout.tableMinimumColumn), minimum: DocumentLayout.tableMinimumColumn)
        let rowHeights = TableLayout.rowHeights(table, widths: widths)
        return BlockReplacement(
            content: .table(table, naturalWidths: natural, rowHeights: rowHeights),
            height: rowHeights.reduce(0, +) + 1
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

    public static func image(_ image: NSImage, width: CGFloat) -> BlockReplacement {
        let scale = min(1, max(width, 1) / max(image.size.width, 1))
        return BlockReplacement(content: .image(image), height: ceil(image.size.height * scale) + DocumentLayout.codePanelPadding * 2)
    }

    public static func imageAlt(_ alt: String) -> BlockReplacement {
        BlockReplacement(content: .imageAlt(alt), height: DocumentLayout.tableRowHeight + DocumentLayout.codePanelPadding * 2)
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
    private static let verticalPadding: CGFloat = 8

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

    public static func rowHeights(_ table: FfiDocumentTable, widths: [CGFloat]) -> [CGFloat] {
        let padding = DocumentLayout.tableCellPadding
        return table.rows.enumerated().map { index, row in
            let font = index == 0 ? headerFont : BlockStyle.font
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineBreakMode = .byWordWrapping
            let attributes: [NSAttributedString.Key: Any] = [.font: font, .paragraphStyle: paragraph]
            var tallest = DocumentLayout.tableRowHeight
            for column in 0..<widths.count {
                let text = column < row.count ? row[column] : ""
                let available = max(widths[column] - padding * 2, 1)
                let measured = (text as NSString).boundingRect(
                    with: NSSize(width: available, height: .greatestFiniteMagnitude),
                    options: [.usesLineFragmentOrigin, .usesFontLeading],
                    attributes: attributes
                )
                tallest = max(tallest, ceil(measured.height) + verticalPadding * 2)
            }
            return tallest
        }
    }

    public static func draw(_ table: FfiDocumentTable, naturalWidths natural: [CGFloat], rowHeights: [CGFloat], in rect: NSRect) {
        let font = BlockStyle.font
        let headerFont = Self.headerFont
        let padding = DocumentLayout.tableCellPadding
        let columns = table.alignments.count
        guard columns > 0, natural.count == columns else { return }
        let widths = columnWidths(natural: natural, available: rect.width, minimum: DocumentLayout.tableMinimumColumn)
        let heights = rowHeights.count == table.rows.count ? rowHeights : self.rowHeights(table, widths: widths)
        let tableWidth = widths.reduce(0, +)
        let tableHeight = heights.reduce(0, +)
        let frame = NSRect(x: rect.minX, y: rect.minY, width: tableWidth, height: tableHeight)

        if let firstHeight = heights.first {
            Theme.nsCodeBg.setFill()
            NSRect(x: frame.minX, y: frame.minY, width: frame.width, height: firstHeight).fill()
        }
        Theme.nsDivider.setStroke()
        let border = NSBezierPath(rect: frame.insetBy(dx: 0.5, dy: 0.5))
        border.lineWidth = 1
        border.stroke()
        var rowY = frame.minY
        for height in heights.dropLast() {
            rowY += height
            NSBezierPath.strokeLine(from: NSPoint(x: frame.minX, y: rowY + 0.5), to: NSPoint(x: frame.maxX, y: rowY + 0.5))
        }
        var x = frame.minX
        for width in widths.dropLast() {
            x += width
            NSBezierPath.strokeLine(from: NSPoint(x: x + 0.5, y: frame.minY), to: NSPoint(x: x + 0.5, y: frame.maxY))
        }

        var currentY = frame.minY
        for (index, row) in table.rows.enumerated() {
            let rowHeight = heights[index]
            var cellX = frame.minX
            for column in 0..<columns {
                let text = column < row.count ? row[column] : ""
                let cellFont = index == 0 ? headerFont : font
                let paragraph = NSMutableParagraphStyle()
                paragraph.lineBreakMode = .byWordWrapping
                paragraph.alignment = alignment(table.alignments[column])
                let attributes: [NSAttributedString.Key: Any] = [
                    .font: cellFont,
                    .foregroundColor: index == 0 ? Theme.nsTextStrong : Theme.nsTextPrimary,
                    .paragraphStyle: paragraph,
                ]
                let available = max(widths[column] - padding * 2, 0)
                let measured = (text as NSString).boundingRect(
                    with: NSSize(width: max(available, 1), height: .greatestFiniteMagnitude),
                    options: [.usesLineFragmentOrigin, .usesFontLeading],
                    attributes: attributes
                )
                let textHeight = min(ceil(measured.height), max(rowHeight - verticalPadding * 2, 0))
                let cell = NSRect(
                    x: cellX + padding,
                    y: currentY + max((rowHeight - textHeight) / 2, verticalPadding),
                    width: available,
                    height: textHeight
                )
                (text as NSString).draw(with: cell, options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attributes)
                cellX += widths[column]
            }
            currentY += rowHeight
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
