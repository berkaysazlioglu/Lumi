import LumiKit
import LumiState
import SwiftUI

/// Telefon eşleştirmesi: Mobile anahtarı, sunucu (karar 146 — `This Mac` ile ortak
/// `RemoteServerSection`), bağlantı durumu, QR ve token yenileme (karar 22).
/// Settings ▸ Remote ile Remote route'unun `Mobile` sekmesi (karar 143) aynı
/// görünümü paylaşır. QR sunucu adresini, server token'ını ve oda token'ını taşır.
struct RemoteMobilePane: View {
    let remote: RemoteStore

    @Shell private var shell

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xxl) {
            LumiToggleRow(
                title: "Mobile",
                hint: "Let the Lumi mobile app reach this Mac through your relay server",
                isOn: Binding(
                    get: { remote.config.enabled },
                    set: { value in Task { await remote.setEnabled(value) } }
                )
            )

            RemoteServerSection(remote: remote)

            HStack(spacing: Theme.Spacing.sm) {
                Circle()
                    .fill(stateColor)
                    .frame(width: Theme.scaled(8), height: Theme.scaled(8))
                    .accessibilityHidden(true)
                Text(stateLabel)
                    .font(Theme.Typography.bodyMono)
                    .foregroundStyle(Theme.textSecondary)
            }

            if remote.config.enabled, remote.hasServer {
                VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                    Text("Pairing QR code")
                        .font(Theme.Typography.captionMono)
                        .foregroundStyle(Theme.textSecondary)
                    if let qr = QRCodeRenderer.image(for: remote.pairingString) {
                        Image(nsImage: qr)
                            .interpolation(.none)
                            .resizable()
                            .frame(width: Theme.scaled(180), height: Theme.scaled(180))
                            .background(Color.white)
                            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.lg))
                    }
                    Text(remote.pairingString)
                        .font(Theme.Typography.captionMono)
                        .foregroundStyle(Theme.textSecondary)
                        .textSelection(.enabled)
                        .lineLimit(3)
                        .truncationMode(.middle)
                    // Eşleşmiş telefonları düşürür: onaydan geçer.
                    LumiActionButton(title: "Regenerate Token…") { shell.requestRegenerateMobileToken() }
                    Text("Disconnects paired phones — they must scan the new code.")
                        .font(Theme.Typography.labelMono)
                        .foregroundStyle(Theme.textMuted)
                }
            }

        }
    }

    // MARK: - Yardımcılar

    private var stateColor: Color {
        switch remote.state {
        case .connected: return Theme.success
        case .connecting: return Theme.warning
        case .disconnected: return Theme.error
        }
    }

    private var stateLabel: String {
        switch remote.state {
        case .connected: return "Connected"
        case .connecting: return "Connecting…"
        case .disconnected: return "Not connected"
        }
    }
}
