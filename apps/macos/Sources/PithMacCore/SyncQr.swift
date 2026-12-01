import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation

public enum SyncQr {
    private static let context = CIContext()

    public static func transferPayload(serverUrl: String, graphId: String, key: String) -> String {
        var components = URLComponents()
        components.scheme = "pith-sync"
        components.host = "join"
        components.queryItems = [
            URLQueryItem(name: "server", value: serverUrl),
            URLQueryItem(name: "graph", value: graphId),
            URLQueryItem(name: "key", value: key),
        ]
        return components.string ?? key
    }

    public static func image(for payload: String, size: CGFloat = 180) -> NSImage? {
        guard let data = payload.data(using: .utf8) else { return nil }
        let generator = CIFilter.qrCodeGenerator()
        generator.setValue(data, forKey: "inputMessage")
        generator.correctionLevel = "M"
        guard let raw = generator.outputImage else { return nil }

        let scale = max(1, floor(size * 2 / max(raw.extent.width, 1)))
        let scaled = raw.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        guard let cgImage = context.createCGImage(scaled, from: scaled.extent) else {
            return nil
        }
        return NSImage(cgImage: cgImage, size: NSSize(width: size, height: size))
    }
}
