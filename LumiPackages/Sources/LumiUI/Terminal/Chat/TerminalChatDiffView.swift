import LumiKit
import SwiftUI

/// Bir düzenlemenin birleşik farkı (karar 211): dosya adı, `+N −M` ve satırlar.
/// Renkler Source Control ile ortaktır (`Theme.diffForeground`).
struct TerminalChatDiffView: View {
    let diff: TerminalChatDiff
    /// Tam yol; başlıkta dosya adı, ipucunda yolun tamamı.
    let path: String

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Theme.Spacing.sm) {
                Text((path as NSString).lastPathComponent)
                    .foregroundStyle(Theme.Chat.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(path)
                Text("+\(diff.additions)").foregroundStyle(Theme.success)
                Text("−\(diff.deletions)").foregroundStyle(Theme.error)
                Spacer(minLength: 0)
            }
            .font(Theme.Typography.mono(.label, weight: .medium))
            .padding(.horizontal, Theme.Spacing.md)
            .padding(.vertical, Theme.Spacing.xs)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\((path as NSString).lastPathComponent): \(diff.additions) added, \(diff.deletions) removed")
            Rectangle().fill(Theme.Chat.divider).frame(height: Theme.Stroke.hairline)
            ForEach(Array(diff.hunks.enumerated()), id: \.offset) { index, hunk in
                if index > 0 {
                    Rectangle().fill(Theme.Chat.divider).frame(height: Theme.Stroke.hairline)
                }
                ForEach(Array(hunk.lines.enumerated()), id: \.offset) { _, line in
                    row(line)
                }
            }
            if diff.isTruncated {
                Text("Only the first \(TerminalChatDiff.lineLimit) lines are shown")
                    .font(Theme.Chat.caption)
                    .foregroundStyle(Theme.Chat.textMuted)
                    .padding(Theme.Spacing.md)
            }
        }
        // Son satırın zemini yuvarlak köşeye değmez.
        .padding(.bottom, Theme.Spacing.md)
        .background(Theme.Chat.codeBlock, in: RoundedRectangle(cornerRadius: Theme.Radius.lg))
    }

    private var hasNumbers: Bool {
        diff.hunks.contains { $0.lines.contains { $0.newLineNumber != nil || $0.oldLineNumber != nil } }
    }

    private func row(_ line: DiffLine) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.sm) {
            if hasNumbers {
                Text((line.newLineNumber ?? line.oldLineNumber).map(String.init) ?? "")
                    .foregroundStyle(Theme.Chat.textMuted)
                    .frame(width: Theme.Chat.diffGutterWidth, alignment: .trailing)
            }
            Text(marker(line.kind))
                .foregroundStyle(line.kind == .context ? Theme.Chat.textMuted : Theme.diffForeground(for: line.kind))
            Text(line.text.isEmpty ? " " : line.text)
                .foregroundStyle(line.kind == .context ? Theme.Chat.textSecondary : Theme.diffForeground(for: line.kind))
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            Spacer(minLength: 0)
        }
        .font(Theme.Typography.mono(.label))
        .padding(.horizontal, Theme.Spacing.md)
        .background(Theme.diffBackground(for: line.kind), in: Rectangle())
    }

    private func marker(_ kind: DiffLine.Kind) -> String {
        switch kind {
        case .context: " "
        case .addition: "+"
        case .deletion: "−"
        }
    }
}
