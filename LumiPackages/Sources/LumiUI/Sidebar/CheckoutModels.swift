import LumiKit
import LumiState
import SwiftUI

/// Projects panelindeki bir checkout: projenin kendisi (`primary`) ya da
/// yönetilen bir workspace. Altında o yoldaki canlı ajanlar listelenir.
enum Checkout: Identifiable {
    case original(Repo)
    case workspace(ProjectWorkspace)

    var id: String { path }

    var path: String {
        switch self {
        case .original(let repo): repo.path
        case .workspace(let workspace): workspace.path
        }
    }

    /// Kök checkout'un başlığı karar 120'de projenin görünümünden gelir
    /// (`identity(in:)`); burası varsayılanı söyler.
    var title: String {
        switch self {
        case .original: ProjectRootTitle.defaultTitle
        case .workspace(let workspace): workspace.name
        }
    }

    var actionTitle: String {
        switch self {
        case .original(let repo): repo.name
        case .workspace(let workspace): workspace.name
        }
    }

    func identity(originalBranch: String? = nil, originalTitle: String? = nil) -> CheckoutIdentity {
        switch self {
        case .original:
            CheckoutIdentity(title: originalTitle ?? title, branch: originalBranch)
        case .workspace(let workspace):
            CheckoutIdentity(title: title, branch: workspace.isDetached ? Self.detachedLabel : workspace.branch)
        }
    }

    /// Karar 185: dalsız Git worktree'sinin satır etiketi.
    static let detachedLabel = "detached HEAD"
}

struct CheckoutIdentity: Equatable {
    let title: String
    let branch: String?
}

/// Ajan satırının modeli — checkout satırı ve `Other` grubu (karar 108)
/// aynı sıralama kuralını buradan alır.
extension AgentRow {
    struct Model {
        let meta: TerminalMeta
        let state: AgentActivityState
        /// Karar 77: seçili değilken turn'ü kapanmış / karar bekleyen ajan.
        var needsAttention = false

        /// Karar 160: varsayılan sıra checkout'un kart sırasıdır (`metas`
        /// sırası — Edit modunun takasları dahil, karar 97). `byStatus` açıkken
        /// dikkat isteyenler önce, sonra çalışanlar, sonra bitenler; eşitlikte
        /// en yeni etkinlik üstte (Orca `smart` sıralaması). Checkout satırı ve
        /// `Other` grubu (karar 108) aynı kuralı buradan alır.
        @MainActor
        static func sorted(_ metas: [TerminalMeta], terminals: TerminalListStore, byStatus: Bool) -> [Model] {
            let models = metas
                .map { meta in
                    // Hücreden: başka terminalin seçimi / kararı bu satırı uyandırmaz (karar 207).
                    let isAwaitingDecision = terminals.isAwaitingDecision(meta.id)
                    return Model(
                        meta: meta,
                        state: AgentActivityState(status: meta.status, isAwaitingDecision: isAwaitingDecision),
                        needsAttention: TerminalAttention.isNeeded(
                            status: meta.status,
                            isAwaitingDecision: isAwaitingDecision,
                            isSelected: terminals.isActive(meta.id)
                        )
                    )
                }
            guard byStatus else { return models }
            return models.sorted { lhs, rhs in
                lhs.state.sortRank != rhs.state.sortRank
                    ? lhs.state.sortRank < rhs.state.sortRank
                    : lhs.meta.lastActivityAt > rhs.meta.lastActivityAt
            }
        }
    }
}
