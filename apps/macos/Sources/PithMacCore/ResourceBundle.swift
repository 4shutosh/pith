import Foundation

public enum ResourceBundle {
    public static let bundleName = "PithMac_PithMacCore.bundle"

    public static var current: Bundle {
        resolve(mainResourceURL: Bundle.main.resourceURL, fallback: { Bundle.module })
    }

    public static func resolve(mainResourceURL: URL?, fallback: () -> Bundle) -> Bundle {
        if let candidate = mainResourceURL?.appendingPathComponent(bundleName),
           let bundle = Bundle(url: candidate) {
            return bundle
        }
        return fallback()
    }
}
