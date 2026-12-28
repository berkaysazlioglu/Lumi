import AppKit
import LumiKit
import LumiState
import SwiftUI

/// `This Mac` sayfasında yerel ağ paylaşımı (karar 216): anahtar, port, adresler, kimlik.
struct RemoteDirectSection: View {
    let remote: RemoteStore
    /// Şifre yokken anahtar açılırsa önce şifre istenir.
    let requestPassword: () -> Void

    @State private var portDraft = ""
    @State private var portError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.md) {
            RemoteSectionHeader(title: "Local Network", trailing: statusLabel)
            LumiToggleRow(
                title: "Allow Direct Connections",
                hint: "Macs on the same network can connect by IP address with the hub password, without a server. The connection is encrypted.",
                isOn: Binding(get: { remote.config.directEnabled }, set: { setEnabled($0) }))
            HStack(spacing: Theme.Spacing.md) {
                Text("Port").font(Theme.Typography.labelMono).foregroundStyle(Theme.textSecondary)
                LumiTextInput(text: $portDraft, placeholder: String(DirectHubAddress.defaultPort),
                              width: Theme.scaled(100), onSubmit: savePort)
                LumiActionButton(title: "Save", action: savePort)
                    .disabled(portDraft == String(remote.config.directPort))
            }
            if let message = portError ?? remote.directStatus.issue?.message {
                Text(message)
                    .font(Theme.Typography.labelMono)
                    .foregroundStyle(Theme.error)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if remote.directStatus.isListening { details }
        }
        .onAppear { portDraft = String(remote.config.directPort) }
        .onChange(of: remote.config.directPort) { _, port in portDraft = String(port) }
    }

    private var statusLabel: String? {
        guard remote.config.directEnabled else { return nil }
        if !remote.hasHubPassword { return "needs password" }
        return remote.directStatus.isListening ? "listening" : "offline"
    }

    /// Mac başka ağa geçince adres değişir; sayfa açıkken aralıklarla yeniden okunur.
    private var details: some View {
        TimelineView(.periodic(from: .now, by: Self.addressRefresh)) { _ in
            let addresses = LocalNetworkAddress.current()
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                if addresses.isEmpty {
                    Text("This Mac isn't on a local network.").modifier(RemoteHintStyle())
                }
                ForEach(addresses, id: \.self) { host in
                    let address = DirectHubAddress(host: host, port: remote.config.directPort).description
                    HStack(spacing: Theme.Spacing.sm) {
                        Text(address)
                            .font(Theme.Typography.bodyMono)
                            .foregroundStyle(Theme.textPrimary)
                            .textSelection(.enabled)
                        IconButton(systemName: "doc.on.doc", label: "Copy \(address)") { copy(address) }
                    }
                }
                if let fingerprint = remote.directStatus.fingerprint {
                    Text("Key \(fingerprint)")
                        .font(Theme.Typography.labelMono)
                        .foregroundStyle(Theme.textSecondary)
                        .textSelection(.enabled)
                        .help("The other Mac shows the same key when it connects for the first time")
                }
            }
        }
    }

    private func setEnabled(_ enabled: Bool) {
        guard enabled, !remote.hasHubPassword else {
            Task { await remote.setDirectSharing(enabled: enabled, port: remote.config.directPort) }
            return
        }
        requestPassword()
    }

    private func savePort() {
        guard let port = UInt16(portDraft.trimmingCharacters(in: .whitespaces)), port >= Self.lowestPort else {
            portError = "Enter a port between \(Self.lowestPort) and 65535."
            return
        }
        portError = nil
        Task { await remote.setDirectSharing(enabled: remote.config.directEnabled, port: port) }
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private static let addressRefresh: TimeInterval = 5
    /// Altındakiler ayrıcalıklı portlardır.
    private static let lowestPort: UInt16 = 1024
}

/// Hubs listesinin altındaki `Add Hub by Address…` düğmesi ve formu.
struct RemoteAddDirectHub: View {
    let controller: RemoteControllerStore

    @State private var isEditing = false
    @State private var isAdding = false
    @State private var draft = ""
    @State private var error: String?

    var body: some View {
        if isEditing { form } else {
            RemoteTextButton(title: "Add Hub by Address…") { isEditing = true }
        }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            LumiTextInput(text: $draft, placeholder: "192.168.1.20, 192.168.1.21", autofocus: true, onSubmit: add)
            Text("Turn on Allow Direct Connections in Remote ▸ This Mac on the other Mac. Separate several addresses with commas.")
                .modifier(RemoteHintStyle())
            if let error {
                Text(error)
                    .font(Theme.Typography.labelMono)
                    .foregroundStyle(Theme.error)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: Theme.Spacing.md) {
                LumiActionButton(title: isAdding ? "Adding…" : "Add", kind: .primary, action: add)
                    .disabled(isAdding || draft.trimmingCharacters(in: .whitespaces).isEmpty)
                LumiActionButton(title: "Cancel", action: close)
            }
        }
    }

    private func add() {
        guard !isAdding else { return }
        isAdding = true
        Task {
            error = await controller.addDirectHubs(draft)
            isAdding = false
            if error == nil { close() }
        }
    }

    private func close() {
        isEditing = false
        draft = ""
        error = nil
    }
}

/// Adresle eklenen hub'ın adresi ve kimliği (satırının altında).
struct RemoteDirectHubDetail: View {
    let hub: RemoteHubInfo
    /// Şifre sorulurken ya da kimlik onayı beklerken anahtar da gösterilir.
    let showsKey: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
            Text("Local network · \(hub.address ?? "")")
                .foregroundStyle(Theme.textMuted)
            if showsKey, let fingerprint = hub.fingerprint {
                Text("Key \(fingerprint)")
                    .foregroundStyle(Theme.textSecondary)
                    .textSelection(.enabled)
            }
        }
        .font(Theme.Typography.captionMono)
        .lineLimit(1)
        .truncationMode(.middle)
        .padding(.leading, Theme.Spacing.lg)
    }
}

/// Adresle eklenen hub'ın sağ tık menüsü; sunucudan gelen hub'da menü yoktur.
struct RemoteDirectHubMenu: ViewModifier {
    let isEnabled: Bool
    @Binding var isPresented: Bool
    let rename: () -> Void
    let remove: () -> Void

    func body(content: Content) -> some View {
        if isEnabled {
            content
                .onRightClick { isPresented = true }
                .popover(isPresented: $isPresented, arrowEdge: .bottom) {
                    PopoverMenu(items: [
                        .action(Self.renameTitle, icon: "pencil", action: rename),
                        .divider,
                        .action(Self.removeTitle, icon: "trash", isDestructive: true, action: remove),
                    ], dismiss: { isPresented = false })
                }
                // Sağ tık menüsü VoiceOver'dan açılmaz.
                .accessibilityAction(named: Self.renameTitle, rename)
                .accessibilityAction(named: Self.removeTitle, remove)
        } else {
            content
        }
    }

    private static let renameTitle = "Rename Hub"
    private static let removeTitle = "Remove Hub"
}
