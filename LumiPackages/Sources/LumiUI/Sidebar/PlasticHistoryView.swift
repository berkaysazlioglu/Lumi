import LumiKit
import LumiState
import SwiftUI

/// Plastic Source Control'ün History bölümü (karar 46 eki): son 7 günün
/// changeset'leri Git History ile aynı lane graph'ında; pencere boşsa en
/// yeni kayıtlar "Latest changesets" başlığıyla. Graph `PlasticStore`
/// yüklemesinde bir kez kurulur (`PlasticStore.history`), burada yalnız
/// çizilir.
struct PlasticHistoryView: View {
    let repoPath: String
    @Shell private var shell

    var body: some View {
        let history = shell.plastic.history(repoPath)
        let recent = history?.recent ?? .empty
        return VStack(spacing: 0) {
            SectionHeader(
                title: recent.isFallback ? "Latest changesets" : "Last 7 days",
                count: recent.items.isEmpty ? nil : .neutral(recent.items.count),
                contentPadding: Theme.Spacing.md
            )
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if history == nil {
                        ToolsLoadingRow()
                    } else if recent.items.isEmpty {
                        EmptyStatePlaceholder("No changesets", density: .inline)
                    }
                    ForEach(history?.rows ?? []) { row in
                        changesetRow(row, laneCount: history?.laneCount ?? 0)
                    }
                }
            }
        }
    }

    /// Git History satırıyla aynı düzen: lane kanvası + yorum + ref rozetleri
    /// (branch uçları) + `cs:N · owner · süre`. `row.commit` Plastic
    /// changeset'inin `GitCommit` projeksiyonudur (`shortHash` = `cs:N`).
    private func changesetRow(_ row: CommitGraphRow, laneCount: Int) -> some View {
        let commit = row.commit
        return HoverReader { hovering in
            HStack(spacing: Theme.Spacing.sm) {
                CommitGraphLaneCanvas(row: row, laneCount: laneCount, height: Theme.Row.commit)
                VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                    HStack(spacing: Theme.Spacing.xs) {
                        Text(commit.message.isEmpty ? "(no comment)" : commit.message)
                            .font(Theme.Typography.ui(.body))
                            .foregroundStyle(commit.message.isEmpty ? Theme.textMuted : Theme.textPrimary)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                        CommitRefBadges(
                            refs: commit.references,
                            colorIndex: row.nodeColorIndex,
                            displayName: { PlasticBranchName.display($0.name) },
                            marqueeMaxWidth: Theme.Graph.refBadgeMaxWidth
                        )
                    }
                    meta(commit)
                }
                .padding(.trailing, Theme.Spacing.md)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: Theme.Row.commit)
            .background(hovering ? Theme.bgElevated : Color.clear)
            .contentShape(Rectangle())
            .help(commit.message)
            .accessibilityElement(children: .combine)
            .contextMenu {
                Button("Copy Changeset ID") { ToolsPasteboard.copy(commit.hash) }
                Button("Copy Comment") { ToolsPasteboard.copy(commit.message) }
                    .disabled(commit.message.isEmpty)
            }
        }
    }

    private func meta(_ commit: GitCommit) -> some View {
        HStack(spacing: Theme.Spacing.xs) {
            Text(commit.shortHash)
                .font(Theme.Typography.mono(.caption))
                .foregroundStyle(Theme.textSecondary)
            separator
            Text(commit.author)
                .font(Theme.Typography.ui(.caption))
                .foregroundStyle(Theme.textMuted)
                .lineLimit(1)
            separator
            Text(RelativeTimeFormatter.label(commit.date))
                .font(Theme.Typography.ui(.caption))
                .foregroundStyle(Theme.textMuted)
                .fixedSize()
        }
    }

    private var separator: some View {
        Text("·").foregroundStyle(Theme.textMuted).accessibilityHidden(true)
    }
}
