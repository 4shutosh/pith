import AppKit

public enum TaskMarkClick: Equatable {
    case openMenu
    case toggleDone
    case zoomIn

    public static func resolve(_ flags: NSEvent.ModifierFlags, canZoom: Bool) -> TaskMarkClick {
        if flags.contains(.option) {
            return .toggleDone
        }
        if canZoom && flags.contains(.command) {
            return .zoomIn
        }
        return .openMenu
    }

    public static func help(canZoom: Bool) -> String {
        canZoom ? "Set status · ⌥-click marks done · ⌘-click zooms in" : "Set status · ⌥-click marks done"
    }
}
