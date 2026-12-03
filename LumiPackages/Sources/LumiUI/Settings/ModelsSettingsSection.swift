import LumiKit
import LumiState
import SwiftUI

/// Settings ▸ Agent ▸ Models (karar 177): Claude Code'u Anthropic-uyumlu başka
/// bir sunucuya (yerel Ollama, DeepSeek, …) yönlendiren kayıtlar. Her kayıt bir
/// env dosyasıdır (0600) ve `New <ad>` satırı olur; anahtar Lumi config'ine
/// yazılmaz.
struct ModelsSettingsSection: View {
    @Shell private var shell

    private var store: CustomModelStore { shell.customModels }

    var body: some View {
        SettingsSection(title: "Models", icon: "server.rack") {
            InfoCard(
                "Run Claude Code on another Anthropic-compatible server — a local Ollama, DeepSeek "
                    + "or any other. Each model gets its own \"New …\" row in the New Claude dropdown. "
                    + "Your Anthropic subscription is never overridden: only those terminals use the "
                    + "model's env file, plain \"New Claude\" keeps your Anthropic account."
            )
            .padding(.bottom, Theme.Spacing.xxl)
            if !store.models.isEmpty {
                VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                    ForEach(store.models) { model in row(model) }
                }
                .padding(.bottom, Theme.Spacing.lg)
            }
            if let editor = store.editor {
                ModelEditor(store: store, editor: editor)
            } else {
                addRow
            }
        }
        // Env dosyaları Lumi dışında da değişebilir: bölüm her görünüşünde
        // diskteki hâli okunur.
        .task { await store.load() }
    }

    private var addRow: some View {
        HStack(spacing: Theme.Spacing.md) {
            ForEach(CustomModelPreset.allCases) { preset in
                LumiBrowseButton(icon: "plus", label: "Add \(preset.displayName)") {
                    store.beginAdding(preset)
                }
                .settingsEnabled(!store.isBusy)
            }
            Spacer(minLength: 0)
        }
    }

    private func row(_ model: CustomModel) -> some View {
        let isEditing = store.editor?.envFilePath == model.envFilePath
        return HStack(spacing: Theme.Spacing.md) {
            VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                Text(model.name)
                    .font(Theme.Typography.mono(.body, weight: .medium))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                Text(model.summary)
                    .font(Theme.Typography.labelMono)
                    .foregroundStyle(Theme.textMuted)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(model.envFilePath)
            }
            Spacer(minLength: 0)
            HStack(spacing: Theme.Spacing.xs) {
                IconButton(systemName: "pencil", label: "Edit \(model.name)") {
                    store.beginEditing(model)
                }
                IconButton(systemName: "trash", label: "Remove \(model.name)", role: .destructive) {
                    Task { await store.delete(model) }
                }
            }
            .disabled(store.isBusy)
        }
        .padding(.horizontal, Theme.Spacing.lg)
        .padding(.vertical, Theme.Spacing.md)
        .background(isEditing ? Theme.accentPrimary.opacity(0.08) : Theme.bgElevated)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.md))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.md)
                .stroke(isEditing ? Theme.accentPrimary.opacity(0.35) : Theme.border, lineWidth: Theme.Stroke.hairline)
        )
    }
}

/// Yeni ya da düzenlenen kaydın formu; taslak store'da tutulur.
private struct ModelEditor: View {
    let store: CustomModelStore
    let editor: CustomModelStore.Editor

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            LumiField(title: "Name", hint: "Shown as \"New \(displayName)\" in the dropdown") {
                input(\.name, placeholder: "Qwen (local)", label: "Model name")
            }
            LumiField(title: "Server URL", hint: "The Anthropic-compatible endpoint (ANTHROPIC_BASE_URL)") {
                input(\.baseURL, placeholder: "http://localhost:11434", label: "Server URL")
            }
            LumiField(title: "API Key", hint: "Optional for local servers. Kept only in the model's env file (0600)") {
                input(\.apiKey, placeholder: "sk-…", label: "API key", isSecure: true)
            }
            LumiField(title: "Model", hint: "The model id the server expects") {
                input(\.model, placeholder: editor.preset?.modelPlaceholder ?? "model-name", label: "Model")
            }
            LumiField(
                title: "Fast Model",
                hint: "Optional — used for subagents and quick tasks; empty uses the model above",
                isLast: true
            ) {
                input(\.fastModel, placeholder: "same as Model", label: "Fast model")
            }
            actions.padding(.top, Theme.Spacing.xxl)
        }
        .padding(Theme.Spacing.lg)
        .background(Theme.bgElevated)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.md))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.md)
                .stroke(Theme.border, lineWidth: Theme.Stroke.hairline)
        )
    }

    private var displayName: String {
        let name = editor.draft.name.trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? "…" : name
    }

    private var actions: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.lg) {
            HStack(spacing: Theme.Spacing.md) {
                LumiBrowseButton(icon: "checkmark", label: editor.isNew ? "Add Model" : "Save", action: save)
                    .settingsEnabled(store.canSave)
                LumiBrowseButton(icon: "xmark", label: "Cancel") { store.cancelEditing() }
                    .settingsEnabled(!store.isBusy)
            }
            SettingsStatusLine(
                icon: store.editorProblem == nil ? "checkmark.circle" : "exclamationmark.circle",
                tint: store.editorProblem == nil ? Theme.accentCyan : Theme.textMuted,
                text: store.editorProblem ?? "Ready — terminals that are already running are not affected"
            )
        }
    }

    private func input(
        _ field: WritableKeyPath<CustomModelDefinition, String>,
        placeholder: String,
        label: String,
        isSecure: Bool = false
    ) -> some View {
        LumiTextInput(
            text: Binding(
                get: { store.editor?.draft[keyPath: field] ?? "" },
                set: { store.editor?.draft[keyPath: field] = $0 }
            ),
            placeholder: placeholder,
            isSecure: isSecure,
            onSubmit: save
        )
        .accessibilityLabel(label)
    }

    private func save() {
        Task { await store.saveEditor() }
    }
}
