import Foundation
import PithCore

@MainActor
public final class SyncSetupFlow: ObservableObject {
    public enum Step: Equatable {
        case start
        case invite
        case manual
        case server
        case key
    }

    public enum KeyHint: Equatable {
        case empty(total: Int)
        case counting(Int, total: Int)
        case valid
        case invalid
    }

    @Published public private(set) var step: Step = .start
    @Published public var inviteText = ""
    @Published public var server = ""
    @Published public var password = ""
    @Published public var graphId = ""
    @Published public private(set) var key = ""
    @Published public private(set) var generatedKey = ""
    @Published public var hasSavedKey = false
    private var manualReturnsTo: Step = .start

    public init() {}

    public var invite: FfiSyncInvite? {
        syncReadInvite(raw: inviteText)
    }

    public var hasPassword: Bool {
        !password.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public var inviteCarriesPassword: Bool {
        invite?.token != nil
    }

    public var invitePassword: String {
        let typed = password.trimmingCharacters(in: .whitespacesAndNewlines)
        return typed.isEmpty ? (invite?.token ?? "") : typed
    }

    public var canJoinWithInvite: Bool {
        invite != nil && !invitePassword.isEmpty
    }

    public var canJoinManually: Bool {
        !normalizedServer.isEmpty && hasPassword && UUID(uuidString: graphId.trimmingCharacters(in: .whitespacesAndNewlines)) != nil && keyHint == .valid
    }

    public var canContinueSetup: Bool {
        !normalizedServer.isEmpty && hasPassword
    }

    public var canTurnOn: Bool {
        hasSavedKey && !generatedKey.isEmpty && canContinueSetup
    }

    public var normalizedServer: String {
        syncNormalizeServerUrl(field: server)
    }

    public var keyHint: KeyHint {
        let total = Int(syncRecoveryKeyLength())
        if key.isEmpty { return .empty(total: total) }
        if key.count < total { return .counting(key.count, total: total) }
        return syncValidateKey(raw: key) ? .valid : .invalid
    }

    public func enterKey(_ raw: String) {
        key = syncCleanRecoveryKey(raw: raw)
    }

    public func startJoin(clipboard: String?) {
        resetFields()
        if let clipboard, syncReadInvite(raw: clipboard) != nil {
            inviteText = clipboard.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        step = .invite
    }

    public func startManualJoin() {
        manualReturnsTo = step == .invite ? .invite : .start
        if let invite {
            server = syncServerLabel(serverUrl: invite.serverUrl)
            graphId = invite.graphId
            key = invite.key
        }
        step = .manual
    }

    public func startSetup() {
        resetFields()
        step = .server
    }

    public func continueSetup() {
        guard canContinueSetup else { return }
        if generatedKey.isEmpty {
            generatedKey = syncGenerateKey()
        }
        hasSavedKey = false
        step = .key
    }

    public func back() {
        switch step {
        case .start: break
        case .invite, .server: step = .start
        case .manual: step = manualReturnsTo
        case .key: step = .server
        }
    }

    public func reset() {
        resetFields()
        step = .start
    }

    private func resetFields() {
        inviteText = ""
        server = ""
        password = ""
        graphId = ""
        key = ""
        generatedKey = ""
        hasSavedKey = false
    }
}
