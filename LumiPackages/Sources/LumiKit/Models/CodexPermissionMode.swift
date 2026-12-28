import Foundation

/// Codex'in izin ayarı (karar 214): `/permissions` ekranının satırları.
public enum CodexPermissionMode: String, Codable, Sendable, Equatable, CaseIterable {
    case ask
    /// Onay isteklerini Codex'in kendi gözden geçiricisi karara bağlar.
    case autoReview
    case fullAccess
    case readOnly

    /// Chat'ten seçilebilenler (Orca'nın listesi); `Read Only` yalnız gösterilir.
    public static let switchable: [CodexPermissionMode] = [.ask, .autoReview, .fullAccess]

    /// Codex'in ekranındaki satır adı.
    public var menuLabel: String {
        switch self {
        case .ask: "Ask for approval"
        case .autoReview: "Approve for me"
        case .fullAccess: "Full Access"
        case .readOnly: "Read Only"
        }
    }

    private static let autoReviewers: Set<String> = ["auto_review", "guardian_subagent"]

    /// `turn_context` / `thread_settings_applied` alanlarından. `approvalPolicy`
    /// dize ya da nesnedir (`{"granular":…}`); tanınmayan bileşim → `nil`.
    public static func from(approvalPolicy: Any?, reviewer: String?, profileID: String?) -> CodexPermissionMode? {
        let policy = approvalPolicy as? String
        if policy == "never" { return profileID == ":danger-full-access" ? .fullAccess : nil }
        guard approvalPolicy != nil else { return nil }
        if profileID == ":read-only" { return .readOnly }
        return reviewer.map(autoReviewers.contains) == true ? .autoReview : .ask
    }
}
