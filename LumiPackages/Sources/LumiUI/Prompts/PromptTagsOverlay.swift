import LumiKit
import LumiState
import SwiftUI

/// Etiket kümesi düzenleyicisi (karar 152).
///
/// Küme kullanıcınındır — her etiket bir ad ve haiku'ya ne zaman uyduğunu
/// söyleyen bir açıklama taşır; oyuna/projeye özel etiketler böyle tanımlanır.
/// `Suggest with Haiku` filtrede görünen prompt'lardan 5–15 etiketlik bir taslak
/// çıkarır; `Save`'e basılana kadar hiçbir şey kaydedilmez.
public struct PromptTagsOverlay: View {
    let store: PromptLibraryStore

    @State private var draft: [PromptTag] = []
    @State private var focus = ""
    @State private var isSuggesting = false
    @State private var errorText: String?

    public init(store: PromptLibraryStore) {
        self.store = store
    }

    private static var panelWidth: CGFloat { Theme.scaled(760) }
    private static var panelHeight: CGFloat { Theme.scaled(620) }
    private static var nameWidth: CGFloat { Theme.scaled(200) }

    private var canAdd: Bool { draft.count < PromptTagRules.maximumCount }

    public var body: some View {
        ModalOverlay(onDismiss: close) {
            Panel(variant: .modal) {
                VStack(spacing: 0) {
                    header
                    Rectangle().fill(Theme.border).frame(height: Theme.Stroke.hairline)
                    suggestion
                    Rectangle().fill(Theme.border).frame(height: Theme.Stroke.hairline)
                    tagList
                    Rectangle().fill(Theme.border).frame(height: Theme.Stroke.hairline)
                    footer
                }
            }
            .frame(width: Self.panelWidth, height: Self.panelHeight)
        }
        .onAppear { draft = store.settings.tags }
    }

    private func close() {
        store.isTagEditorPresented = false
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                Text("Prompt Tags")
                    .font(Theme.Typography.mono(.headline, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                Text("Haiku tags each prompt with one to three of these. \(PromptTagRules.minimumSuggested)–\(PromptTagRules.maximumCount) tags work best.")
                    .font(Theme.Typography.labelMono)
                    .foregroundStyle(Theme.textMuted)
            }
            Spacer()
            IconButton(systemName: "xmark", label: "Close", side: Theme.scaled(28), cornerRadius: Theme.Radius.md, action: close)
        }
        .padding(Theme.Spacing.xl)
    }

    // MARK: - Öneri

    private var suggestion: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.md) {
            HStack(spacing: Theme.Spacing.md) {
                LumiTextInput(
                    text: $focus,
                    placeholder: "Optional focus — e.g. \"word-puzzle: blockers, level design, UI polish\""
                )
                if isSuggesting {
                    ProgressView().controlSize(.small)
                }
                LumiActionButton(title: "Suggest with Haiku") { suggest() }
                    .disabled(isSuggesting || store.isEmpty)
            }
            Text(errorText ?? "Reads a sample of the prompts in the current filter and replaces the list below with a draft.")
                .font(Theme.Typography.labelMono)
                .foregroundStyle(errorText == nil ? Theme.textMuted : Theme.error)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(Theme.Spacing.xl)
    }

    private func suggest() {
        isSuggesting = true
        errorText = nil
        Task {
            do {
                draft = try await store.suggestTags(focus: focus)
            } catch {
                errorText = error.localizedDescription
            }
            isSuggesting = false
        }
    }

    // MARK: - Liste

    private var tagList: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                if draft.isEmpty {
                    EmptyStatePlaceholder("No tags yet — add your own or ask Haiku for a draft.")
                }
                ForEach($draft) { $tag in
                    HStack(spacing: Theme.Spacing.md) {
                        LumiTextInput(text: $tag.name, placeholder: "tag-name", width: Self.nameWidth)
                        LumiTextInput(text: $tag.detail, placeholder: "When does this tag apply?")
                        IconButton(systemName: "minus.circle", label: "Remove tag", size: .body, weight: .regular, role: .destructive) {
                            draft.removeAll { $0.id == tag.id }
                        }
                    }
                }
                Button {
                    draft.append(PromptTag(name: ""))
                } label: {
                    Label("Add Tag", systemImage: "plus")
                        .font(Theme.Typography.labelMono)
                }
                .buttonStyle(HoverButtonStyle(foreground: Theme.accentPrimary))
                .disabled(!canAdd)
            }
            .padding(Theme.Spacing.xl)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var footer: some View {
        HStack(spacing: Theme.Spacing.md) {
            Text("\(draft.count) / \(PromptTagRules.maximumCount) tags")
                .font(Theme.Typography.mono(.caption))
                .foregroundStyle(Theme.textMuted)
                .monospacedDigit()
            Spacer()
            LumiActionButton(title: "Cancel", action: close)
            LumiActionButton(title: "Save", kind: .primary) {
                store.saveTags(draft)
                close()
            }
        }
        .padding(Theme.Spacing.xl)
    }
}
