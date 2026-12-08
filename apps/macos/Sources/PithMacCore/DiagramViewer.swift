import AppKit
import WebKit

public struct DiagramZoomScale: Equatable {
    public static let minimum: CGFloat = 0.25
    public static let maximum: CGFloat = 4
    public static let step: CGFloat = 1.25

    public private(set) var value: CGFloat = 1

    public init() {}

    public var percent: Int {
        Int((value * 100).rounded())
    }

    public var canZoomIn: Bool {
        value < Self.maximum
    }

    public var canZoomOut: Bool {
        value > Self.minimum
    }

    public mutating func set(_ scale: CGFloat) {
        guard scale.isFinite else { return }
        value = min(max(scale, Self.minimum), Self.maximum)
    }

    public mutating func zoomIn() {
        set(value * Self.step)
    }

    public mutating func zoomOut() {
        set(value / Self.step)
    }

    public mutating func magnify(by delta: CGFloat) {
        set(value * (1 + delta))
    }

    public mutating func fit(_ natural: CGSize, in viewport: CGSize, padding: CGFloat) {
        guard natural.width > 0, natural.height > 0 else { return }
        set(min((viewport.width - padding * 2) / natural.width, (viewport.height - padding * 2) / natural.height, 1))
    }
}

public final class DiagramWebView: WKWebView {
    public var onMagnify: ((CGFloat) -> Void)?
    public var onSmartMagnify: (() -> Void)?

    public override func magnify(with event: NSEvent) {
        onMagnify?(event.magnification)
    }

    public override func smartMagnify(with event: NSEvent) {
        onSmartMagnify?()
    }
}

@MainActor
public final class DiagramViewer: NSObject, ObservableObject, WKNavigationDelegate {
    public enum Presentation: Equatable {
        case shown(natural: CGSize)
        case failed(String)
    }

    public static let padding: CGFloat = 24

    public let webView: DiagramWebView
    private var isLoaded = false
    private var pageLoaded: CheckedContinuation<Void, Error>?

    public override init() {
        webView = DiagramWebView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        super.init()
        webView.navigationDelegate = self
        webView.setValue(false, forKey: "drawsBackground")
    }

    public func present(_ source: String, appearance: NSAppearance) async -> Presentation {
        let key = MermaidRenderer.key(source, appearance: appearance)
        do {
            try await load()
            let result = try await webView.callAsyncJavaScript(
                "return await presentDiagram(source, dark, palette, font, fontSize)",
                arguments: [
                    "source": key.source,
                    "dark": key.dark,
                    "palette": key.palette.dictionary,
                    "font": Typography.sansFamily,
                    "fontSize": Double(TypeScale.block),
                ],
                contentWorld: .page
            )
            guard let fields = result as? [String: Any] else {
                return .failed("The diagram could not be rendered.")
            }
            guard fields["ok"] as? Bool == true,
                  let width = fields["naturalWidth"] as? Double,
                  let height = fields["naturalHeight"] as? Double,
                  width > 0, height > 0 else {
                return .failed(fields["message"] as? String ?? "The diagram could not be rendered.")
            }
            return .shown(natural: CGSize(width: width, height: height))
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    @discardableResult
    public func apply(_ scale: DiagramZoomScale) async -> CGSize? {
        guard isLoaded,
              let result = try? await webView.callAsyncJavaScript(
                  "return scaleDiagram(scale)", arguments: ["scale": Double(scale.value)], contentWorld: .page
              ),
              let fields = result as? [String: Any],
              let width = fields["width"] as? Double, let height = fields["height"] as? Double else { return nil }
        return CGSize(width: width, height: height)
    }

    private func load() async throws {
        guard !isLoaded else { return }
        guard let page = ResourceBundle.current.url(forResource: "renderer", withExtension: "html", subdirectory: "Mermaid") else {
            throw CocoaError(.fileNoSuchFile)
        }
        try await withCheckedThrowingContinuation { continuation in
            pageLoaded = continuation
            webView.loadFileURL(page, allowingReadAccessTo: page.deletingLastPathComponent().deletingLastPathComponent())
        }
        isLoaded = true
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
