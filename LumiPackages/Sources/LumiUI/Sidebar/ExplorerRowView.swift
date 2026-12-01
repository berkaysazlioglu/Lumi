import LumiKit
import SwiftUI

/// Explorer'ın tek dosya/klasör satırı.
///
/// `ExplorerView`'dan ayrıldı: satırın kendi hover'ı, sürüklemesi ve altı
/// öğelik bağlam menüsü var; liste mantığıyla (arama, seçim, klavye) aynı
/// dosyada durunca ikisi de okunmaz oluyordu.
///
/// Renk kuralı: İKON türü söyler (`Theme.fileColor`), İSİM git durumunu söyler
/// (`Theme.fileChangeColor`). Önce ikisi de aynı rengi paylaşıyordu, bu yüzden
/// bir dosyanın türü mü yoksa değiştiği mi vurgulanıyor ayırt edilemiyordu.
struct ExplorerRowView: View {
    let repoPath: String
    let row: FileTreeRows.Row
    let isSelected: Bool
    let status: FileChangeStatus?
    let onSelect: () -> Void
    let onOpen: () -> Void
    let onPresent: () -> Void
    let onEdit: (_ kind: ExplorerEditPrompt.Kind, _ path: String, _ name: String) -> Void
    @Shell private var shell

    private var kind: FileKind {
        FileKind.classify(name: row.name, isFolder: row.type == .folder, isExpanded: row.isExpanded)
    }

    private var nameColor: Color {
        if let status { return Theme.fileChangeColor(for: status) }
        return row.isIgnored ? Theme.textMuted : Theme.textPrimary
    }

    var body: some View {
        HoverReader { hovering in
            HStack(spacing: Theme.Spacing.sm) {
                chevron
                FileKindIcon(kind: kind)
                Text(row.name)
                    .font(Theme.Typography.ui(.body))
                    .italic(row.isIgnored)
                    .foregroundStyle(nameColor)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 0)
                badge
            }
            .padding(.leading, CGFloat(row.level) * Theme.Spacing.xl + Theme.Spacing.md)
            .padding(.trailing, Theme.Spacing.md)
            .frame(height: Theme.Row.compact)
            .background(background(hovering: hovering))
            .contentShape(Rectangle())
            // Tek tık ANINDA çalışır: `onTapGesture(count: 2)` önce gelince
            // SwiftUI tek tıkı çift tık süresi dolana dek bekletiyor, klasör
            // açma/seçim gecikmeli hissettiriyordu. Çift tık eşzamanlı ek
            // jesttir — ilk tık zaten seçmiştir, ikincisi dosyayı açar.
            .onTapGesture { onSelect(); if row.type == .folder { onOpen() } }
            .simultaneousGesture(TapGesture(count: 2).onEnded {
                if row.type == .file { onPresent() }
            })
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(accessibilityLabel)
            .accessibilityAction { onOpen() }
            .help(row.path)
            .onDrag { NSItemProvider(object: fileURL as NSURL) }
            .contextMenu { menu }
        }
    }

    @ViewBuilder
    private var chevron: some View {
        if row.type == .folder {
            Image(systemName: row.isExpanded ? "chevron.down" : "chevron.right")
                .font(Theme.Typography.ui(.caption))
                .foregroundStyle(Theme.textMuted)
                .frame(width: Theme.Spacing.lg)
                .accessibilityHidden(true)
        } else {
            Color.clear.frame(width: Theme.Spacing.lg, height: Theme.Spacing.xxs)
        }
    }

    @ViewBuilder
    private var badge: some View {
        if let status {
            Text(status.badgeText)
                .font(Theme.Typography.ui(.caption, weight: .medium))
                .foregroundStyle(Theme.fileChangeColor(for: status))
        } else if row.isIgnored {
            Text("I")
                .font(Theme.Typography.ui(.caption))
                .foregroundStyle(Theme.textMuted)
        }
    }

    @ViewBuilder
    private var menu: some View {
        if row.type == .file {
            Button("Open") { onPresent() }
            if status != nil { Button("Open Changes") { shell.presentDiff(row.path, in: repoPath) } }
        }
        if row.type == .folder {
            Button("New File…") { onEdit(.newFile, row.path, "") }
            Button("New Folder…") { onEdit(.newFolder, row.path, "") }
        }
        Button("Rename…") { onEdit(.rename, row.path, row.name) }
        Divider()
        Button("Copy Path") { ToolsPasteboard.copy(fileURL.path) }
        Button("Copy Relative Path") { ToolsPasteboard.copy(row.path) }
        Button("Reveal in Finder") { shell.reveal(row.path, in: repoPath) }
        Divider()
        Button("Move to Trash", role: .destructive) { shell.trash(row.path, in: repoPath) }
    }

    private var fileURL: URL {
        URL(fileURLWithPath: repoPath).appendingPathComponent(row.path)
    }

    private var accessibilityLabel: String {
        var parts = [row.name]
        if row.type == .folder { parts.append(row.isExpanded ? "folder, expanded" : "folder, collapsed") }
        if let status { parts.append(status.accessibilityName) } else if row.isIgnored { parts.append("ignored") }
        return parts.joined(separator: ", ")
    }

    private func background(hovering: Bool) -> Color {
        if isSelected { return Theme.accentPrimary.opacity(Self.selectionOpacity) }
        return hovering ? Theme.bgElevated : .clear
    }

    private static let selectionOpacity = 0.15
}
