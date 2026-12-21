import AppKit
import PithCore
import PithMacCore
import SwiftUI
import UniformTypeIdentifiers

struct SyncSettingsCard: View {
    @ObservedObject var sync: SyncStateModel
    @ObservedObject var flow: SyncSetupFlow
    let isNarrow: Bool

    @State private var copied: String?
    @State private var isKeyShown = false
    @State private var isTurnOffAsked = false
    @State private var isInviteShown = false

    var body: some View {
        Card(title: "Sync", contentPadding: 16) {
            VStack(alignment: .leading, spacing: 14) {
                if let credentials = sync.credentials {
                    onBody(credentials)
                } else {
                    offBody
                }
            }
            .animation(Motion.morph, value: flow.step)
        }
    }

    @ViewBuilder
    private var offBody: some View {
        switch flow.step {
        case .start: startStep
        case .invite: inviteStep
        case .manual: manualStep
        case .server: serverStep
        case .key: keyStep
        }
    }

    private var startStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Encrypted on this Mac. Your server can't read it.")
                .font(Typography.ui(TypeScale.meta))
                .foregroundColor(Theme.textTertiary)
            HStack(spacing: 8) {
                PrimaryButton(title: "Join with invite") {
                    sync.errorMessage = nil
                    flow.startJoin(clipboard: NSPasteboard.general.string(forType: .string))
                }
                SecondaryButton(title: "Set up sync") {
                    sync.errorMessage = nil
                    flow.startSetup()
                }
                QuietButton(title: "Enter manually") {
                    sync.errorMessage = nil
                    flow.reset()
                    flow.startManualJoin()
                }
            }
        }
    }

    private var inviteStep: some View {
        VStack(alignment: .leading, spacing: 12) {
            field("Invite link", placeholder: "pith-sync://join?…", text: $flow.inviteText, mono: true) {
                QuietButton(title: "Paste") {
                    flow.inviteText = NSPasteboard.general.string(forType: .string)?
                        .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                }
            }
            if let invite = flow.invite {
                VStack(alignment: .leading, spacing: 6) {
                    found("Server", syncServerLabel(serverUrl: invite.serverUrl))
                    found("Recovery key", "Received")
                    if flow.inviteCarriesPassword {
                        found("Server password", "Received")
                    }
                }
            } else if !flow.inviteText.isEmpty {
                note("That's not a Pith invite link.", color: Theme.danger)
            }
            if !flow.inviteCarriesPassword {
                secureField("Server password", text: $flow.password)
                note("Not included in this invite.")
            }
            errorText
            footer {
                QuietButton(title: "Enter manually") { flow.startManualJoin() }
                PrimaryButton(title: sync.isWorking ? "Joining…" : "Join") { joinWithInvite() }
                    .disabled(!flow.canJoinWithInvite || sync.isWorking)
            }
        }
    }

    private var manualStep: some View {
        VStack(alignment: .leading, spacing: 12) {
            field("Server", placeholder: "sync.example.com", text: $flow.server)
            secureField("Server password", text: $flow.password)
            field("Graph ID", placeholder: "From the first device", text: $flow.graphId, mono: true)
            field(
                "Recovery key",
                placeholder: "52 characters",
                text: Binding(get: { flow.key }, set: { flow.enterKey($0) }),
                mono: true
            ) {
                QuietButton(title: "Paste") {
                    flow.enterKey(NSPasteboard.general.string(forType: .string) ?? "")
                }
            }
            keyHint
            errorText
            footer {
                PrimaryButton(title: sync.isWorking ? "Joining…" : "Join") { joinManually() }
                    .disabled(!flow.canJoinManually || sync.isWorking)
            }
        }
    }

    private var serverStep: some View {
        VStack(alignment: .leading, spacing: 12) {
            stepLabel(1)
            field("Server", placeholder: "sync.example.com", text: $flow.server)
            secureField("Server password", text: $flow.password)
            footer {
                PrimaryButton(title: "Next") { flow.continueSetup() }
                    .disabled(!flow.canContinueSetup)
            }
        }
    }

    private var keyStep: some View {
        VStack(alignment: .leading, spacing: 12) {
            stepLabel(2)
            Text("Your recovery key. You'll need it to add devices. It can't be reset.")
                .font(Typography.ui(TypeScale.meta))
                .foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            keyBlock(flow.generatedKey)
            HStack(spacing: 8) {
                SecondaryButton(title: copied == "setup" ? "Copied" : "Copy") {
                    copy(syncRecoveryKeyLines(raw: flow.generatedKey), tag: "setup")
                }
                SecondaryButton(title: "Save to File…") {
                    RecoveryKeyFile.save(syncRecoveryKeyLines(raw: flow.generatedKey))
                }
            }
            Toggle("I've saved my key", isOn: $flow.hasSavedKey)
                .toggleStyle(.checkbox)
                .font(Typography.ui(TypeScale.ui))
                .foregroundColor(Theme.textPrimary)
            errorText
            footer {
                PrimaryButton(title: sync.isWorking ? "Turning on…" : "Turn on sync") { turnOn() }
                    .disabled(!flow.canTurnOn || sync.isWorking)
            }
        }
    }

    @ViewBuilder
    private func onBody(_ credentials: SyncCredentials) -> some View {
        SettingRow(stacked: isNarrow) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    SyncIcon()
                        .foregroundColor(sync.phase.isWarning ? Theme.danger : Theme.textSecondary)
                    Text(sync.phase.sidebarLabel)
                        .font(Typography.ui(TypeScale.listRow, .medium))
                        .foregroundColor(sync.phase.isWarning ? Theme.danger : Theme.textPrimary)
                }
                Text(syncServerLabel(serverUrl: credentials.serverUrl))
                    .font(Typography.ui(TypeScale.meta))
                    .foregroundColor(Theme.textTertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        } control: {
            SecondaryButton(title: "Sync now") {
                Task { await sync.syncNow() }
            }
            .disabled(sync.isWorking)
        }

        if case .diverged = sync.phase {
            note("This Mac and the server disagree. Export anything written since, then turn sync off and join again.", color: Theme.danger)
        } else if let error = sync.errorMessage {
            note(error, color: Theme.danger)
        }

        divider

        addDevice(credentials)

        divider

        recoveryKey(credentials)

        divider

        Button {
            isTurnOffAsked = true
        } label: {
            Text("Turn off sync")
                .font(Typography.ui(TypeScale.meta, .medium))
                .foregroundColor(Theme.danger)
        }
        .buttonStyle(.plain)
        .cursor(.pointingHand)
        .confirmationDialog("Turn off sync?", isPresented: $isTurnOffAsked) {
            Button("Turn Off", role: .destructive) {
                isKeyShown = false
                isInviteShown = false
                sync.disconnectSync()
                flow.reset()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Your notes stay on this Mac. Other devices keep syncing.")
        }
    }

    private func addDevice(_ credentials: SyncCredentials) -> some View {
        let token = credentials.token.trimmingCharacters(in: .whitespacesAndNewlines)
        let link = syncInviteLink(
            serverUrl: credentials.serverUrl,
            graphId: credentials.graphId,
            key: credentials.key,
            token: token.isEmpty ? nil : token
        )
        return HStack(alignment: .top, spacing: 16) {
            if isInviteShown, let qr = SyncQr.image(for: link, size: 132) {
                Image(nsImage: qr)
                    .interpolation(.none)
                    .resizable()
                    .frame(width: 132, height: 132)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.divider, lineWidth: 1))
                    .accessibilityLabel("Invite QR code")
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("Add a device")
                    .font(Typography.ui(TypeScale.listRow, .medium))
                    .foregroundColor(Theme.textPrimary)
                Text(isInviteShown ? "Scan with your phone, or paste the link on another Mac." : "Show a code to scan on your other device.")
                    .font(Typography.ui(TypeScale.meta))
                    .foregroundColor(Theme.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    SecondaryButton(title: isInviteShown ? "Hide" : "Show QR code") {
                        isInviteShown.toggle()
                    }
                    if isInviteShown {
                        SecondaryButton(title: copied == "invite" ? "Copied" : "Copy invite link") {
                            copy(link, tag: "invite", concealed: true)
                        }
                    }
                }
                note(token.isEmpty ? "Includes your recovery key. Don't share it." : "Includes your server password and recovery key. Don't share it.")
            }
        }
        .background(ScreenCaptureBlocker(isActive: isInviteShown))
        .task(id: isInviteShown) {
            guard isInviteShown else { return }
            try? await Task.sleep(nanoseconds: Self.inviteVisibleNanoseconds)
            isInviteShown = false
        }
    }

    private static let inviteVisibleNanoseconds: UInt64 = 60_000_000_000
    private static let concealedPasteboardType = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")

    private func recoveryKey(_ credentials: SyncCredentials) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("Recovery key")
                    .font(Typography.ui(TypeScale.listRow, .medium))
                    .foregroundColor(Theme.textPrimary)
                Spacer(minLength: 8)
                if isKeyShown {
                    SecondaryButton(title: copied == "key" ? "Copied" : "Copy") {
                        copy(syncRecoveryKeyLines(raw: credentials.key), tag: "key")
                    }
                }
                SecondaryButton(title: isKeyShown ? "Hide" : "Show") {
                    isKeyShown.toggle()
                }
            }
            if isKeyShown {
                keyBlock(credentials.key)
                HStack(spacing: 6) {
                    Text("Graph ID")
                        .font(Typography.ui(TypeScale.meta, .medium))
                        .foregroundColor(Theme.textSecondary)
                    Text(credentials.graphId)
                        .font(Typography.mono(TypeScale.meta))
                        .foregroundColor(Theme.textSecondary)
                        .textSelection(.enabled)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
        }
    }

    private func joinWithInvite() {
        guard let invite = flow.invite else { return }
        let password = flow.invitePassword
        Task {
            try? await sync.joinSync(serverUrl: invite.serverUrl, token: password, key: invite.key, graphId: invite.graphId)
            if sync.credentials != nil { flow.reset() }
        }
    }

    private func joinManually() {
        let server = flow.normalizedServer
        let password = flow.password
        let key = flow.key
        let graphId = flow.graphId.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            try? await sync.joinSync(serverUrl: server, token: password, key: key, graphId: graphId)
            if sync.credentials != nil { flow.reset() }
        }
    }

    private func turnOn() {
        let server = flow.normalizedServer
        let password = flow.password
        let key = flow.generatedKey
        Task {
            try? await sync.setupSync(serverUrl: server, token: password, key: key)
            if sync.credentials != nil { flow.reset() }
        }
    }

    private var keyHint: some View {
        switch flow.keyHint {
        case let .empty(total):
            return note("\(total) characters")
        case let .counting(count, total):
            return note("\(count) of \(total)")
        case .valid:
            return note("Looks good", color: Theme.done)
        case .invalid:
            return note("That key doesn't look right", color: Theme.danger)
        }
    }

    @ViewBuilder
    private var errorText: some View {
        if let error = sync.errorMessage {
            note(error, color: Theme.danger)
        }
    }

    private var divider: some View {
        Rectangle().fill(Theme.divider).frame(height: 1)
    }

    private func stepLabel(_ step: Int) -> some View {
        Text("Step \(step) of 2")
            .font(Typography.ui(TypeScale.meta, .medium))
            .foregroundColor(Theme.accent)
    }

    private func footer<Trailing: View>(@ViewBuilder trailing: () -> Trailing) -> some View {
        HStack(spacing: 8) {
            QuietButton(title: "Back") { flow.back() }
            Spacer(minLength: 8)
            trailing()
        }
        .padding(.top, 2)
    }

    private func found(_ label: String, _ value: String) -> some View {
        HStack(spacing: 8) {
            CheckIcon()
                .foregroundColor(Theme.done)
            Text(label)
                .font(Typography.ui(TypeScale.meta, .medium))
                .foregroundColor(Theme.textSecondary)
            Text(value)
                .font(Typography.ui(TypeScale.meta))
                .foregroundColor(Theme.textPrimary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }

    private func note(_ text: String, color: Color = Theme.textTertiary) -> some View {
        Text(text)
            .font(Typography.ui(TypeScale.meta))
            .foregroundColor(color)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func keyBlock(_ key: String) -> some View {
        Text(syncRecoveryKeyLines(raw: key))
            .font(Typography.mono(TypeScale.code))
            .foregroundColor(Theme.textStrong)
            .textSelection(.enabled)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 6).fill(Theme.canvas))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.divider, lineWidth: 1))
    }

    private func field(
        _ label: String,
        placeholder: String,
        text: Binding<String>,
        mono: Bool = false
    ) -> some View {
        field(label, placeholder: placeholder, text: text, mono: mono) { EmptyView() }
    }

    private func field<Trailing: View>(
        _ label: String,
        placeholder: String,
        text: Binding<String>,
        mono: Bool = false,
        @ViewBuilder trailing: () -> Trailing
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(Typography.ui(TypeScale.meta, .medium))
                .foregroundColor(Theme.textSecondary)
            HStack(spacing: 4) {
                TextField(placeholder, text: text)
                    .textFieldStyle(.plain)
                    .font(mono ? Typography.mono(TypeScale.code) : Typography.ui(TypeScale.ui))
                    .foregroundColor(Theme.textStrong)
                    .cursor(.iBeam)
                trailing()
            }
            .padding(.leading, 10)
            .padding(.trailing, 2)
            .frame(minHeight: 30)
            .background(RoundedRectangle(cornerRadius: 7).fill(Theme.elevated))
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(Theme.elevatedBorder, lineWidth: 1))
        }
    }

    private func secureField(_ label: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(Typography.ui(TypeScale.meta, .medium))
                .foregroundColor(Theme.textSecondary)
            SecureField("", text: text)
                .textFieldStyle(.plain)
                .font(Typography.ui(TypeScale.ui))
                .foregroundColor(Theme.textStrong)
                .padding(.horizontal, 10)
                .frame(height: 30)
                .background(RoundedRectangle(cornerRadius: 7).fill(Theme.elevated))
                .overlay(RoundedRectangle(cornerRadius: 7).stroke(Theme.elevatedBorder, lineWidth: 1))
                .cursor(.iBeam)
        }
    }

    private func copy(_ value: String, tag: String, concealed: Bool = false) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)
        if concealed {
            NSPasteboard.general.setString("", forType: Self.concealedPasteboardType)
        }
        copied = tag
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            if copied == tag {
                copied = nil
            }
        }
    }
}

@MainActor
private enum RecoveryKeyFile {
    static func save(_ text: String) {
        let panel = NSSavePanel()
        panel.title = "Save Recovery Key"
        panel.nameFieldStringValue = "Pith recovery key.txt"
        panel.allowedContentTypes = [.plainText]
        let write: (URL) -> Void = { url in
            try? (text + "\n").write(to: url, atomically: true, encoding: .utf8)
        }
        if let window = NSApp.keyWindow ?? NSApp.mainWindow {
            panel.beginSheetModal(for: window) { response in
                guard response == .OK, let url = panel.url else { return }
                write(url)
            }
        } else if panel.runModal() == .OK, let url = panel.url {
            write(url)
        }
    }
}

private struct ScreenCaptureBlocker: NSViewRepresentable {
    let isActive: Bool

    final class Coordinator {
        weak var window: NSWindow?
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSView {
        NSView()
    }

    func updateNSView(_ view: NSView, context: Context) {
        let sharing: NSWindow.SharingType = isActive ? .none : .readOnly
        let coordinator = context.coordinator
        DispatchQueue.main.async {
            if let window = view.window {
                coordinator.window = window
            }
            coordinator.window?.sharingType = sharing
        }
    }

    static func dismantleNSView(_ view: NSView, coordinator: Coordinator) {
        coordinator.window?.sharingType = .readOnly
    }
}
