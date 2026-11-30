import Foundation

public final class ScrollHoverGate {
    public static let quietAfterScroll: TimeInterval = 0.25

    private var lastScroll: TimeInterval?

    public init() {}

    public func noteScroll(at time: TimeInterval) {
        lastScroll = time
    }

    public func allowsHover(at time: TimeInterval) -> Bool {
        guard let lastScroll else { return true }
        return time - lastScroll >= Self.quietAfterScroll
    }
}
