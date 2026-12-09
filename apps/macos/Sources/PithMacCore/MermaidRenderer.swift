import AppKit
import WebKit

@MainActor
public final class MermaidRenderer: NSObject, WKNavigationDelegate {
    public enum Outcome: Equatable {
        case image(NSImage)
        case failure(String)
    }

    public struct Palette: Hashable {
        public let background: String
        public let surface: String
        public let secondary: String
        public let border: String
        public let line: String
        public let text: String
        public let muted: String
        public let accent: String

        var dictionary: [String: String] {
            [
                "background": background,
                "surface": surface,
                "secondary": secondary,
                "border": border,
                "line": line,
                "text": text,
                "muted": muted,
                "accent": accent,
            ]
        }
    }

    public struct Key: Hashable {
        public let source: String
        public let dark: Bool
        public let palette: Palette
    }

    public static let shared = MermaidRenderer()
    public static let didRender = Notification.Name("MermaidRendererDidRender")
    public static let renderedSource = "source"
    public static let maximumWidth: CGFloat = 1600
    public static let maximumHeight: CGFloat = 4000

    public let cacheLimit: Int
    public let idleTimeout: Duration
    public private(set) var isWebViewLoaded = false

    private var outcomes: [Key: Outcome] = [:]
    private var recency: [Key] = []
    private var queued: Set<Key> = []
    private var tail: Task<Void, Never>?
    private var idleTeardown: Task<Void, Never>?
    private var webView: WKWebView?
    private var window: NSWindow?
    private var pageLoaded: CheckedContinuation<Void, Error>?

    public init(cacheLimit: Int = 64, idleTimeout: Duration = .seconds(60)) {
        self.cacheLimit = cacheLimit
        self.idleTimeout = idleTimeout
        super.init()
    }

    public var cachedCount: Int {
        outcomes.count
    }

    public func outcome(for source: String, appearance: NSAppearance) -> Outcome? {
        let key = Self.key(source, appearance: appearance)
        if let outcome = cached(key) {
            return outcome
        }
        guard queued.insert(key).inserted else { return nil }
        Task {
            _ = await serialized { await self.produce(key) }
            self.queued.remove(key)
            NotificationCenter.default.post(name: Self.didRender, object: self, userInfo: [Self.renderedSource: key.source])
        }
        return nil
    }

    public func render(_ source: String, appearance: NSAppearance) async -> Outcome {
        let key = Self.key(source, appearance: appearance)
        return await serialized { await self.produce(key) }
    }

    private func cached(_ key: Key) -> Outcome? {
        guard let outcome = outcomes[key] else { return nil }
        recency.removeAll { $0 == key }
        recency.append(key)
        return outcome
    }

    private func store(_ outcome: Outcome, for key: Key) {
        outcomes[key] = outcome
        recency.removeAll { $0 == key }
        recency.append(key)
        while recency.count > cacheLimit {
            outcomes.removeValue(forKey: recency.removeFirst())
        }
    }

    private func produce(_ key: Key) async -> Outcome {
        if let outcome = cached(key) {
            return outcome
        }
        let outcome = await renderNow(key)
        store(outcome, for: key)
        return outcome
    }

    private func serialized<Value>(_ work: @escaping @MainActor () async -> Value) async -> Value {
        idleTeardown?.cancel()
        let previous = tail
        let task = Task { @MainActor in
            await previous?.value
            return await work()
        }
        tail = Task { @MainActor in
            _ = await task.value
        }
        let value = await task.value
        scheduleTeardown()
        return value
    }

    private func scheduleTeardown() {
        idleTeardown?.cancel()
        let timeout = idleTimeout
        let chain = tail
        idleTeardown = Task { @MainActor [weak self] in
            await chain?.value
            try? await Task.sleep(for: timeout)
            guard !Task.isCancelled else { return }
            self?.tearDown()
        }
    }

    private func tearDown() {
        webView?.navigationDelegate = nil
        window?.contentView = nil
        webView = nil
        window = nil
        isWebViewLoaded = false
    }

    private func renderNow(_ key: Key) async -> Outcome {
        do {
            let view = try await preparedWebView()
            let result = try await view.callAsyncJavaScript(
                "return await renderDiagram(source, dark, palette, font, fontSize, maxWidth, maxHeight)",
                arguments: [
                    "source": key.source,
                    "dark": key.dark,
                    "palette": key.palette.dictionary,
                    "font": Typography.sansFamily,
                    "fontSize": Double(TypeScale.block),
                    "maxWidth": Double(Self.maximumWidth),
                    "maxHeight": Double(Self.maximumHeight),
                ],
                contentWorld: .page
            )
            guard let fields = result as? [String: Any] else {
                return .failure("The diagram could not be rendered.")
            }
            guard fields["ok"] as? Bool == true,
                  let width = fields["width"] as? Double,
                  let height = fields["height"] as? Double,
                  width > 0, height > 0 else {
                return .failure(fields["message"] as? String ?? "The diagram could not be rendered.")
            }
            let size = NSSize(width: min(CGFloat(width), Self.maximumWidth), height: min(CGFloat(height), Self.maximumHeight))
            let configuration = WKSnapshotConfiguration()
            configuration.rect = NSRect(origin: .zero, size: size)
            configuration.afterScreenUpdates = true
            let image = try await view.takeSnapshot(configuration: configuration)
            image.size = size
            return .image(image)
        } catch {
            return .failure(error.localizedDescription)
        }
    }

    static func key(_ source: String, appearance: NSAppearance) -> Key {
        var palette = Palette(
            background: "transparent",
            surface: "#FFFFFF",
            secondary: "#F5F5F5",
            border: "#CCCCCC",
            line: "#888888",
            text: "#111111",
            muted: "#666666",
            accent: "#D97706"
        )
        appearance.performAsCurrentDrawingAppearance {
            palette = Palette(
                background: hex(Theme.nsCodeBg, fallback: "transparent"),
                surface: hex(Theme.nsCanvas, fallback: "#FFFFFF"),
                secondary: hex(Theme.nsElevated, fallback: "#F5F5F5"),
                border: hex(Theme.nsDivider, fallback: "#CCCCCC"),
                line: hex(Theme.nsBullet, fallback: "#888888"),
                text: hex(Theme.nsTextPrimary, fallback: "#111111"),
                muted: hex(Theme.nsTextSecondary, fallback: "#666666"),
                accent: hex(Theme.nsAccent, fallback: "#D97706")
            )
        }
        return Key(source: source, dark: ThemeMode.isDark(appearance), palette: palette)
    }

    private static func hex(_ color: NSColor, fallback: String) -> String {
        guard let rgb = color.usingColorSpace(.sRGB) else { return fallback }
        return String(
            format: "#%02X%02X%02X",
            Int((rgb.redComponent * 255).rounded()),
            Int((rgb.greenComponent * 255).rounded()),
            Int((rgb.blueComponent * 255).rounded())
        )
    }

    private func preparedWebView() async throws -> WKWebView {
        if let webView, isWebViewLoaded {
            return webView
        }
        guard let page = ResourceBundle.current.url(forResource: "renderer", withExtension: "html", subdirectory: "Mermaid") else {
            throw CocoaError(.fileNoSuchFile)
        }
        let view = WKWebView(frame: NSRect(x: 0, y: 0, width: Self.maximumWidth, height: Self.maximumHeight))
        view.navigationDelegate = self
        let host = NSWindow(
            contentRect: NSRect(x: -10_000, y: -10_000, width: Self.maximumWidth, height: Self.maximumHeight),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false,
            screen: NSScreen.main
        )
        host.contentView = view
        webView = view
        window = host
        try await withCheckedThrowingContinuation { continuation in
            pageLoaded = continuation
            view.loadFileURL(page, allowingReadAccessTo: page.deletingLastPathComponent().deletingLastPathComponent())
        }
        isWebViewLoaded = true
        return view
    }

    public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        pageLoaded?.resume()
        pageLoaded = nil
    }

    public func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        pageLoaded?.resume(throwing: error)
        pageLoaded = nil
    }

    public func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        pageLoaded?.resume(throwing: error)
        pageLoaded = nil
    }
}
