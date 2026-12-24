import LumiKit
import SwiftUI

/// Ardışık araç çağrılarının tek soluk satırı (karar 192, Claude desktop app'in
/// `Read  1.png ›` satırı): son çağrının adı + kısa argümanı ve kaç adım
/// olduğu. Tık çağrıların listesini açar (ad + argüman; hatalılar işaretli).
/// Listede bir çağrıya tık onun tam girdisini (Bash'te komutun tamamı) ve
/// çıktısını açar (karar 196); arka planda başlatılan shell durumuyla
/// rozetlenir. Araç sonucundaki görseller satırın altında kendiliğinden açık durur.
struct TerminalChatToolRow: View {
    let entry: TerminalChatEntry

    @State private var isExpanded: Bool
    /// Girdisi + çıktısı açık çağrılar.
    @State private var openCalls: Set<String>

    /// `startsExpanded`: liste ve bütün çağrıların ayrıntısı açık başlar (önizleme).
    init(entry: TerminalChatEntry, startsExpanded: Bool = false) {
        self.entry = entry
        _isExpanded = State(initialValue: startsExpanded)
        _openCalls = State(initialValue: startsExpanded ? Set(entry.tools.map(\.id)) : [])
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            summary
            if isExpanded {
                callList
            }
            if !entry.images.isEmpty {
                TerminalChatImageGrid(
                    images: entry.images,
                    maxWidth: Theme.Chat.toolImageWidth,
                    maxHeight: Theme.Chat.toolImageHeight
                )
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var hasError: Bool { entry.tools.contains(where: \.isError) }

    private var summary: some View {
        HoverReader { isHovering in
            Button {
                withAnimation(Theme.Motion.standardEase) { isExpanded.toggle() }
            } label: {
                HStack(spacing: Theme.Spacing.sm) {
                    if let title = TerminalChatToolSummary.groupTitle(entry.tools) {
                        Text(title.name)
                            .font(Theme.Chat.meta.weight(.medium))
                            .foregroundStyle(isHovering ? Theme.Chat.textSecondary : Theme.Chat.textMuted)
                        if !title.label.isEmpty {
                            Text(title.label)
                                .font(Theme.Chat.meta)
                                .foregroundStyle(Theme.Chat.textMuted)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        if title.steps > 1 {
                            Text("· \(title.steps) steps")
                                .font(Theme.Chat.meta)
                                .foregroundStyle(Theme.Chat.textMuted)
                                .fixedSize()
                        }
                    }
                    if hasError {
                        Image(systemName: "exclamationmark.circle")
                            .font(Theme.Chat.caption)
                            .foregroundStyle(Theme.Chat.error)
                            .accessibilityLabel("A step failed")
                    }
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(Theme.Typography.ui(.caption, weight: .semibold))
                        .foregroundStyle(Theme.Chat.textMuted)
                }
                .padding(.vertical, Theme.Spacing.xxs)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .accessibilityLabel(isExpanded ? "Hide tool steps" : "Show tool steps")
    }

    private var callList: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            ForEach(entry.tools) { call in
                VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                    callLine(call)
                    if openCalls.contains(call.id) {
                        TerminalChatToolDetail(call: call)
                    }
                }
            }
        }
        .padding(.leading, Theme.Spacing.md)
        .overlay(alignment: .leading) {
            Rectangle().fill(Theme.Chat.divider).frame(width: Theme.Stroke.hairline)
        }
    }

    private func callLine(_ call: TerminalChatToolCall) -> some View {
        Button {
            guard call.hasDetail else { return }
            if openCalls.contains(call.id) { openCalls.remove(call.id) } else { openCalls.insert(call.id) }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.sm) {
                Image(systemName: call.isError ? "xmark.circle" : "circle.fill")
                    .font(Theme.Typography.ui(call.isError ? .caption : .micro))
                    .foregroundStyle(call.isError ? Theme.Chat.error : Theme.Chat.textMuted)
                    .accessibilityLabel(call.isError ? "Failed" : "Done")
                Text(call.name)
                    .font(Theme.Chat.meta.weight(.medium))
                    .foregroundStyle(Theme.Chat.textSecondary)
                Text(call.label)
                    .font(Theme.Typography.mono(.label))
                    .foregroundStyle(Theme.Chat.textMuted)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let shell = call.shell {
                    TerminalChatShellBadge(shell: shell)
                }
                if let diff = call.diff {
                    HStack(spacing: Theme.Spacing.xs) {
                        Text("+\(diff.additions)").foregroundStyle(Theme.success)
                        Text("−\(diff.deletions)").foregroundStyle(Theme.error)
                    }
                    .font(Theme.Typography.mono(.label))
                    .fixedSize()
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(diff.additions) added, \(diff.deletions) removed")
                }
                if call.hasDetail {
                    Image(systemName: openCalls.contains(call.id) ? "chevron.down" : "chevron.right")
                        .font(Theme.Typography.ui(.micro, weight: .semibold))
                        .foregroundStyle(Theme.Chat.textMuted)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint(call.hasDetail ? "Show input and output" : "")
    }
}

/// Açılan araç çağrısı: tam girdi + çıktı, mono; uzun çıktı katlanır.
private struct TerminalChatToolDetail: View {
    let call: TerminalChatToolCall

    @State private var showsFullOutput = false

    private var output: String { call.output ?? "" }
    private var isLongOutput: Bool {
        output.split(whereSeparator: \.isNewline).count > Theme.Chat.outputCollapsedLines
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            if let diff = call.diff {
                TerminalChatDiffView(diff: diff, path: call.detail)
            } else {
                inputAndOutput
            }
        }
        .padding(.leading, Theme.Spacing.lg)
        .padding(.bottom, Theme.Spacing.xs)
        .environment(\.iconButtonTint, TerminalChatPalette.iconTint)
    }

    @ViewBuilder
    private var inputAndOutput: some View {
        Group {
            if !call.detail.isEmpty {
                block(call.detail, color: Theme.Chat.codeChipText, lineLimit: nil)
                    .overlay(alignment: .topTrailing) {
                        CopyIconButton(text: call.detail, label: "Copy input")
                            .padding(Theme.Spacing.xs)
                    }
            }
            if !output.isEmpty {
                block(
                    output,
                    color: call.isError ? Theme.Chat.error : Theme.Chat.textSecondary,
                    lineLimit: showsFullOutput ? nil : Theme.Chat.outputCollapsedLines
                )
                if isLongOutput {
                    TerminalChatDisclosureLink(isExpanded: $showsFullOutput, more: "Show all output", less: "Show less")
                }
            } else if call.output == nil {
                Text("No result yet")
                    .font(Theme.Chat.caption)
                    .foregroundStyle(Theme.Chat.textMuted)
            }
        }
    }

    private func block(_ text: String, color: Color, lineLimit: Int?) -> some View {
        Text(text)
            .font(Theme.Typography.mono(.label))
            .foregroundStyle(color)
            .lineLimit(lineLimit)
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
            .padding(Theme.Spacing.md)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.Chat.codeBlock, in: RoundedRectangle(cornerRadius: Theme.Radius.lg))
    }
}

/// Arka planda başlatılan shell'in durumu: `background · running`.
struct TerminalChatShellBadge: View {
    let shell: TerminalChatShellRun

    var body: some View {
        HStack(spacing: Theme.Spacing.xs) {
            if shell.status == .running {
                LumiSpinner(size: .caption, color: Theme.Chat.textSecondary, label: "Running in background")
            }
            Text(text)
                .font(Theme.Chat.caption)
                .foregroundStyle(color)
                .lineLimit(1)
                .fixedSize()
        }
        .padding(.horizontal, Theme.Spacing.sm)
        .padding(.vertical, Theme.Spacing.xxxs)
        .background(Theme.Chat.hover, in: Capsule())
        .help(shell.summary ?? text)
    }

    private var text: String {
        switch shell.status {
        case .running: "background · running"
        case .completed: "background · done"
        case .failed: "background · failed"
        case .stopped: "background · stopped"
        }
    }

    private var color: Color {
        switch shell.status {
        case .running: Theme.Chat.textSecondary
        case .completed: Theme.Chat.success
        case .failed: Theme.Chat.error
        case .stopped: Theme.Chat.textMuted
        }
    }
}
