import LumiKit
import LumiState
import SwiftUI

/// Source Control sekmesinin Plastic SCM sürümü (karar 46).
///
/// Başlık: branch + `cs:N` + repo@server + ↻. Gövde: Changes | History —
/// `PlasticChangesView` (yorum kutusu, Check in, gruplu seçim listesi) ve
/// `PlasticHistoryView` (son 7 günün lane graph'ı). Bu görünüm yalnız
/// başlığı ve bölüm anahtarını taşır; bölümler arası geçişte korunan durum
/// (filtre metni, katlanan gruplar) burada yaşar.
struct PlasticSourceControlView: View {
    enum Section: Hashable, CaseIterable {
        case changes
        case history
    }

    let repoPath: String
    @Shell private var shell
    @State private var section: Section = .changes
    @State private var changesQuery = ""
    @State private var collapsedGroups: Set<PlasticChangeGroup.Kind> = []

    private var info: PlasticWorkspaceInfo? { shell.plastic.workspaces[repoPath] }

    var body: some View {
        VStack(spacing: 0) {
            header
            if !shell.plastic.isCLIAvailable {
                EmptyStatePlaceholder("Plastic SCM CLI (cm) not found", density: .inline)
                Spacer(minLength: 0)
            } else {
                SegmentedModeSwitch(
                    options: Section.allCases,
                    selection: $section,
                    title: { $0 == .changes ? "Changes" : "History" },
                    accessibilityLabel: "Source control section"
                )
                .padding(.horizontal, Theme.Spacing.md)
                .padding(.bottom, Theme.Spacing.md)
                switch section {
                case .changes:
                    PlasticChangesView(repoPath: repoPath, query: $changesQuery, collapsedGroups: $collapsedGroups)
                case .history:
                    PlasticHistoryView(repoPath: repoPath)
                }
            }
        }
        // Checkout değişince filtre metni o checkout'a ait değildir; bölüm
        // (Changes/History) ise kullanıcının tercihidir ve korunur.
        .onChange(of: repoPath) { changesQuery = "" }
    }

    // MARK: - Başlık

    private var header: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            HStack(spacing: Theme.Spacing.xs) {
                Badge(text: "Plastic SCM", color: Theme.accentPrimary)
                Spacer(minLength: 0)
                IconButton(systemName: "arrow.clockwise", label: "Refresh source control") {
                    let path = repoPath
                    Task { await shell.plastic.loadAll(path) }
                }
                .disabled(shell.plastic.isLoading(repoPath))
            }
            .frame(height: Theme.Spacing.xxxl)
            HStack(spacing: Theme.Spacing.sm) {
                Text(branchTitle)
                    .font(Theme.Typography.mono(.body, weight: .medium))
                    .foregroundStyle(info == nil ? Theme.textMuted : Theme.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(info?.branch ?? "")
                Spacer(minLength: 0)
                if let info {
                    Text("cs:\(info.changesetID)")
                        .font(Theme.Typography.mono(.caption, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                        .help("Workspace changeset")
                }
            }
            if let info {
                HStack(spacing: Theme.Spacing.sm) {
                    Image(systemName: "externaldrive.connected.to.line.below")
                        .font(Theme.Typography.ui(.caption))
                        .foregroundStyle(Theme.textMuted)
                        .accessibilityHidden(true)
                    Text(info.repositorySpec)
                        .font(Theme.Typography.mono(.caption))
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(info.repositorySpec)
                }
            }
        }
        .padding(.horizontal, Theme.Spacing.md)
        .padding(.bottom, Theme.Spacing.sm)
    }

    /// Başlık bilgisi gelmeden "Not a workspace" demek ilk yüklemede yanlış
    /// alarm veriyordu; yükleme sürerken "Loading…" görünür.
    private var branchTitle: String {
        if let info { return info.branch.map(PlasticBranchName.display) ?? "cs:\(info.changesetID)" }
        return shell.plastic.isLoading(repoPath) ? "Loading…" : "Not a workspace"
    }
}
