import Foundation

public enum JournalDateFormat: String, CaseIterable, Codable, Identifiable {
    case iso
    case medium
    case weekday
    case dayFirst

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .iso: return "ISO"
        case .medium: return "Short"
        case .weekday: return "Full"
        case .dayFirst: return "Day first"
        }
    }

    private static let mediumFormatter: DateFormatter = makeFormatter("MMM d, yyyy")
    private static let weekdayFormatter: DateFormatter = makeFormatter("EEE, MMM d, yyyy")
    private static let dayFirstFormatter: DateFormatter = makeFormatter("d MMM yyyy")

    private static func makeFormatter(_ format: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .gmt
        formatter.dateFormat = format
        return formatter
    }

    public func format(_ isoDate: String) -> String {
        guard self != .iso else { return isoDate }
        guard let date = Self.parseISO(isoDate) else { return isoDate }
        switch self {
        case .iso: return isoDate
        case .medium: return Self.mediumFormatter.string(from: date)
        case .weekday: return Self.weekdayFormatter.string(from: date)
        case .dayFirst: return Self.dayFirstFormatter.string(from: date)
        }
    }

    private static func parseISO(_ raw: String) -> Date? {
        let parts = raw.split(separator: "-")
        guard parts.count == 3,
              parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              let year = Int(parts[0]),
              let month = Int(parts[1]),
              let day = Int(parts[2]) else {
            return nil
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        guard let date = calendar.date(from: DateComponents(year: year, month: month, day: day)) else { return nil }
        let check = calendar.dateComponents([.year, .month, .day], from: date)
        guard check.year == year, check.month == month, check.day == day else { return nil }
        return date
    }
}

public enum TaskMarkStyle: String, CaseIterable, Codable, Identifiable {
    case arc
    case gauge

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .arc: return "Arc"
        case .gauge: return "Gauge"
        }
    }
}

public enum AppDefaults {
    public static let snapshotSuite = "app.pith.snapshot"

    public static let store: UserDefaults = {
        guard ProcessInfo.processInfo.environment["PITH_SNAPSHOT"] != nil,
              let isolated = UserDefaults(suiteName: snapshotSuite) else {
            return .standard
        }
        isolated.removePersistentDomain(forName: snapshotSuite)
        return isolated
    }()
}

@MainActor
public final class AppSettings: ObservableObject {
    public static let shared = AppSettings(defaults: AppDefaults.store)

    @Published public var accent: AccentPalette {
        didSet {
            Theme.currentAccent = accent
            defaults.set(accent.rawValue, forKey: accentKey)
        }
    }

    @Published public var surface: SurfaceStyle {
        didSet {
            Theme.currentSurface = surface
            defaults.set(surface.rawValue, forKey: surfaceKey)
        }
    }

    @Published public var dateFormat: JournalDateFormat {
        didSet {
            defaults.set(dateFormat.rawValue, forKey: dateFormatKey)
        }
    }

    @Published public var showLinkBrackets: Bool {
        didSet {
            defaults.set(showLinkBrackets, forKey: linkBracketsKey)
        }
    }

    @Published public var taskMarkStyle: TaskMarkStyle {
        didSet {
            defaults.set(taskMarkStyle.rawValue, forKey: taskMarkStyleKey)
        }
    }

    @Published public var showLinkedReferences: Bool {
        didSet {
            defaults.set(showLinkedReferences, forKey: showLinkedReferencesKey)
        }
    }

    @Published public var showUnlinkedReferences: Bool {
        didSet {
            defaults.set(showUnlinkedReferences, forKey: showUnlinkedReferencesKey)
        }
    }

    private let defaults: UserDefaults
    private let taskMarkStyleKey = "pith.taskMarkStyle"
    private let accentKey = "pith.accent"
    private let surfaceKey = "pith.surface"
    private let dateFormatKey = "pith.dateFormat"
    private let linkBracketsKey = "pith.showLinkBrackets"
    private let showLinkedReferencesKey = "pith.showLinkedReferences"
    private let showUnlinkedReferencesKey = "pith.showUnlinkedReferences"

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let storedAccent = defaults.string(forKey: accentKey).flatMap(AccentPalette.init(rawValue:)) ?? .amber
        let storedSurface = defaults.string(forKey: surfaceKey).flatMap(SurfaceStyle.init(rawValue:)) ?? .warm
        let storedDate = defaults.string(forKey: dateFormatKey).flatMap(JournalDateFormat.init(rawValue:)) ?? .iso
        let storedBrackets = defaults.object(forKey: linkBracketsKey) as? Bool ?? true
        let storedLinkedRefs = defaults.object(forKey: showLinkedReferencesKey) as? Bool ?? true
        let storedUnlinkedRefs = defaults.object(forKey: showUnlinkedReferencesKey) as? Bool ?? true
        self.accent = storedAccent
        self.surface = storedSurface
        self.dateFormat = storedDate
        self.showLinkBrackets = storedBrackets
        self.taskMarkStyle = defaults.string(forKey: taskMarkStyleKey).flatMap(TaskMarkStyle.init(rawValue:)) ?? .arc
        self.showLinkedReferences = storedLinkedRefs
        self.showUnlinkedReferences = storedUnlinkedRefs
        Theme.currentAccent = storedAccent
        Theme.currentSurface = storedSurface
    }

    public func formatJournalTitle(_ raw: String) -> String {
        dateFormat.format(raw)
    }

    public func resetToDefaults() {
        accent = .amber
        surface = .warm
        dateFormat = .iso
        showLinkBrackets = true
        taskMarkStyle = .arc
        showLinkedReferences = true
        showUnlinkedReferences = true
    }
}

public enum SidebarPeek {
    public enum Zone: Equatable {
        case toggle
        case sidebar
    }

    public static func clickPins(compact: Bool) -> Bool {
        !compact
    }

    public static func accepts(_ zone: Zone, inside: Bool, sidebarVisible: Bool) -> Bool {
        switch zone {
        case .toggle: return true
        case .sidebar: return !inside || sidebarVisible
        }
    }
}
