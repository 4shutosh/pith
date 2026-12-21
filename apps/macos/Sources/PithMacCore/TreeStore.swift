import Foundation

public struct TreeEntry: Identifiable, Codable, Equatable, Hashable {
    public let id: UUID
    public var name: String
    public let path: String

    public init(id: UUID = UUID(), name: String, path: String) {
        self.id = id
        self.name = name
        self.path = TreeStore.normalizePath(path)
    }
}

private struct TreeStorePayload: Codable {
    var trees: [TreeEntry]
    var activeTreeId: UUID
}

@MainActor
public final class TreeStore: ObservableObject {
    public static let shared = TreeStore(defaults: AppDefaults.store)

    @Published public private(set) var trees: [TreeEntry] = []
    @Published public private(set) var activeTreeId: UUID

    private let defaults: UserDefaults
    private let storageKey: String
    private let defaultPath: String

    public init(
        defaults: UserDefaults = .standard,
        storageKey: String = "pith.trees.v1",
        defaultPath: String = TreeStore.defaultDatabasePath
    ) {
        self.defaults = defaults
        self.storageKey = storageKey
        self.defaultPath = TreeStore.normalizePath(defaultPath)
        let fallback = TreeEntry(name: "My notes", path: self.defaultPath)
        self.trees = [fallback]
        self.activeTreeId = fallback.id
        load()
    }

    nonisolated public static var defaultDatabasePath: String {
        normalizePath((NSHomeDirectory() as NSString).appendingPathComponent(".pith/pith.db"))
    }

    nonisolated public static var defaultTreesDirectory: String {
        normalizePath((NSHomeDirectory() as NSString).appendingPathComponent(".pith/trees"))
    }

    nonisolated public static func normalizePath(_ path: String) -> String {
        let expanded = (path as NSString).expandingTildeInPath
        return URL(fileURLWithPath: expanded).standardizedFileURL.path
    }

    nonisolated public static func displayPath(_ path: String, homeDirectory: String = NSHomeDirectory()) -> String {
        let normalized = normalizePath(path)
        let normalizedHome = normalizePath(homeDirectory)
        if normalized == normalizedHome {
            return "~"
        }
        let prefix = normalizedHome.hasSuffix("/") ? normalizedHome : normalizedHome + "/"
        if normalized.hasPrefix(prefix) {
            return "~/" + normalized.dropFirst(prefix.count)
        }
        return normalized
    }

    nonisolated public static func defaultName(forPath path: String) -> String {
        let raw = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Untitled Tree" : trimmed
    }

    nonisolated public static func slug(forName name: String) -> String {
        let lowered = name.lowercased()
        var result = ""
        var previousWasDash = false
        for scalar in lowered.unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) {
                result.unicodeScalars.append(scalar)
                previousWasDash = false
            } else if !previousWasDash && !result.isEmpty {
                result.append("-")
                previousWasDash = true
            }
        }
        while result.hasSuffix("-") {
            result.removeLast()
        }
        return result.isEmpty ? "tree" : result
    }

    nonisolated public static func suggestedPath(
        forName name: String,
        in directory: String = defaultTreesDirectory,
        existingPaths: Set<String> = [],
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) -> String {
        let baseDir = normalizePath(directory)
        let baseSlug = slug(forName: name)
        let normalizedExisting = Set(existingPaths.map(normalizePath))
        var candidate = normalizePath((baseDir as NSString).appendingPathComponent("\(baseSlug).db"))
        if !normalizedExisting.contains(candidate) && !fileExists(candidate) {
            return candidate
        }
        var suffix = 2
        while true {
            candidate = normalizePath((baseDir as NSString).appendingPathComponent("\(baseSlug)-\(suffix).db"))
            if !normalizedExisting.contains(candidate) && !fileExists(candidate) {
                return candidate
            }
            suffix += 1
        }
    }

    public var activeTree: TreeEntry {
        trees.first(where: { $0.id == activeTreeId }) ?? trees[0]
    }

    public func tree(forPath path: String) -> TreeEntry? {
        let normalized = Self.normalizePath(path)
        return trees.first(where: { $0.path == normalized })
    }

    public func canRemove(_ id: UUID) -> Bool {
        trees.count > 1 && trees.contains(where: { $0.id == id })
    }

    @discardableResult
    public func select(_ id: UUID) -> TreeEntry? {
        guard let entry = trees.first(where: { $0.id == id }) else { return nil }
        if activeTreeId != id {
            activeTreeId = id
            save()
        }
        return entry
    }

    @discardableResult
    public func add(name: String? = nil, path: String, activate: Bool = true) -> TreeEntry {
        let normalized = Self.normalizePath(path)
        if let existing = trees.first(where: { $0.path == normalized }) {
            if activate && activeTreeId != existing.id {
                activeTreeId = existing.id
                save()
            }
            return existing
        }
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let resolvedName = trimmed.isEmpty ? Self.defaultName(forPath: normalized) : trimmed
        let entry = TreeEntry(name: resolvedName, path: normalized)
        trees.append(entry)
        if activate {
            activeTreeId = entry.id
        }
        save()
        return entry
    }

    public func rename(_ id: UUID, to newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let idx = trees.firstIndex(where: { $0.id == id }) else { return }
        guard trees[idx].name != trimmed else { return }
        trees[idx].name = trimmed
        save()
    }

    @discardableResult
    public func remove(_ id: UUID) -> TreeEntry? {
        guard trees.count > 1, let idx = trees.firstIndex(where: { $0.id == id }) else { return nil }
        let removed = trees.remove(at: idx)
        if activeTreeId == id {
            activeTreeId = trees[0].id
        }
        save()
        return removed
    }

    private func load() {
        guard let data = defaults.data(forKey: storageKey),
              let payload = try? JSONDecoder().decode(TreeStorePayload.self, from: data),
              !payload.trees.isEmpty else {
            return
        }
        var seen = Set<String>()
        var deduplicated: [TreeEntry] = []
        for entry in payload.trees {
            let normalized = Self.normalizePath(entry.path)
            if seen.insert(normalized).inserted {
                deduplicated.append(TreeEntry(id: entry.id, name: entry.name, path: normalized))
            }
        }
        guard !deduplicated.isEmpty else { return }
        trees = deduplicated
        if deduplicated.contains(where: { $0.id == payload.activeTreeId }) {
            activeTreeId = payload.activeTreeId
        } else {
            activeTreeId = deduplicated[0].id
        }
    }

    private func save() {
        let payload = TreeStorePayload(trees: trees, activeTreeId: activeTreeId)
        if let data = try? JSONEncoder().encode(payload) {
            defaults.set(data, forKey: storageKey)
        }
    }
}
