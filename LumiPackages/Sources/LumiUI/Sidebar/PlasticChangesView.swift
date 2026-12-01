import LumiKit
import LumiState
import SwiftUI

/// Plastic Source Control'ün Changes bölümü (karar 46 + 2026-09-08 eki):
/// yorum kutusu + `Check in (N)`, ad/yol filtresi ve Plastic GUI düzeninde
/// gruplu, seçim kutulu dosya listesi. Satır tıklaması dosyayı açar (diff
/// Git'e özgüdür); sağ tık Undo Changes / Move to Trash ve toplu eylemler.
struct PlasticChangesView: View {
    let repoPath: String
    /// Filtre ve katlanan gruplar üst görünümde yaşar: History'ye geçip
    /// dönünce kaybolmasınlar.
    @Binding var query: String
    @Binding var collapsedGroups: Set<PlasticChangeGroup.Kind>
    @Shell private var shell

    private var changes: [PlasticFileChange] { shell.plastic.changes[repoPath] ?? [] }
    private var selectedCount: Int { shell.plastic.selectedFiles[repoPath]?.count ?? 0 }
    /// Git'in Changes daraltmasıyla ortak (`LayoutStore`).
    private var isCollapsed: Bool { shell.layout.isSourceControlChangesCollapsed }

    var body: some View {
        VStack(spacing: 0) {
            composer
                .padding(.horizontal, Theme.Spacing.md)
            // `trailing:` etiketi ZORUNLU: etiketsiz trailing closure ilk closure
            // parametresi olan `onToggle`a bağlanıyordu — düğme hiç çizilmiyor,
            // başlık tıklanabilir görünüyordu (release build uyarısı bunu yakaladı).
            SectionHeader(
                title: "Changes",
                count: changes.isEmpty ? nil : .warning(changes.count),
                disclosure: .leading,
                isExpanded: !isCollapsed,
                contentPadding: Theme.Spacing.md,
                onToggle: { shell.layout.toggleSourceControlChangesCollapsed() },
                trailing: { selectAllButton }
            )
            if isCollapsed {
                Spacer(minLength: 0)
            } else {
                changeList
            }
        }
    }

    /// Filtre + gruplu liste. Gruplama yalnız liste açıkken hesaplanır.
    private var changeList: some View {
        let groups = shell.plastic.changeGroups(repoPath, query: query)
        return VStack(spacing: 0) {
            if !changes.isEmpty {
                ToolsSearchField("Filter by name or path…", text: $query, accessibilityLabel: "Filter changes by name or path")
                    .padding(.horizontal, Theme.Spacing.md)
                    .padding(.bottom, Theme.Spacing.sm)
            }
            ScrollView {
                LazyVStack(spacing: 0) {
                    placeholder(groupsAreEmpty: groups.isEmpty)
                    ForEach(groups) { group in
                        groupHeader(group)
                        if !collapsedGroups.contains(group.kind) {
                            ForEach(group.items) { change in changeRow(change) }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var selectAllButton: some View {
        if !changes.isEmpty {
            Button(selectedCount == changes.count ? "Deselect All" : "Select All") {
                shell.plastic.toggleSelectAll(repoPath)
            }
            .buttonStyle(.plain)
            .font(Theme.Typography.ui(.caption))
            .foregroundStyle(Theme.textSecondary)
        }
    }

    @ViewBuilder
    private func placeholder(groupsAreEmpty: Bool) -> some View {
        if !shell.plastic.isStatusLoaded(repoPath) {
            ToolsLoadingRow()
        } else if changes.isEmpty {
            EmptyStatePlaceholder("No changes — workspace clean", density: .inline)
        } else if groupsAreEmpty {
            EmptyStatePlaceholder("No items match “\(query)”", density: .inline)
        }
    }

    // MARK: - Composer

    private var composer: some View {
        VStack(spacing: Theme.Spacing.md) {
            CommitMessageField(
                placeholder: "Comment",
                text: Binding(
                    get: { shell.plastic.checkinMessage(for: repoPath) },
                    set: { shell.plastic.setCheckinMessage($0, for: repoPath) }
                ),
                isGenerating: shell.commitAssistant.isGenerating(repoPath),
                canGenerate: selectedCount > 0,
                onGenerate: {
                    let path = repoPath
                    Task { await shell.generatePlasticCheckinMessage(path) }
                }
            )
            checkinButton
        }
        .padding(.bottom, Theme.Spacing.sm)
    }

    /// Sabit yükseklikli (`Row.control`) checkin butonu — Git'teki Commit
    /// butonuyla aynı geometri; bölünmüş menü yok (seçim eylemleri başlıkta).
    private var checkinButton: some View {
        let canCheckin = shell.plastic.canCheckin(repoPath)
        return Button {
            Task { await shell.plastic.checkin(repoPath) }
        } label: {
            Label(
                shell.plastic.isCheckingIn ? "Checking in…" : "Check in (\(selectedCount))",
                systemImage: shell.plastic.isCheckingIn ? "hourglass" : "checkmark"
            )
            .font(Theme.Typography.ui(.body, weight: .medium))
            .frame(maxWidth: .infinity)
            .frame(height: Theme.Row.control)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!canCheckin)
        .foregroundStyle(canCheckin ? Theme.textPrimary : Theme.textMuted)
        .background(Theme.bgElevated)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.md))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.md)
                .stroke(Theme.border, lineWidth: Theme.Stroke.hairline)
        )
        .help("Check in selected items as one changeset")
    }

    // MARK: - Grup başlığı

    /// Plastic GUI grup satırı: `› [☑] [C] Changed items - 12 of 13 items selected`.
    /// Kutu üç durumlu (hepsi / kısmi / hiçbiri); tıklama grubun tamamını çevirir.
    private func groupHeader(_ group: PlasticChangeGroup) -> some View {
        let color = Theme.fileChangeColor(for: group.kind.representativeStatus)
        let isCollapsed = collapsedGroups.contains(group.kind)
        let title = group.kind.title
        return HoverReader { hovering in
            HStack(spacing: Theme.Spacing.sm) {
                Button { toggleCollapsed(group.kind) } label: {
                    Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                        .font(Theme.Typography.ui(.caption, weight: .bold))
                        .foregroundStyle(Theme.textMuted)
                        .frame(width: Theme.Spacing.lg)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(isCollapsed ? "Expand \(title)" : "Collapse \(title)")
                .accessibilityLabel(isCollapsed ? "Expand \(title)" : "Collapse \(title)")
                Button { shell.plastic.toggleSelection(repoPath, paths: group.paths) } label: {
                    Image(systemName: Self.selectionSymbol(group))
                        .foregroundStyle(Theme.textSecondary)
                }
                .buttonStyle(.plain)
                .help(group.isFullySelected ? "Deselect all \(title.lowercased())" : "Select all \(title.lowercased())")
                .accessibilityLabel(group.isFullySelected ? "Deselect all \(title.lowercased())" : "Select all \(title.lowercased())")
                .accessibilityValue("\(group.selectedCount) of \(group.items.count) selected")
                Badge(text: group.kind.badgeLetter, color: color, size: .caption, weight: .bold)
                    .accessibilityHidden(true)
                Text("\(title) - \(group.selectedCount) of \(group.items.count) items selected")
                    .font(Theme.Typography.ui(.body, weight: .medium))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Theme.Spacing.md)
            .frame(height: Theme.Row.control)
            // Grup başlığı hover'dan bağımsız yükseltilmiş zemin alır: dosya
            // satırlarından hiyerarşi olarak ayrılsın (genişlik maliyeti yok).
            .background(hovering ? Theme.border : Theme.bgElevated)
            .contentShape(Rectangle())
            .contextMenu { groupContextMenu(group) }
        }
    }

    private static func selectionSymbol(_ group: PlasticChangeGroup) -> String {
        if group.isFullySelected { return "checkmark.square.fill" }
        return group.isPartiallySelected ? "minus.square.fill" : "square"
    }

    private func toggleCollapsed(_ kind: PlasticChangeGroup.Kind) {
        collapsedGroups = collapsedGroups.contains(kind)
            ? collapsedGroups.subtracting([kind])
            : collapsedGroups.union([kind])
    }

    @ViewBuilder
    private func groupContextMenu(_ group: PlasticChangeGroup) -> some View {
        Button(group.isFullySelected ? "Deselect All in Group" : "Select All in Group") {
            shell.plastic.toggleSelection(repoPath, paths: group.paths)
        }
        Divider()
        bulkUndoMenuItems
    }

    // MARK: - Dosya satırı

    private func changeRow(_ change: PlasticFileChange) -> some View {
        let color = Theme.fileChangeColor(for: change.status)
        let name = (change.path as NSString).lastPathComponent
        let isSelected = shell.plastic.isSelected(repoPath, path: change.path)
        return HoverReader { hovering in
            HStack(spacing: Theme.Spacing.sm) {
                Button { shell.plastic.toggleFile(repoPath, path: change.path) } label: {
                    Image(systemName: isSelected ? "checkmark.square.fill" : "square")
                        .foregroundStyle(Theme.textSecondary)
                }
                .buttonStyle(.plain)
                .help("Include \(change.path) in check-in")
                .accessibilityLabel("Include \(change.path) in check-in")
                .accessibilityValue(isSelected ? "included" : "excluded")
                Button {
                    if change.status != .deleted { shell.presentFile(change.path, in: repoPath) }
                } label: {
                    HStack(spacing: Theme.Spacing.sm) {
                        FileKindIcon(kind: FileKind.classify(name: name, isFolder: false, isExpanded: false))
                        // Ad önce yer alır (layoutPriority): daralan alanı yol kısaltır, ad değil.
                        Text(name).foregroundStyle(color).lineLimit(1).layoutPriority(1)
                        Text((change.path as NSString).deletingLastPathComponent)
                            .font(Theme.Typography.ui(.caption))
                            .foregroundStyle(Theme.textMuted).lineLimit(1).truncationMode(.head)
                        Spacer(minLength: 0)
                        // Durum harfi YOK: grup başlığı zaten söylüyor; kazanılan
                        // genişlik yola kalır (renk adda sürer).
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("\(change.path) (\(change.status.badgeText))")
                .accessibilityLabel("\(change.path), \(change.status.accessibilityName)")
                .contextMenu { changeContextMenu(change) }
            }
            .font(Theme.Typography.ui(.body))
            .padding(.leading, Self.fileRowIndent)
            .padding(.trailing, Theme.Spacing.md)
            .frame(height: Theme.Row.compact)
            .background(hovering ? Theme.bgElevated : .clear)
            // Girinti kılavuzu: grup chevron'unun merkezinden inen hairline —
            // dosya/grup ayrımını genişlik harcamadan gösterir.
            .overlay(alignment: .leading) {
                Rectangle()
                    .fill(Theme.border)
                    .frame(width: Theme.Stroke.hairline)
                    .padding(.leading, Self.indentGuideOffset)
            }
        }
    }

    /// Private (kontrolsüz) öğede `cm undo` etkisizdir → çöpe taşıma sunulur;
    /// diğerlerinde Undo Changes yerel değişikliği atar (geri alınamaz, Plastic
    /// uyarısı) — bu yüzden `.destructive` rol. Seçim birden fazlaysa toplu
    /// undo ve çalışma alanı geneli "Undo Unchanged" de sunulur.
    @ViewBuilder
    private func changeContextMenu(_ change: PlasticFileChange) -> some View {
        if change.status != .deleted {
            Button("Open File") { shell.presentFile(change.path, in: repoPath) }
        }
        Divider()
        Button("Copy Path") {
            ToolsPasteboard.copy(URL(fileURLWithPath: repoPath).appendingPathComponent(change.path).path)
        }
        Button("Copy Relative Path") { ToolsPasteboard.copy(change.path) }
        if change.status != .deleted {
            Button("Reveal in Finder") { shell.reveal(change.path, in: repoPath) }
        }
        Divider()
        if change.status == .untracked {
            Button("Move to Trash", role: .destructive) { shell.trash(change.path, in: repoPath) }
        } else {
            Button("Undo Changes", role: .destructive) {
                let path = change.path
                Task { await shell.plastic.undo(repoPath, path: path) }
            }
        }
        bulkUndoMenuItems
    }

    /// Seçili öğeler için toplu eylemler — hem satır hem grup menüsünde.
    @ViewBuilder
    private var bulkUndoMenuItems: some View {
        let selectedUndoable = shell.plastic.selectedUndoableCount(repoPath)
        if selectedUndoable > 0 {
            Button("Undo Changes of \(selectedUndoable) Selected Item\(selectedUndoable == 1 ? "" : "s")", role: .destructive) {
                Task { await shell.plastic.undoSelected(repoPath) }
            }
        }
        Button("Undo Unchanged Checkouts") {
            Task { await shell.plastic.undoUnchanged(repoPath) }
        }
        .help("Release checked-out files whose content did not change (whole workspace)")
    }

    /// Dosya satırı girintisi: grup chevron'u (md + lg) + iki küçük adım —
    /// kutu grubun kutusundan belirgin içeride durur ama yol alanı korunur.
    /// `var`: `let` ilk erişimdeki arayüz ölçeğinde donar, zoom'u atlardı
    /// (karar 61).
    private static var fileRowIndent: CGFloat {
        Theme.Spacing.md + Theme.Spacing.lg + Theme.Spacing.sm + Theme.Spacing.xs
    }
    /// Kılavuz çizgi chevron'un ortasından iner.
    private static var indentGuideOffset: CGFloat { Theme.Spacing.md + Theme.Spacing.lg / 2 }
}
