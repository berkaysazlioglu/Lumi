import LumiKit
import LumiState
import SwiftUI

/// Projenin hızlı komut düzenleyicisi (karar 92): top bar'daki `Actions`
/// listesinin `Add/Manage Actions…` girişi (karar 96). Settings kabuğunun
/// dili — solda komut listesi, sağda seçili komutun formu.
///
/// Taslak durumu `QuickCommandDrafts`'tadır (saf değer tipi); bu view yalnız
/// çizer ve diske yazmayı `QuickCommandStore`'a iletir. Modal kapanınca
/// kaydedilmemiş taslaklar atılır (karar 92).
public struct QuickCommandsOverlay: View {
    @Shell private var shell
    @State private var drafts = QuickCommandDrafts()

    public init() {}

    private static var panelWidth: CGFloat { Theme.scaled(860) }
    private static var panelHeight: CGFloat { Theme.scaled(640) }
    private static var listWidth: CGFloat { Theme.scaled(220) }

    private var projectPath: String? {
        guard case .quickCommands(let path) = shell.dialogs.active else { return nil }
        return path
    }

    /// Projenin kayıtlı komutları — her çizimde store'dan okunur.
    private func saved(_ projectPath: String) -> QuickCommandDrafts.Saved {
        QuickCommandDrafts.Saved(commands: shell.quickCommands.commands(for: projectPath))
    }

    public var body: some View {
        ModalOverlay(onDismiss: dismiss) {
            Panel(variant: .modal) {
                VStack(spacing: 0) {
                    header
                    divider
                    if let projectPath, let project = shell.repos.repo(at: projectPath) {
                        HStack(spacing: 0) {
                            commandList(projectPath: projectPath)
                                .frame(width: Self.listWidth)
                            Rectangle().fill(Theme.border).frame(width: Theme.Stroke.hairline)
                            detail(project: project)
                        }
                    } else {
                        Text("Project is no longer available.")
                            .font(Theme.Typography.bodyMono)
                            .foregroundStyle(Theme.textMuted)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
            .frame(width: Self.panelWidth, height: Self.panelHeight)
        }
        .onAppear {
            guard let projectPath else { return }
            drafts.selectInitial(in: saved(projectPath), projectPath: projectPath)
        }
    }

    // MARK: - Başlık

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                Text("Actions")
                    .font(Theme.Typography.mono(.headline, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                Text(subtitle)
                    .font(Theme.Typography.labelMono)
                    .foregroundStyle(Theme.textMuted)
            }
            Spacer()
            IconButton(
                systemName: "xmark", label: "Close actions",
                side: Theme.scaled(28), cornerRadius: Theme.Radius.md, action: dismiss
            )
        }
        .padding(.horizontal, Theme.Spacing.xxl)
        .padding(.vertical, Theme.Spacing.xl)
    }

    /// Karar 96: komutlar checkout sağ tıkından top bar'a taşındı — alt yazı
    /// hâlâ kaldırılmış sağ tık menüsünü gösteriyordu.
    private var subtitle: String {
        let name = projectPath.flatMap { shell.repos.repo(at: $0)?.name } ?? "this project"
        return "Commands for \(name) — run them from the top bar in any of its checkouts"
    }

    private var divider: some View {
        Rectangle().fill(Theme.border).frame(height: Theme.Stroke.hairline)
    }

    // MARK: - Liste

    private func commandList(projectPath: String) -> some View {
        let saved = saved(projectPath)
        return VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
            startAppRow(projectPath: projectPath, saved: saved)
            Text("ACTIONS")
                .font(Theme.Typography.ui(.caption, weight: .semibold))
                .foregroundStyle(Theme.textMuted)
                .padding(.horizontal, Theme.Spacing.md)
                .padding(.top, Theme.Spacing.lg)
            newActionButton(projectPath: projectPath)
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                    ForEach(drafts.rows(in: saved)) { command in
                        QuickCommandListRow(
                            title: command.name,
                            icon: "bolt",
                            isSelected: drafts.selectedID == command.id,
                            hasChanges: drafts.hasChanges(command.id, in: saved),
                            isGenerating: shell.quickCommands.isGenerating(command.id)
                        ) { drafts.selectedID = command.id }
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Theme.Spacing.lg)
        .padding(.vertical, Theme.Spacing.xl)
    }

    private func newActionButton(projectPath: String) -> some View {
        HoverReader { isHovering in
            Button { drafts.addAction(projectPath: projectPath) } label: {
                Label("New Action", systemImage: "plus")
                    .font(Theme.Typography.mono(.body, weight: .medium))
                    .foregroundStyle(isHovering ? Theme.textPrimary : Theme.textSecondary)
                    .padding(Theme.Spacing.md)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(isHovering ? Theme.bgElevated : .clear)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.lg))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private func startAppRow(projectPath: String, saved: QuickCommandDrafts.Saved) -> some View {
        let id = drafts.startAppID(in: saved)
        let hasChanges = drafts.hasChanges(id, in: saved)
        return QuickCommandListRow(
            title: QuickCommandRole.startAppName,
            icon: "play.fill",
            detail: saved.startApp == nil && !hasChanges ? "Not set" : nil,
            isSelected: drafts.selectedID == id,
            hasChanges: hasChanges,
            isGenerating: shell.quickCommands.isGenerating(id)
        ) { drafts.selectStartApp(in: saved, projectPath: projectPath) }
    }

    // MARK: - Detay

    @ViewBuilder
    private func detail(project: Repo) -> some View {
        let saved = saved(project.path)
        if let selectedID = drafts.selectedID, let command = drafts.command(selectedID, in: saved) {
            QuickCommandEditorView(
                command: Binding(
                    get: { drafts.command(selectedID, in: self.saved(project.path)) ?? command },
                    set: { drafts.update($0) }
                ),
                project: project,
                isSaved: saved.command(selectedID) != nil,
                hasChanges: drafts.hasChanges(selectedID, in: saved),
                onSave: { save(selectedID, projectPath: project.path) },
                onDiscard: { drafts.discard(selectedID) },
                onDelete: { delete(selectedID, projectPath: project.path) },
                onGenerate: { generate(selectedID, project: project) }
            )
            .id(selectedID)
        } else {
            emptyState(projectPath: project.path)
        }
    }

    private func emptyState(projectPath: String) -> some View {
        VStack(spacing: Theme.Spacing.lg) {
            Image(systemName: "bolt")
                .font(Theme.Typography.ui(.heading))
                .foregroundStyle(Theme.textMuted)
                .accessibilityHidden(true)
            Text("No actions yet")
                .font(Theme.Typography.mono(.base, weight: .semibold))
                .foregroundStyle(Theme.textSecondary)
            Text("Describe a command and let Claude write it, or write the script yourself.")
                .font(Theme.Typography.labelMono)
                .foregroundStyle(Theme.textMuted)
                .multilineTextAlignment(.center)
            LumiActionButton(title: "New Action", kind: .primary) { drafts.addAction(projectPath: projectPath) }
        }
        .padding(Theme.Spacing.xxxl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Diske yazan eylemler

    private func save(_ id: String, projectPath: String) {
        guard let command = drafts.drafts[id] else { return }
        Task {
            guard await shell.quickCommands.save(command) else { return }
            drafts.didSave(command, in: saved(projectPath), projectPath: projectPath)
        }
    }

    private func delete(_ id: String, projectPath: String) {
        switch drafts.remove(id, in: saved(projectPath)) {
        case .startApp(let deleteSaved):
            // Start App girişi listede kalır: boş bir taslakla yeniden seçilir.
            Task {
                if deleteSaved { await shell.quickCommands.delete(id: id) }
                drafts.selectStartApp(in: saved(projectPath), projectPath: projectPath)
            }
        case .action(let deleteSaved):
            guard deleteSaved else { return }
            Task { await shell.quickCommands.delete(id: id) }
        }
    }

    /// Sonuç, istek hangi taslak için yapıldıysa ona yazılır — kullanıcı bu
    /// arada başka bir komuta geçmiş olabilir.
    private func generate(_ id: String, project: Repo) {
        guard let command = drafts.command(id, in: saved(project.path)) else { return }
        let request = QuickCommandGenerationRequest(
            projectPath: project.path, projectName: project.name,
            description: command.request, currentScript: command.script,
            runsInBackground: command.role.runsInBackground
        )
        Task {
            guard let script = await shell.quickCommands.generate(draftID: id, request: request),
                  var latest = drafts.command(id, in: saved(project.path)) else { return }
            latest.script = script
            if latest.name.trimmingCharacters(in: .whitespaces).isEmpty {
                latest.name = QuickCommandNaming.suggestedName(from: command.request)
            }
            drafts.update(latest)
        }
    }

    private func dismiss() {
        guard let projectPath else { return shell.dialogs.dismiss() }
        shell.dialogs.dismiss(.quickCommands(projectPath: projectPath))
    }
}

#if DEBUG
#Preview("QuickCommandsOverlay") {
    QuickCommandsOverlay()
        .frame(width: 900, height: 700)
        .environment(\.shell, ShellContext.preview())
}
#endif
