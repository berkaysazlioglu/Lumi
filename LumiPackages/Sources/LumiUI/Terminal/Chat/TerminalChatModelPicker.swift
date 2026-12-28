import LumiKit
import LumiState
import SwiftUI

/// Model çipi: `Opus 5.6  High · Fast ⌄`. Tık modelleri, effort kaydırıcısını
/// ve hızlı modu açar; seçimden sonra açık kalır.
struct TerminalChatModelPill: View {
    let state: TerminalChatModelState
    let agentName: String
    /// Seçilmiş, ajanın henüz bildirmediği değerler.
    let pickedModelID: String?
    let pickedEffortID: String?
    var isCompact = false
    let onPickModel: (String) -> Void
    let onPickEffort: (String) -> Void
    let onToggleFast: () -> Void
    let onClose: () -> Void

    @State private var isOpen = false

    var body: some View {
        // İkinci tık kapatır (popover düğmelerinin ortak davranışı).
        Button { isOpen.toggle() } label: {
            HStack(spacing: Theme.Spacing.xs) {
                Text(title)
                    .foregroundStyle(Theme.Chat.textPrimary)
                    .truncationMode(.tail)
                if !isCompact, let detail {
                    Text(detail).foregroundStyle(Theme.Chat.textMuted).layoutPriority(1)
                }
                Image(systemName: "chevron.down")
                    .font(Theme.Chat.Dock.chevron)
                    .foregroundStyle(Theme.Chat.textMuted)
                    .accessibilityHidden(true)
            }
            .font(Theme.Chat.Dock.control)
            .lineLimit(1)
            .padding(.horizontal, Theme.Spacing.md)
            .frame(maxWidth: Theme.Chat.Dock.modelPillWidth)
            .frame(height: Theme.Chat.Dock.chipHeight)
            .fixedSize()
        }
        .buttonStyle(HoverButtonStyle(
            foreground: Theme.Chat.textPrimary,
            hoverForeground: Theme.Chat.textStrong,
            background: .clear,
            hoverBackground: Theme.Chat.hover,
            cornerRadius: Theme.Radius.lg
        ))
        .help(help)
        .accessibilityLabel("Model: \([title, detail].compactMap { $0 }.joined(separator: ", "))")
        .popover(isPresented: $isOpen, arrowEdge: .top) {
            TerminalChatModelPanel(
                state: state, pickedModelID: pickedModelID, pickedEffortID: pickedEffortID,
                onPickModel: { onPickModel($0); closeIfNeeded() }, onPickEffort: onPickEffort, onToggleFast: onToggleFast
            )
        }
        .onChange(of: isOpen) { _, open in if !open { onClose() } }
    }

    /// Terminalde tamamlanan seçim paneli kapatır: kullanıcı oraya bakacak.
    private func closeIfNeeded() {
        if state.opensTerminal { isOpen = false }
    }

    private var title: String {
        if let pickedModelID, let model = state.models.first(where: { $0.id == pickedModelID }) { return model.title }
        return state.modelTitle ?? agentName
    }

    private var detail: String? {
        let effort = state.efforts.first { $0.id == pickedEffortID ?? state.currentEffortID }?.title
        let parts = [effort, state.isFast == true ? "Fast" : nil].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private var help: String {
        var lines = [[title, detail].compactMap { $0 }.joined(separator: " · ")]
        if pickedModelID != nil || pickedEffortID != nil { lines.append("Sent to \(agentName) — not confirmed yet") }
        if !state.isEnabled { lines.append("Can be changed when \(agentName) is idle") }
        return lines.joined(separator: "\n")
    }
}

/// Model paneli: (çoksa) arama, modeller, effort kaydırıcısı, `Fast`.
struct TerminalChatModelPanel: View {
    let state: TerminalChatModelState
    let pickedModelID: String?
    let pickedEffortID: String?
    let onPickModel: (String) -> Void
    let onPickEffort: (String) -> Void
    let onToggleFast: () -> Void

    @State private var query = ""

    private var matches: [TerminalChatOption] { Self.matches(query, in: state.models) }

    static func matches(_ query: String, in models: [TerminalChatOption]) -> [TerminalChatOption] {
        let needle = query.trimmingCharacters(in: .whitespaces)
        guard !needle.isEmpty else { return models }
        return models.filter { $0.title.localizedCaseInsensitiveContains(needle) || $0.id.localizedCaseInsensitiveContains(needle) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if state.models.count > Theme.Chat.Dock.modelSearchThreshold {
                search
                line
            }
            models
            if state.opensTerminal { note("Picking a model opens the picker in the terminal.") }
            if !state.isEnabled { note("Available when the agent is idle.") }
            if !state.efforts.isEmpty || state.isFast != nil {
                line
                controls
            }
        }
        .frame(width: Theme.Chat.Dock.modelPopoverWidth)
        .background(Theme.Chat.popover)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Model and effort")
    }

    private var search: some View {
        HStack(spacing: Theme.Spacing.md) {
            Image(systemName: "magnifyingglass").foregroundStyle(Theme.Chat.textMuted).accessibilityHidden(true)
            TextField("", text: $query)
                .textFieldStyle(.plain)
                .labelsHidden()
                .chatPlaceholder("Search models…", isShown: query.isEmpty)
                .foregroundStyle(Theme.Chat.textStrong)
                .accessibilityLabel("Search models")
        }
        .font(Theme.Chat.body)
        .padding(.horizontal, Theme.Spacing.lg)
        .frame(height: Theme.Chat.Dock.pickerRowHeight)
    }

    private var models: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(matches) { model in
                    let isCurrent = model.id == pickedModelID ?? state.currentModelID
                    TerminalChatPopoverRow(isSelected: isCurrent, action: { onPickModel(model.id) }) {
                        HStack(spacing: Theme.Spacing.md) {
                            Text(model.title).foregroundStyle(Theme.Chat.textStrong).lineLimit(1)
                            Text(model.detail)
                                .font(Theme.Chat.Dock.control)
                                .foregroundStyle(Theme.Chat.textMuted)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                            TerminalChatPopoverCheck(isShown: isCurrent)
                        }
                    }
                }
                if matches.isEmpty { note("No models match your search.") }
            }
            .padding(Theme.Chat.Dock.popoverPadding)
        }
        .frame(maxHeight: Theme.Chat.Dock.modelListMaxHeight)
        .fixedSize(horizontal: false, vertical: true)
        .disabled(!state.isEnabled)
    }

    private var controls: some View {
        HStack(spacing: Theme.Spacing.lg) {
            if state.efforts.count > 1 {
                TerminalChatEffortSlider(
                    efforts: state.efforts, currentID: pickedEffortID ?? state.currentEffortID, onPick: onPickEffort
                )
            } else {
                Text("No effort levels")
                    .font(Theme.Chat.Dock.control)
                    .foregroundStyle(Theme.Chat.textMuted)
                Spacer(minLength: 0)
            }
            if let isFast = state.isFast { fastChip(isFast) }
        }
        .padding(.horizontal, Theme.Spacing.lg)
        .padding(.vertical, Theme.Spacing.lg)
        .disabled(!state.isEnabled)
        .opacity(state.isEnabled ? 1 : Theme.Interaction.disabledOpacity)
    }

    private func fastChip(_ isFast: Bool) -> some View {
        Button(action: onToggleFast) {
            HStack(spacing: Theme.Spacing.xs) {
                Image(systemName: isFast ? "bolt.fill" : "bolt").accessibilityHidden(true)
                Text("Fast")
            }
            .font(Theme.Chat.Dock.control)
            .padding(.horizontal, Theme.Spacing.md)
            .frame(height: Theme.Chat.Dock.chipHeight)
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Radius.lg)
                    .strokeBorder(isFast ? .clear : Theme.Chat.Dock.fieldBorder, lineWidth: Theme.Stroke.hairline)
            )
        }
        .buttonStyle(HoverButtonStyle(
            foreground: isFast ? Theme.Chat.textStrong : Theme.Chat.textSecondary,
            hoverForeground: Theme.Chat.textStrong,
            background: isFast ? Theme.Chat.hover : .clear,
            hoverBackground: Theme.Chat.hover,
            cornerRadius: Theme.Radius.lg
        ))
        .help(isFast ? "Turn off fast mode" : "Turn on fast mode")
        .accessibilityAddTraits(isFast ? .isSelected : [])
    }

    private var line: some View {
        Rectangle().fill(Theme.Chat.Dock.separator).frame(height: Theme.Stroke.hairline)
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(Theme.Chat.caption)
            .foregroundStyle(Theme.Chat.textMuted)
            .padding(.horizontal, Theme.Spacing.lg)
            .padding(.bottom, Theme.Spacing.md)
    }
}
