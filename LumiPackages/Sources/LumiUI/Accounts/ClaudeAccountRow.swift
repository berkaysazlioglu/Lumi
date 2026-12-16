import LumiKit
import LumiState
import SwiftUI

/// Bir hesap satırı (karar 56) — Settings ▸ Accounts ve usage popover'ının
/// hesap listesi AYNI bileşeni çizer, böylece aktiflik göstergesi ve meşgul
/// hâli iki yerde ayrışmaz.
struct ClaudeAccountRow<Trailing: View>: View {
    let title: String
    var subtitle: String?
    let isActive: Bool
    /// Bu satırın kendi işlemi sürüyor (switch/re-auth/remove).
    var isWorking = false
    /// Başka bir işlem sürerken tüm satırlar kilitlenir.
    var isDisabled = false
    /// Karar 190: hesabın durumu (`Needs sign-in`, `Setting up`); `nil` = hazır.
    var statusText: String?
    /// Hazır olmayan hesap seçilemez (satır tıklanmaz, işlemleri açık kalır).
    var isSelectable = true
    let action: () -> Void
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: Theme.Spacing.md) {
            Button(action: action) {
                HStack(spacing: Theme.Spacing.md) {
                    VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                        HStack(spacing: Theme.Spacing.sm) {
                            Text(title)
                                .font(Theme.Typography.mono(.body, weight: .medium))
                                .foregroundStyle(Theme.textPrimary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            if isActive {
                                Badge(text: "ACTIVE", color: Theme.accentPrimary)
                            }
                            if let statusText {
                                Badge(text: statusText, color: Theme.warning)
                            }
                        }
                        if let subtitle {
                            Text(subtitle)
                                .font(Theme.Typography.labelMono)
                                .foregroundStyle(Theme.textMuted)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }
                    Spacer(minLength: 0)
                    if isWorking {
                        LumiSpinner()
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(isDisabled || isActive || !isSelectable)
            trailing
        }
        .padding(.horizontal, Theme.Spacing.lg)
        .padding(.vertical, Theme.Spacing.md)
        .background(isActive ? Theme.accentPrimary.opacity(0.08) : Theme.bgElevated)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.md))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.md)
                .stroke(isActive ? Theme.accentPrimary.opacity(0.35) : Theme.border,
                        lineWidth: Theme.Stroke.hairline)
        )
        .opacity(isDisabled && !isWorking ? 0.6 : 1)
    }
}

extension ClaudeAccountRow where Trailing == EmptyView {
    init(
        title: String,
        subtitle: String? = nil,
        isActive: Bool,
        isWorking: Bool = false,
        isDisabled: Bool = false,
        statusText: String? = nil,
        isSelectable: Bool = true,
        action: @escaping () -> Void
    ) {
        self.init(
            title: title, subtitle: subtitle, isActive: isActive, isWorking: isWorking,
            isDisabled: isDisabled, statusText: statusText, isSelectable: isSelectable,
            action: action, trailing: { EmptyView() }
        )
    }
}

/// Hesap satırlarının ortak metinleri — iki ekranda da aynı sözler çıksın.
enum ClaudeAccountText {
    static let systemDefaultTitle = "System default"
    static let systemDefaultSubtitle = "Use the Claude login already on this Mac."
    /// Karar 190: seçim yalnız YENİ terminalleri etkiler (karar 56'nın
    /// "çalışan terminalleri yeniden başlat" uyarısı kalktı).
    static let selectionNotice = "The selected account is used by new terminals. "
        + ClaudeAccountStore.selectionNotice

    /// Hesap durumunun rozet metni; hazırsa `nil`.
    static func statusText(_ status: ClaudeAccountStatus) -> String? {
        switch status {
        case .ready: return nil
        case .settingUp: return "SETTING UP"
        case .needsReauthentication: return "SIGN IN AGAIN"
        }
    }

    static func subtitle(for account: ClaudeAccount) -> String {
        let date = account.lastAuthenticatedAt.formatted(date: .abbreviated, time: .shortened)
        guard let organization = account.organizationName, !organization.isEmpty else {
            return "Signed in \(date)"
        }
        return "\(organization) · \(date)"
    }
}
