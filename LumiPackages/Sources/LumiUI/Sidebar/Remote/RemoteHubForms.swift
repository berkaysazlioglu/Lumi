import LumiKit
import LumiState
import SwiftUI

/// Hub satırının şifre formu: kimlik, varsa ret nedeni, şifre. Deneme sürerken açık
/// kalır; sonucu burada görülür.
///
/// Doğrudan hub'a ilk bağlantıda şifre gönderilmeden önce anahtar onaylanır (karar 216):
/// hub'ın parmak izi ret nedeninin altında durur, şifre ondan sonra yeniden girilir.
struct RemoteHubPasswordForm: View {
    let hub: RemoteHubInfo
    let link: RemoteHubLinkState
    @Binding var remember: Bool
    let connect: (_ password: String) -> Void
    let cancel: () -> Void

    @State private var draft = ""

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.md) {
            identity
            LumiTextInput(text: $draft, placeholder: "Password", autofocus: true, isSecure: true, onSubmit: submit)
            HStack(spacing: Theme.Spacing.sm) {
                LumiToggleSwitch(isOn: $remember, label: Self.rememberTitle)
                // Etiket de anahtarı çevirir; VoiceOver anahtarın kendi etiketini okur.
                Text(Self.rememberTitle)
                    .font(Theme.Typography.labelMono)
                    .foregroundStyle(Theme.textSecondary)
                    .onTapGesture { remember.toggle() }
                    .accessibilityHidden(true)
            }
            .help("Keep the password in the Keychain and reconnect without asking")
            HStack(spacing: Theme.Spacing.md) {
                LumiActionButton(title: "Connect", kind: .primary, action: submit)
                    .disabled(draft.isEmpty || isConnecting)
                LumiActionButton(title: "Cancel", action: cancel)
                if isConnecting { LumiSpinner(label: "Connecting") }
            }
        }
        .remotePopoverCard()
        .onExitCommand(perform: cancel)
    }

    private var identity: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            Text(hub.name)
                .font(Theme.Typography.mono(.body, weight: .semibold))
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(1)
            if let address = hub.address {
                Text("Local network · \(address)")
                    .font(Theme.Typography.labelMono)
                    .foregroundStyle(Theme.textMuted)
                    .textSelection(.enabled)
            }
            if case .rejected(let reason) = link {
                Text(RemoteControllerStore.describeRejection(reason))
                    .font(Theme.Typography.labelMono)
                    .foregroundStyle(Theme.error)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let fingerprint = hub.fingerprint {
                Text("Key \(fingerprint)")
                    .font(Theme.Typography.labelMono)
                    .foregroundStyle(Theme.textSecondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var isConnecting: Bool { link == .connecting }

    private func submit() {
        guard !draft.isEmpty, !isConnecting else { return }
        let password = draft
        draft = ""
        connect(password)
    }

    private static let rememberTitle = "Remember password"
}

/// Adresle eklenen hub'ın bu Mac'teki adı.
struct RemoteHubRenameForm: View {
    let hub: RemoteHubInfo
    let save: (_ name: String) -> Void
    let cancel: () -> Void

    @State private var draft = ""

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.md) {
            LumiTextInput(text: $draft, placeholder: "Name", autofocus: true) { save(draft) }
            Text("Leave it empty to use the hub's own name.").modifier(RemoteHintStyle())
            HStack(spacing: Theme.Spacing.md) {
                LumiActionButton(title: "Rename", kind: .primary) { save(draft) }
                LumiActionButton(title: "Cancel", action: cancel)
            }
        }
        .remotePopoverCard()
        .onAppear { draft = hub.name }
        .onExitCommand(perform: cancel)
    }
}

extension View {
    /// Remote popover'larındaki formların ortak kabı.
    func remotePopoverCard() -> some View {
        padding(Theme.Spacing.lg)
            .frame(width: Theme.scaled(300), alignment: .leading)
            .background(Theme.bgSurface)
    }
}

#if DEBUG
#Preview("RemoteHubForms") {
    let hub = RemoteHubInfo(id: "lan", name: "Studio", isOnline: true, address: "192.168.1.20:47600",
                            fingerprint: "3f2a 91bc 77d0 4e18")
    VStack(spacing: Theme.Spacing.lg) {
        RemoteHubPasswordForm(hub: hub, link: .rejected(reason: "confirm_key"), remember: .constant(true),
                              connect: { _ in }, cancel: {})
        RemoteHubPasswordForm(hub: hub, link: .connecting, remember: .constant(false), connect: { _ in }, cancel: {})
        RemoteHubRenameForm(hub: hub, save: { _ in }, cancel: {})
    }
    .padding(Theme.Spacing.xxl)
    .background(Theme.bgDeep)
}
#endif
