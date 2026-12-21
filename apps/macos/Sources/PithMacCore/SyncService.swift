import Foundation
import Network
import PithCore

public enum SyncPhase: Equatable, Sendable {
    case disabled
    case synced
    case syncing
    case pending(Int)
    case offline(String)
    case needsUpdate(UInt32)
    case diverged(seq: Int64, remoteDevice: String)
    case refused(String)

    public var sidebarLabel: String {
        switch self {
        case .disabled: return "Sync off"
        case .synced: return "Synced"
        case .syncing: return "Syncing…"
        case let .pending(count): return "\(count) pending"
        case .offline: return "Offline"
        case .needsUpdate: return "Update needed"
        case .diverged: return "Sync diverged"
        case .refused: return "Sync issue"
        }
    }

    public var isWarning: Bool {
        switch self {
        case .needsUpdate, .diverged, .refused: return true
        default: return false
        }
    }
}

@MainActor
public final class SyncStateModel: ObservableObject {
    @Published public private(set) var phase: SyncPhase = .disabled
    @Published public private(set) var status: FfiSyncStatus?
    @Published public private(set) var conflicts: [FfiSyncConflict] = []
    @Published public private(set) var credentials: SyncCredentials?
    @Published public private(set) var isWorking: Bool = false
    @Published public var errorMessage: String?
    public let setup = SyncSetupFlow()

    private let background: GraphWorker
    private let credentialStore: SyncCredentialStore
    private let accountKey: String
    private let onRemoteApplied: @MainActor () -> Void
    private let onJoinedReload: @MainActor () -> Void

    private var isSyncing: Bool = false
    private var needsFollowUpSync: Bool = false
    private var idleDebounceTask: Task<Void, Never>?
    private var longPollTask: Task<Void, Never>?
    private var pathMonitor: NWPathMonitor?
    private let monitorQueue = DispatchQueue(label: "app.pith.sync-network", qos: .utility)
    private var wasOfflinePath: Bool = false
    private var running: Bool = false

    public var idleDebounceNanoseconds: UInt64 = 1_500_000_000

    public init(
        background: GraphWorker,
        credentialStore: SyncCredentialStore,
        accountKey: String,
        onRemoteApplied: @escaping @MainActor () -> Void,
        onJoinedReload: @escaping @MainActor () -> Void,
        autoStart: Bool = false
    ) {
        self.background = background
        self.credentialStore = credentialStore
        self.accountKey = accountKey
        self.onRemoteApplied = onRemoteApplied
        self.onJoinedReload = onJoinedReload
        self.credentials = credentialStore.load(for: accountKey)

        if autoStart && self.credentials != nil {
            start()
        } else {
            Task { [weak self] in
                await self?.refreshStatus()
            }
        }
    }

    deinit {
        idleDebounceTask?.cancel()
        longPollTask?.cancel()
        pathMonitor?.cancel()
    }

    public func start() {
        guard !running, credentials != nil else { return }
        running = true
        startPathMonitor()
        startLongPoll()
        Task { [weak self] in
            await self?.syncNow()
        }
    }

    public func stop() {
        running = false
        idleDebounceTask?.cancel()
        idleDebounceTask = nil
        longPollTask?.cancel()
        longPollTask = nil
        pathMonitor?.cancel()
        pathMonitor = nil
    }

    public func noteLocalWrite() {
        guard credentials != nil else { return }
        if case .synced = phase {
            phase = .pending(max(1, Int(status?.pendingCount ?? 0) + 1))
        }
        guard running else { return }
        idleDebounceTask?.cancel()
        let delay = idleDebounceNanoseconds
        idleDebounceTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: delay)
            guard !Task.isCancelled else { return }
            await self?.syncNow()
        }
    }

    public func refreshStatus() async {
        do {
            let fetchedStatus = try await background.run { try $0.syncStatus() }
            let fetchedConflicts = try await background.run { try $0.syncConflicts() }
            self.status = fetchedStatus
            self.conflicts = fetchedConflicts
            if !fetchedStatus.enabled || credentials == nil {
                phase = .disabled
            } else if case .disabled = phase {
                phase = fetchedStatus.pendingCount > 0 ? .pending(Int(fetchedStatus.pendingCount)) : .synced
            } else if case .synced = phase, fetchedStatus.pendingCount > 0 {
                phase = .pending(Int(fetchedStatus.pendingCount))
            }
        } catch {
            self.errorMessage = error.localizedDescription
        }
    }

    public func setupSync(serverUrl: String, token: String, key: String? = nil, startLoop: Bool = true) async throws {
        let trimmedUrl = serverUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedKey: String
        if let key, !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            resolvedKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            resolvedKey = syncGenerateKey()
        }
        guard syncValidateKey(raw: resolvedKey) else {
            let err = NSError(domain: "app.pith.sync", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid sync key"])
            errorMessage = err.localizedDescription
            throw err
        }

        isWorking = true
        errorMessage = nil
        defer { isWorking = false }

        do {
            let newStatus = try await background.run { graph in
                try graph.syncInit(serverUrl: trimmedUrl, token: trimmedToken, keyBase32: resolvedKey, graphId: nil)
            }
            guard let graphId = newStatus.graphId else {
                throw NSError(domain: "app.pith.sync", code: 2, userInfo: [NSLocalizedDescriptionKey: "Sync init did not return a graph id"])
            }
            let creds = SyncCredentials(serverUrl: trimmedUrl, token: trimmedToken, key: resolvedKey, graphId: graphId)
            try credentialStore.save(creds, for: accountKey)
            self.credentials = creds
            self.status = newStatus
            self.conflicts = try await background.run { try $0.syncConflicts() }
            self.phase = newStatus.pendingCount > 0 ? .pending(Int(newStatus.pendingCount)) : .synced
            if startLoop {
                start()
            }
        } catch {
            errorMessage = describe(error)
            throw error
        }
    }

    public func joinSync(serverUrl: String, token: String, key: String, graphId: String, startLoop: Bool = true) async throws {
        let trimmedUrl = serverUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedGraph = graphId.trimmingCharacters(in: .whitespacesAndNewlines)

        guard syncValidateKey(raw: trimmedKey) else {
            let err = NSError(domain: "app.pith.sync", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid sync key"])
            errorMessage = err.localizedDescription
            throw err
        }

        isWorking = true
        errorMessage = nil
        defer { isWorking = false }

        do {
            let newStatus = try await background.run { graph in
                try graph.syncJoin(serverUrl: trimmedUrl, token: trimmedToken, keyBase32: trimmedKey, graphId: trimmedGraph)
            }
            let creds = SyncCredentials(serverUrl: trimmedUrl, token: trimmedToken, key: trimmedKey, graphId: trimmedGraph)
            try credentialStore.save(creds, for: accountKey)
            self.credentials = creds
            self.status = newStatus
            self.conflicts = try await background.run { try $0.syncConflicts() }
            self.phase = .synced
            onJoinedReload()
            if startLoop {
                start()
            }
        } catch {
            errorMessage = describe(error)
            throw error
        }
    }

    public func disconnectSync() {
        stop()
        credentialStore.delete(for: accountKey)
        credentials = nil
        phase = .disabled
        errorMessage = nil
    }

    public func syncNow() async {
        guard let creds = credentials else {
            phase = .disabled
            return
        }
        if isSyncing {
            needsFollowUpSync = true
            return
        }
        isSyncing = true
        let previousPhase = phase
        if !previousPhase.isWarning {
            phase = .syncing
        }

        defer {
            isSyncing = false
        }

        repeat {
            needsFollowUpSync = false
            do {
                let outcome = try await background.run { graph in
                    try graph.syncCycle(serverUrl: creds.serverUrl, token: creds.token, keyBase32: creds.key)
                }
                let updatedStatus = try await background.run { try $0.syncStatus() }
                let updatedConflicts = try await background.run { try $0.syncConflicts() }
                self.status = updatedStatus
                self.conflicts = updatedConflicts
                applyOutcome(outcome, status: updatedStatus)
                if case let .synced(pulled, _, rebaseCount, _) = outcome, pulled > 0 || rebaseCount > 0 {
                    onRemoteApplied()
                }
            } catch {
                let message = describe(error)
                errorMessage = message
                phase = .offline(message)
            }
        } while needsFollowUpSync && credentials != nil
    }

    private func applyOutcome(_ outcome: FfiSyncOutcome, status: FfiSyncStatus) {
        switch outcome {
        case .synced:
            errorMessage = nil
            phase = status.pendingCount > 0 ? .pending(Int(status.pendingCount)) : .synced
        case let .diverged(seq, remoteDevice):
            errorMessage = "Graph state diverged from device \(remoteDevice) at seq \(seq)."
            phase = .diverged(seq: seq, remoteDevice: remoteDevice)
        case .unauthorized:
            errorMessage = "Sync server rejected the access token (401)."
            phase = .refused("Unauthorized")
        case .forbidden:
            errorMessage = "Access to this graph was denied by the server (403)."
            phase = .refused("Forbidden")
        case .logPruned:
            errorMessage = "Server log was pruned past this device's position (410)."
            phase = .refused("Log pruned")
        case .tooLarge:
            errorMessage = "Batch exceeded server body limit (413)."
            phase = .refused("Too large")
        case .quotaExceeded:
            errorMessage = "Server storage quota exceeded (507)."
            phase = .refused("Quota exceeded")
        case let .refused(code):
            errorMessage = "Server refused sync request (\(code))."
            phase = .refused("Refused (\(code))")
        case let .formatTooNew(version):
            errorMessage = "Remote data uses sync format v\(version); update Pith to sync."
            phase = .needsUpdate(version)
        case .logTampered:
            errorMessage = "Server log failed integrity verification."
            phase = .refused("Log integrity failed")
        case .backedOff:
            phase = status.pendingCount > 0 ? .pending(Int(status.pendingCount)) : .offline("Retrying soon")
        case let .offline(message):
            phase = .offline(message)
        }
    }

    private func startPathMonitor() {
        pathMonitor?.cancel()
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            Task { @MainActor [weak self] in
                guard let self, self.running else { return }
                let isSatisfied = path.status == .satisfied
                if isSatisfied && self.wasOfflinePath {
                    self.wasOfflinePath = false
                    await self.syncNow()
                } else if !isSatisfied {
                    self.wasOfflinePath = true
                    if self.credentials != nil && !self.phase.isWarning {
                        self.phase = .offline("No network connection")
                    }
                }
            }
        }
        monitor.start(queue: monitorQueue)
        pathMonitor = monitor
    }

    private func startLongPoll() {
        longPollTask?.cancel()
        longPollTask = Task { [weak self] in
            var backoffSecs: UInt64 = 2
            while !Task.isCancelled {
                guard let self, self.running, let creds = self.credentials else { break }
                let afterSeq = self.status?.pulledSeq ?? 0
                let result: Result<Bool, Error> = await Task.detached(priority: .utility) {
                    Result {
                        try syncLongPoll(
                            serverUrl: creds.serverUrl,
                            token: creds.token,
                            graphId: creds.graphId,
                            afterSeq: afterSeq,
                            waitSecs: 25
                        )
                    }
                }.value
                guard !Task.isCancelled, self.running else { break }
                switch result {
                case let .success(hasNew):
                    backoffSecs = 2
                    if hasNew {
                        await self.syncNow()
                    }
                case .failure:
                    try? await Task.sleep(nanoseconds: backoffSecs * 1_000_000_000)
                    backoffSecs = min(60, backoffSecs * 2)
                }
            }
        }
    }

    private func describe(_ error: Error) -> String {
        if case let FfiError.Core(_, message) = error {
            return message
        }
        return error.localizedDescription
    }
}
