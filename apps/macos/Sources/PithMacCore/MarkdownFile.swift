import AppKit
import Combine
import Foundation
import PithCore

public enum MarkdownLinkTarget: Equatable {
    case anchor(String)
    case markdown(path: String, anchor: String?)
    case external(URL)
}

public enum MarkdownLink {
    public static let fileExtensions: Set<String> = ["md", "markdown", "mdown", "mkd", "mkdn"]

    public static func isMarkdown(path: String) -> Bool {
        fileExtensions.contains((path as NSString).pathExtension.lowercased())
    }

    public static func resolve(_ raw: String, from filePath: String) -> MarkdownLinkTarget? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.hasPrefix("#") {
            return anchor(String(trimmed.dropFirst())).map(MarkdownLinkTarget.anchor)
        }
        if let url = URL(string: trimmed), let scheme = url.scheme?.lowercased() {
            guard scheme == "file" else { return .external(url) }
            return local(path: url.path, fragment: url.fragment)
        }
        let pieces = trimmed.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
        let relative = String(pieces[0]).removingPercentEncoding ?? String(pieces[0])
        let fragment = pieces.count > 1 ? String(pieces[1]) : nil
        let expanded = (relative as NSString).expandingTildeInPath
        let base = (filePath as NSString).deletingLastPathComponent
        let joined = expanded.hasPrefix("/") ? expanded : (base as NSString).appendingPathComponent(expanded)
        return local(path: (joined as NSString).standardizingPath, fragment: fragment)
    }

    private static func local(path: String, fragment: String?) -> MarkdownLinkTarget {
        if isMarkdown(path: path) {
            return .markdown(path: path, anchor: fragment.flatMap(anchor))
        }
        return .external(URL(fileURLWithPath: path))
    }

    private static func anchor(_ fragment: String) -> String? {
        let decoded = (fragment.removingPercentEncoding ?? fragment).lowercased()
        return decoded.isEmpty ? nil : decoded
    }
}

public struct FileStamp: Equatable {
    public let modified: Date?
    public let size: UInt64?

    public init(modified: Date?, size: UInt64?) {
        self.modified = modified
        self.size = size
    }

    public init(path: String) {
        let attributes = try? FileManager.default.attributesOfItem(atPath: path)
        modified = attributes?[.modificationDate] as? Date
        size = (attributes?[.size] as? NSNumber)?.uint64Value
    }

    public static func read(_ path: String) async -> FileStamp {
        await Task.detached(priority: .utility) { FileStamp(path: path) }.value
    }
}

public struct FileInbox {
    public private(set) var waiting: [String] = []

    public init() {}

    public mutating func receive(_ paths: [String]) {
        waiting.append(contentsOf: paths)
    }

    public mutating func take() -> [String] {
        let taken = waiting
        waiting = []
        return taken
    }

    public mutating func restore(_ paths: [String]) {
        waiting.insert(contentsOf: paths, at: 0)
    }
}

public enum MarkdownOutline {
    public static let minimumPaneWidth: CGFloat = 860

    public static func showsMinimap(paneWidth: CGFloat, headingCount: Int) -> Bool {
        headingCount > 0 && paneWidth >= minimumPaneWidth
    }

    public static func indentLevel(for level: UInt8, minimumLevel: UInt8) -> Int {
        min(max(Int(level) - Int(minimumLevel), 0), 3)
    }

    public static func tickWidth(indent: Int, isActive: Bool) -> CGFloat {
        if isActive { return 14 }
        return indent == 0 ? 10 : 6
    }

    public static let tickRows = OutlineRowMetrics(topRow: 11, subRow: 9, topGap: 7, subGap: 1)
    public static let railRows = OutlineRowMetrics(topRow: 23, subRow: 20, topGap: 10, subGap: 2)
    public static let minimumTickScale: CGFloat = 0.4

    public static func fit(indents: [Int], active: Int, height: CGFloat, rows: OutlineRowMetrics, minimumScale: CGFloat) -> OutlineFit {
        guard !indents.isEmpty else { return OutlineFit(indices: [], scale: 1) }
        let active = min(max(active, 0), indents.count - 1)
        let deepest = indents.max() ?? 0
        let candidates = [Array(indents.indices)] + stride(from: deepest - 1, through: 0, by: -1).map {
            visible(indents: indents, active: active, depth: $0)
        }
        for indices in candidates {
            let natural = rows.height(of: indices.map { indents[$0] })
            if natural * minimumScale <= height {
                return OutlineFit(indices: indices, scale: min(1, height / natural))
            }
        }
        let window = window(indices: candidates.last ?? [], indents: indents, active: active, height: height, rows: rows, minimumScale: minimumScale)
        let natural = rows.height(of: window.map { indents[$0] })
        return OutlineFit(indices: window, scale: natural > 0 ? min(1, max(minimumScale, height / natural)) : 1)
    }

    private static func visible(indents: [Int], active: Int, depth: Int) -> [Int] {
        let anchor = (0...active).last { indents[$0] <= depth } ?? active
        let sectionEnd = indents.indices.dropFirst(anchor + 1).first { indents[$0] <= indents[anchor] } ?? indents.count
        var path: Set<Int> = [active]
        var ceiling = indents[active]
        for index in stride(from: active - 1, through: 0, by: -1) where indents[index] < ceiling {
            path.insert(index)
            ceiling = indents[index]
        }
        return indents.indices.filter { index in
            indents[index] <= depth
                || path.contains(index)
                || (index > anchor && index < sectionEnd && indents[index] <= depth + 1)
        }
    }

    private static func window(indices: [Int], indents: [Int], active: Int, height: CGFloat, rows: OutlineRowMetrics, minimumScale: CGFloat) -> [Int] {
        guard let center = indices.lastIndex(where: { $0 <= active }) else { return [] }
        var lower = center
        var upper = center
        func fits(_ from: Int, _ to: Int) -> Bool {
            rows.height(of: indices[from...to].map { indents[$0] }) * minimumScale <= height
        }
        var grew = true
        while grew {
            grew = false
            if upper + 1 < indices.count, fits(lower, upper + 1) {
                upper += 1
                grew = true
            }
            if lower > 0, fits(lower - 1, upper) {
                lower -= 1
                grew = true
            }
        }
        return Array(indices[lower...upper])
    }

    public static func activeIndex(offsets: [CGFloat], scrollTop: CGFloat, threshold: CGFloat = 96) -> Int {
        guard !offsets.isEmpty else { return 0 }
        var current = 0
        for (index, y) in offsets.enumerated() {
            if y <= scrollTop + threshold {
                current = index
            } else {
                break
            }
        }
        return current
    }
}

public struct OutlineRowMetrics: Equatable {
    public let topRow: CGFloat
    public let subRow: CGFloat
    public let topGap: CGFloat
    public let subGap: CGFloat

    public init(topRow: CGFloat, subRow: CGFloat, topGap: CGFloat, subGap: CGFloat) {
        self.topRow = topRow
        self.subRow = subRow
        self.topGap = topGap
        self.subGap = subGap
    }

    public func row(indent: Int) -> CGFloat {
        indent == 0 ? topRow : subRow
    }

    public func gap(indent: Int, isFirst: Bool) -> CGFloat {
        if isFirst { return 0 }
        return indent == 0 ? topGap : subGap
    }

    public func height(of indents: [Int]) -> CGFloat {
        indents.enumerated().reduce(0) { total, entry in
            total + row(indent: entry.element) + gap(indent: entry.element, isFirst: entry.offset == 0)
        }
    }
}

public struct OutlineFit: Equatable {
    public let indices: [Int]
    public let scale: CGFloat

    public init(indices: [Int], scale: CGFloat) {
        self.indices = indices
        self.scale = scale
    }
}

public struct AnchorRequest: Equatable {
    public let offset: UInt32
    public let seq: UInt64
}

@MainActor
public final class MarkdownFileModel: ObservableObject {
    @Published public private(set) var path: String?
    @Published public private(set) var file: FfiMarkdownFile?
    @Published public private(set) var failure: String?
    @Published public private(set) var revision: UInt64 = 0
    @Published public private(set) var anchorRequest: AnchorRequest?
    @Published public var zoomedDiagram: String?
    @Published public var isOutlineOpen = false
    @Published public var activeHeadingIndex: Int = 0
    public let interactionBegan = PassthroughSubject<Void, Never>()

    public var onLoaded: (() -> Void)?

    private let worker: GraphWorker
    private var stamp: FileStamp?
    private var pendingAnchor: String?
    private var generation: UInt64 = 0
    private var loading: Task<Void, Never>?
    private var checking: Task<Void, Never>?

    public init(worker: GraphWorker) {
        self.worker = worker
    }

    public var name: String {
        path.map { ($0 as NSString).lastPathComponent } ?? ""
    }

    public var folder: String {
        path.map { (($0 as NSString).deletingLastPathComponent as NSString).abbreviatingWithTildeInPath } ?? ""
    }

    public var displayPath: String {
        path.map { ($0 as NSString).abbreviatingWithTildeInPath } ?? ""
    }

    @discardableResult
    public func open(path: String, anchor: String? = nil) -> Task<Void, Never> {
        let standardized = (path as NSString).standardizingPath
        if self.path != standardized {
            self.path = standardized
            file = nil
            failure = nil
            zoomedDiagram = nil
            isOutlineOpen = false
            activeHeadingIndex = 0
        }
        pendingAnchor = anchor
        return load()
    }

    public func close() {
        generation &+= 1
        path = nil
        file = nil
        failure = nil
        stamp = nil
        pendingAnchor = nil
        zoomedDiagram = nil
        isOutlineOpen = false
        activeHeadingIndex = 0
    }

    @discardableResult
    public func refreshIfChanged() -> Task<Void, Never>? {
        guard let path else { return nil }
        if let checking { return checking }
        let known = stamp
        let ticket = generation
        let task = Task { [weak self] in
            let current = await FileStamp.read(path)
            guard let self else { return }
            self.checking = nil
            guard self.generation == ticket, current != known else { return }
            await self.load().value
        }
        checking = task
        return task
    }

    public func scroll(toAnchor anchor: String) {
        guard let index = file?.headings.firstIndex(where: { $0.slug == anchor }),
              let heading = file?.headings[index] else { return }
        if activeHeadingIndex != index {
            activeHeadingIndex = index
        }
        anchorRequest = AnchorRequest(offset: heading.offset, seq: (anchorRequest?.seq ?? 0) &+ 1)
    }

    public func updateActiveHeading(_ index: Int) {
        guard let count = file?.headings.count, count > 0 else { return }
        let clamped = min(max(index, 0), count - 1)
        if activeHeadingIndex != clamped {
            activeHeadingIndex = clamped
        }
    }

    public func settled() async {
        await checking?.value
        await loading?.value
    }

    private func load() -> Task<Void, Never> {
        guard let path else { return Task {} }
        generation &+= 1
        let ticket = generation
        let worker = self.worker
        let task = Task { [weak self] in
            let read = await FileStamp.read(path)
            let result = await Result { try await worker.run { try $0.readMarkdownFile(path: path) } }
            guard let self, self.generation == ticket else { return }
            self.stamp = read
            switch result {
            case let .success(loaded):
                if self.file != loaded {
                    self.file = loaded
                    self.revision &+= 1
                }
                self.failure = nil
                if let anchor = self.pendingAnchor {
                    self.pendingAnchor = nil
                    self.scroll(toAnchor: anchor)
                }
                self.onLoaded?()
            case let .failure(error):
                self.file = nil
                self.revision &+= 1
                if case let FfiError.Core(_, message) = error {
                    self.failure = message
                } else {
                    self.failure = error.localizedDescription
                }
            }
        }
        loading = task
        return task
    }
}

private extension Result where Failure == Error {
    init(_ body: () async throws -> Success) async {
        do {
            self = .success(try await body())
        } catch {
            self = .failure(error)
        }
    }
}
