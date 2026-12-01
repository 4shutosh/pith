import CoreGraphics

public enum OutlineMetrics {
    public static let indent: CGFloat = 24
    public static let compactIndentStep: CGFloat = 16
    public static let compactBelowWidth: CGFloat = 460
    public static let markerWidth: CGFloat = 18
    public static let textGap: CGFloat = 8
    public static let bulletDiameter: CGFloat = 5

    public static var textInset: CGFloat {
        markerWidth + textGap
    }

    public static func isCompact(contentWidth: CGFloat) -> Bool {
        contentWidth < compactBelowWidth
    }

    public static func indentStep(contentWidth: CGFloat) -> CGFloat {
        isCompact(contentWidth: contentWidth) ? compactIndentStep : indent
    }
}
