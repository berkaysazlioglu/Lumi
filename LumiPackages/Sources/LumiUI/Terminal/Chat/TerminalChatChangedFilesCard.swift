import LumiKit
import SwiftUI

/// Biten turun değiştirdiği dosyalar (karar 214): dosya başına ad, soluk dizin
/// ve sayaçlar; ok farkları yerinde açar, satıra tık dosyayı açar. Tek dosyada
/// kart yalnız o satırdır.
struct TerminalChatChangedFilesCard: View {
    let entry: TerminalChatEntry
    let files: TerminalChatChangedFiles

    @Environment(\.chatRowContext) private var context

    private var isSingle: Bool { files.files.count == 1 }

    var body: some View {
        TerminalChatDisclosure(key: TerminalChatRowKey.make(entry, "all")) { showsAll in
            let limit = showsAll.wrappedValue ? files.files.count : Theme.Chat.changedFilesLimit
            VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                if !isSingle { header }
                ForEach(files.files.prefix(limit)) { file in
                    TerminalChatChangedFileRow(
                        file: file,
                        shownPath: relative(file.path),
                        disclosureKey: TerminalChatRowKey.make(entry, file.path)
                    )
                }
                if files.files.count > limit {
                    TerminalChatGhostButton(title: "Show \(files.files.count - limit) more") { showsAll.wrappedValue = true }
                }
            }
        }
        .padding(.horizontal, isSingle ? Theme.Spacing.xs : Theme.Spacing.md)
        .padding(.vertical, isSingle ? Theme.Spacing.sm : Theme.Spacing.lg)
        .font(Theme.Chat.meta)
        .foregroundStyle(Theme.Chat.textMuted)
        .overlay {
            RoundedRectangle(cornerRadius: Theme.Chat.boxRadius)
                .strokeBorder(Theme.Chat.codeBorder, lineWidth: Theme.Stroke.hairline)
                .allowsHitTesting(false)
        }
    }

    private var header: some View {
        HStack(spacing: Theme.Spacing.sm) {
            Text("\(files.files.count) changed files")
            TerminalChatDiffCounts(additions: files.additions, deletions: files.deletions)
        }
        .padding(.horizontal, Theme.Spacing.sm)
        .padding(.bottom, Theme.Spacing.xxs)
    }

    /// Ajanlar dosyayı mutlak yolla yazar; sohbetin kendi dizini gürültüdür.
    private func relative(_ path: String) -> String {
        let root = context.workingDirectory + "/"
        return !context.workingDirectory.isEmpty && path.hasPrefix(root) ? String(path.dropFirst(root.count)) : path
    }
}

private struct TerminalChatChangedFileRow: View {
    let file: TerminalChatChangedFiles.File
    let shownPath: String
    let disclosureKey: String

    @Environment(\.openURL) private var openURL
    @Environment(\.chatReaderHold) private var readerHold
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var name: String { (file.path as NSString).lastPathComponent }
    private var directory: String { (shownPath as NSString).deletingLastPathComponent }

    var body: some View {
        TerminalChatDisclosure(key: disclosureKey) { isOpen in
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: Theme.Spacing.xxs) {
                    if file.kind == .deleted {
                        label(isHovering: false)
                    } else {
                        HoverReader { isHovering in
                            Button(action: open) { label(isHovering: isHovering) }.buttonStyle(.plain)
                        }
                    }
                    // Farkı olmayan satırda da yeri durur: sayaçlar aynı hizada kalır.
                    chevron(isOpen)
                        .opacity(file.diffs.isEmpty ? 0 : 1)
                        .disabled(file.diffs.isEmpty)
                        .accessibilityHidden(file.diffs.isEmpty)
                }
                if isOpen.wrappedValue {
                    ForEach(Array(file.diffs.enumerated()), id: \.offset) { index, diff in
                        TerminalChatEditCard(
                            change: TerminalChatFileChange(path: file.path, kind: file.kind, diff: diff),
                            disclosureKey: "\(disclosureKey):\(index)",
                            startsOpen: true
                        )
                    }
                    .padding(.leading, Theme.Spacing.sm)
                    .transition(.opacity)
                }
            }
        }
    }

    private func label(isHovering: Bool) -> some View {
        HStack(spacing: Theme.Spacing.sm) {
            FileKindIcon(kind: .classify(name: name, isFolder: false, isExpanded: false), size: Theme.Chat.metaSize)
            Text(name)
                .foregroundStyle(Theme.Chat.textPrimary)
                .lineLimit(1)
                .layoutPriority(1)
            Text(directory)
                .lineLimit(1)
                .truncationMode(.head)
            Spacer(minLength: Theme.Spacing.sm)
            if file.kind == .deleted { Text("Deleted") }
            TerminalChatDiffCounts(additions: file.additions, deletions: file.deletions)
        }
        .padding(.horizontal, Theme.Spacing.sm)
        .frame(height: Theme.Chat.rowHeight)
        .background(
            isHovering ? Theme.Chat.hover : .clear,
            in: RoundedRectangle(cornerRadius: Theme.Chat.rowRadius)
        )
        .contentShape(Rectangle())
        .help(file.path)
    }

    private func chevron(_ isOpen: Binding<Bool>) -> some View {
        Button {
            if !isOpen.wrappedValue { readerHold?.hold() }
            withAnimation(reduceMotion ? nil : Theme.Chat.disclosureOpen) { isOpen.wrappedValue.toggle() }
        } label: {
            TerminalChatChevron(isOpen: isOpen.wrappedValue)
                .frame(width: Theme.Chat.iconButtonSide, height: Theme.Chat.iconButtonSide)
        }
        .buttonStyle(HoverButtonStyle(
            foreground: Theme.Chat.textMuted, hoverForeground: Theme.Chat.hoverText,
            background: .clear, hoverBackground: Theme.Chat.hover, cornerRadius: Theme.Chat.rowRadius
        ))
        .accessibilityLabel(isOpen.wrappedValue ? "Hide diff: \(file.path)" : "Show diff: \(file.path)")
    }

    private func open() {
        openURL(URL(fileURLWithPath: file.path))
    }
}
