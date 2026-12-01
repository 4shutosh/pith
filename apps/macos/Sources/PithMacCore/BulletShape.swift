import CoreGraphics

public enum BulletShape: Int, CaseIterable, Sendable {
    case disc
    case ring
    case square

    public static let ringDiameter: CGFloat = 6
    public static let ringLineWidth: CGFloat = 1.1
    public static let squareSide: CGFloat = 4.5

    public init(level: Int) {
        self = Self.allCases[level % Self.allCases.count]
    }

    public var isStroked: Bool {
        self == .ring
    }

    public func path(centredAt centre: CGPoint) -> CGPath {
        switch self {
        case .disc:
            return CGPath(ellipseIn: Self.box(centre, OutlineMetrics.bulletDiameter), transform: nil)
        case .ring:
            let inset = Self.ringLineWidth / 2
            return CGPath(ellipseIn: Self.box(centre, Self.ringDiameter).insetBy(dx: inset, dy: inset), transform: nil)
        case .square:
            return CGPath(rect: Self.box(centre, Self.squareSide), transform: nil)
        }
    }

    private static func box(_ centre: CGPoint, _ side: CGFloat) -> CGRect {
        CGRect(x: centre.x - side / 2, y: centre.y - side / 2, width: side, height: side)
    }
}
