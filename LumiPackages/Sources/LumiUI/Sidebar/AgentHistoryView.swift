import LumiKit
import LumiState
import SwiftUI

/// Agent History sekmesi (karar 39): Claude/Codex oturum geçmişi.
///
/// Üst şerit (Import / ↻ / süzgeç), arama kutusu ve oturum listesi. Satırın
/// kendisi `AgentHistorySessionRow`dadır; burada liste, menüler ve
/// dışa/içe aktarım / silme eylemleri bağlanır. `⋯` ve sağ tık aynı
/// `PopoverMenu`yu açar (karar 53).
struct AgentHistoryView: View {
    let repoPath: String
    @Shell private var shell
    @State private var query = ""
    @State private var provider: AgentProvider?
    @State private var expanded: Set<String> = []
    @State private var newestFirst = true
    @State private var showsFilter = false
    @State private var menuEntryID: String?
    @State private var showsImportMenu = false

    private var isLoading: Bool { shell.agentHistory.loading.contains(repoPath) }

    var body: some View {
        let entries = shell.agentHistory.entries(
            repoPath, matching: query, provider: provider, newestFirst: newestFirst
        )
        return VStack(spacing: 0) {
            toolbar
            ToolsSearchField("Search sessions…", text: $query, accessibilityLabel: "Search agent sessions")
                .padding(.horizontal, Theme.Spacing.md)
                .padding(.bottom, Theme.Spacing.sm)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    status(isEmpty: entries.isEmpty)
                    ForEach(entries) { entry in sessionRow(entry) }
                }
            }
        }
        .task(id: repoPath) { await shell.agentHistory.refresh(repoPath) }
        .onChange(of: repoPath) {
            expanded = []
            menuEntryID = nil
        }
    }

    // MARK: - Üst şerit

    private var toolbar: some View {
        HStack(spacing: Theme.Spacing.xs) {
            Text((repoPath as NSString).lastPathComponent)
                .font(Theme.Typography.ui(.body, weight: .medium))
                .lineLimit(1)
                .truncationMode(.middle)
                .help(repoPath)
            Spacer(minLength: 0)
            IconButton(systemName: "square.and.arrow.down", label: "Import session") {
                showsImportMenu.toggle()
            }
            .disabled(shell.agentHistory.isTransferring)
            .popover(isPresented: $showsImportMenu, arrowEdge: .bottom) {
                PopoverMenu(items: importItems, dismiss: { showsImportMenu = false })
            }
            IconButton(systemName: "arrow.clockwise", label: "Refresh agent history") {
                Task { await shell.agentHistory.refresh(repoPath) }
            }
            .disabled(isLoading)
            IconButton(
                systemName: "line.3.horizontal.decrease", label: "Filter and sort agent history",
                role: .toggle, isActive: provider != nil || !newestFirst
            ) { showsFilter.toggle() }
            .popover(isPresented: $showsFilter, arrowEdge: .bottom) {
                PopoverMenu(items: filterItems)
            }
        }
        .padding(.horizontal, Theme.Spacing.md)
        .frame(height: Theme.Spacing.xxxl)
    }

    private var filterItems: [PopoverMenu.Item] {
        [.section("Agent"), .toggle("All Agents", isOn: provider == nil) { provider = nil }]
            + AgentProvider.allCases.map { agent in
                .toggle(agent.rawValue.capitalized, isOn: provider == agent) { provider = agent }
            }
            + [.divider, .section("Order"), .toggle("Newest First", isOn: newestFirst) { newestFirst.toggle() }]
    }

    /// Karar 138: dosyadan (karar 52) ya da oturum sunucusundan.
    private var importItems: [PopoverMenu.Item] {
        var items: [PopoverMenu.Item] = [
            .action("Import from File…", icon: "doc") {
                showsImportMenu = false
                importSession()
            },
        ]
        if let sessionShare = shell.sessionShare {
            items.append(.action("Import from Server…", icon: "server.rack") {
                showsImportMenu = false
                sessionShare.openBrowser()
            })
        }
        return items
    }

    /// İlk tarama göstergesi, hata ve boş durum. Tazeleme sırasında liste
    /// doluysa gösterge çıkmaz — satırlar yerinde kalır, ↻ kapalıdır.
    @ViewBuilder
    private func status(isEmpty: Bool) -> some View {
        if isLoading && isEmpty {
            ToolsLoadingRow()
        }
        if let error = shell.agentHistory.errors[repoPath] {
            ToolsErrorText(error)
        } else if isEmpty && !isLoading {
            EmptyStatePlaceholder(emptyText, density: .inline)
        }
    }

    private var emptyText: String {
        if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "No matching sessions" }
        if let provider { return "No \(provider.rawValue.capitalized) sessions for this project" }
        return "No agent sessions for this project"
    }

    // MARK: - Satır

    private func sessionRow(_ entry: AgentHistoryEntry) -> some View {
        AgentHistorySessionRow(
            entry: entry,
            isExpanded: expanded.contains(entry.id),
            isMenuPresented: Binding(
                get: { menuEntryID == entry.id },
                set: { menuEntryID = $0 ? entry.id : (menuEntryID == entry.id ? nil : menuEntryID) }
            ),
            menuItems: { menuItems(entry) },
            actions: AgentHistorySessionRow.Actions(
                toggle: { toggle(entry.id) },
                resume: { resume(entry) },
                copyCommand: { copyCommand(entry) },
                revealPath: { shell.actions.revealPath($0) },
                export: { exportSession(entry) }
            )
        )
    }

    // MARK: - Menüler ve eylemler

    private func menuItems(_ entry: AgentHistoryEntry) -> [PopoverMenu.Item] {
        [
            .action("Resume Session", icon: "play", isEnabled: entry.resumeCommand != nil) { resume(entry) },
            .action("Copy Resume Command", icon: "terminal", isEnabled: entry.resumeCommand != nil) {
                copyCommand(entry)
            },
            .divider,
            .action("Copy Session ID", icon: "number") { ToolsPasteboard.copy(entry.sessionID) },
            .action("Copy Log Path", icon: "doc.on.doc") { ToolsPasteboard.copy(entry.logPath) },
            .action("Reveal Log in Finder", icon: "folder") { shell.actions.revealPath(entry.logPath) },
            .divider,
            .action("Export as File…", icon: "square.and.arrow.up", isEnabled: !shell.agentHistory.isTransferring) {
                exportSession(entry)
            },
            .action("Export to Server…", icon: "icloud.and.arrow.up", isEnabled: canExportToServer) {
                exportToServer(entry)
            },
            .divider,
            .action("Delete Session…", icon: "trash", isDestructive: true, isEnabled: !shell.agentHistory.isTransferring) {
                menuEntryID = nil
                shell.requestDeleteAgentSession(entry, projectPath: repoPath)
            },
        ]
    }

    private func toggle(_ id: String) {
        expanded = expanded.contains(id) ? expanded.subtracting([id]) : expanded.union([id])
    }

    private func copyCommand(_ entry: AgentHistoryEntry) {
        if let command = entry.resumeCommand { ToolsPasteboard.copy(command) }
    }

    private func resume(_ entry: AgentHistoryEntry) {
        guard let command = entry.resumeCommand else { return }
        menuEntryID = nil
        shell.terminals.spawn(in: repoPath, command: command)
    }

    /// Karar 52: paket dosyası seçilir, yazım store/servis'te; sonuç toast'la gelir.
    private func exportSession(_ entry: AgentHistoryEntry) {
        menuEntryID = nil
        guard let destination = AgentSessionFilePanels.chooseExportDestination(for: entry) else { return }
        Task { await shell.agentHistory.exportSession(entry, to: destination) }
    }

    private var canExportToServer: Bool {
        shell.sessionShare != nil && !shell.agentHistory.isTransferring && shell.sessionShare?.exportDraft == nil
    }

    /// Karar 138: onay penceresi; varsayılan proje adı Lumi'deki projenin adı.
    private func exportToServer(_ entry: AgentHistoryEntry) {
        menuEntryID = nil
        let projectPath = shell.navigation.projectPath(containing: repoPath) ?? repoPath
        let name = shell.repos.repo(at: projectPath)?.name ?? (projectPath as NSString).lastPathComponent
        shell.sessionShare?.beginExport(entry, projectName: name)
    }

    private func importSession() {
        guard let source = AgentSessionFilePanels.chooseImportSource() else { return }
        Task { await shell.agentHistory.importSession(from: source, projectPath: repoPath) }
    }
}
