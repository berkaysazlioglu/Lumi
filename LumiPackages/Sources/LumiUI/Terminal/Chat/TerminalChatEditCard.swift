import LumiKit
import SwiftUI

/// Tek dosyanın düzenlemesi (karar 214): simge, `Edited parser.ts  +12 -3`,
/// sağda farkı kopyala; tık farkı açar. Dosya adına tık dosyayı açar.
struct TerminalChatEditCard: View {
    let change: TerminalChatFileChange
    let disclosureKey: String
    var startsOpen = false

    var body: some View {
        TerminalChatDisclosure(key: disclosureKey, startsOpen: startsOpen) { isOpen in
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: Theme.Spacing.md) {
                    header(isOpen)
                    if let diff = change.diff {
                        TerminalChatCopyButton(text: Self.patchText(diff), label: "Copy diff")
                            .environment(\.iconButtonTint, TerminalChatPalette.iconTint)
                    }
                }
                if isOpen.wrappedValue, let diff = change.diff {
                    TerminalChatScrollBox(maxHeight: Theme.Chat.diffMaxHeight) {
                        TerminalChatDiffLines(diff: diff, path: change.path)
                    }
                    .chatCodeBox()
                    .padding(.leading, Theme.Chat.textIndent)
                    .padding(.top, Theme.Spacing.xs)
                    .transition(.opacity)
                }
            }
            .padding(.vertical, Theme.Spacing.xs)
        }
    }

    private func header(_ isOpen: Binding<Bool>) -> some View {
        TerminalChatRowButton(isOpen: isOpen, isEnabled: change.diff != nil) { isHovering in
            HStack(spacing: Theme.Spacing.sm) {
                TerminalChatRowIcon(systemName: change.kind.iconName)
                HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.sm) {
                    Text(change.kind.verb)
                    if let previous = change.previousPath {
                        Text((previous as NSString).lastPathComponent).strikethrough().lineLimit(1).help(previous)
                        Text("→").accessibilityLabel("to")
                    }
                    TerminalChatFileTarget(path: change.path, isEnabled: change.kind != .deleted)
                    TerminalChatDiffCounts(additions: change.additions, deletions: change.deletions)
                    if change.diff?.isTruncated == true {
                        Text("Diff truncated").font(Theme.Chat.meta)
                    }
                }
                .font(Theme.Chat.body)
                .foregroundStyle(Theme.Chat.textMuted)
                if change.diff != nil {
                    TerminalChatChevron(isOpen: isOpen.wrappedValue, isVisible: isHovering)
                        .foregroundStyle(Theme.Chat.textMuted)
                }
                Spacer(minLength: 0)
            }
            .frame(minHeight: Theme.Chat.lineRowHeight)
            .background(
                isHovering && change.diff != nil ? Theme.Chat.rowHover : .clear,
                in: RoundedRectangle(cornerRadius: Theme.Chat.rowRadius)
            )
        }
    }

    /// Kopyalanan yama: işaretli satırlar, hunk'lar arasında `⋯`.
    static func patchText(_ diff: TerminalChatDiff) -> String {
        diff.hunks.map { hunk in
            hunk.lines.map { line in
                switch line.kind {
                case .addition: "+" + line.text
                case .deletion: "-" + line.text
                case .context: " " + line.text
                }
            }.joined(separator: "\n")
        }.joined(separator: "\n⋯\n")
    }
}

extension TerminalChatFileChange.Kind {
    var iconName: String {
        switch self {
        case .added: "doc.badge.plus"
        case .deleted: "trash"
        case .edited, .renamed: "doc.text"
        }
    }

    var verb: String {
        switch self {
        case .added: "Added"
        case .edited: "Edited"
        case .deleted: "Deleted"
        case .renamed: "Renamed"
        }
    }
}

/// Satırdaki dosya adı: tık dosyayı Lumi viewer'ında açar, hover'da altı çizilir.
struct TerminalChatFileTarget: View {
    let path: String
    var isEnabled = true
    var color: Color = Theme.Chat.textPrimary

    @Environment(\.openURL) private var openURL

    var body: some View {
        HoverReader { isHovering in
            Text((path as NSString).lastPathComponent)
                .underline(isHovering && isEnabled)
                .foregroundStyle(isHovering && isEnabled ? Theme.Chat.textStrong : color)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(path)
                .onTapGesture(perform: open)
                .allowsHitTesting(isEnabled)
                .accessibilityAddTraits(isEnabled ? .isLink : [])
        }
    }

    private func open() {
        openURL(URL(fileURLWithPath: path))
    }
}
