import LumiKit
import LumiState
import SwiftUI

/// Settings ▸ Agent ▸ DeepSeek (karar 54): Claude Code CLI'ını DeepSeek'in
/// Anthropic uyumlu API'sine yönlendiren env dosyasının kurulumu. Anahtar
/// yalnız env dosyasında durur (0600); Lumi config'ine yazılmaz.
struct DeepSeekSettingsSection: View {
    @Shell private var shell

    private var deepSeek: DeepSeekStore { shell.deepSeek }

    var body: some View {
        SettingsSection(title: "DeepSeek", icon: "sparkles") {
            InfoCard(
                "Setup writes an env file that points the Claude Code CLI at DeepSeek's "
                    + "Anthropic-compatible API. Your Anthropic subscription is never overridden: "
                    + "only terminals started with \"New DeepSeek\" source that file, plain "
                    + "\"New Claude\" keeps using your Anthropic account."
            )
            .padding(.bottom, Theme.Spacing.xxl)
            LumiField(
                title: "API Key",
                hint: "Kept only in \(pathHint) with 0600 permissions — never in Lumi's config"
            ) {
                LumiTextInput(
                    text: Binding(
                        get: { deepSeek.apiKeyDraft },
                        set: { deepSeek.apiKeyDraft = $0 }
                    ),
                    placeholder: "sk-…",
                    isSecure: true,
                    onSubmit: install
                )
                .accessibilityLabel("DeepSeek API key")
            }
            LumiField(
                title: "Setup",
                hint: "Writes the env file; DeepSeek terminals that are already running are not affected",
                isLast: true
            ) {
                VStack(alignment: .leading, spacing: Theme.Spacing.lg) {
                    HStack(spacing: Theme.Spacing.md) {
                        LumiBrowseButton(
                            icon: "sparkles",
                            label: deepSeek.isInstalled ? "Update DeepSeek Setup" : "DeepSeek Setup",
                            action: install
                        )
                        .settingsEnabled(deepSeek.canInstall)
                        if deepSeek.isInstalled {
                            LumiBrowseButton(icon: "trash", label: "Remove", action: remove)
                                .settingsEnabled(!deepSeek.isBusy)
                        }
                    }
                    SettingsStatusLine(
                        icon: deepSeek.isInstalled ? "checkmark.circle" : "circle.dashed",
                        tint: deepSeek.isInstalled ? Theme.accentCyan : Theme.textMuted,
                        text: statusText
                    )
                }
            }
        }
        // Env dosyası Lumi dışında da değişebilir (elle düzenleme, silme):
        // bölüm her görünüşünde diskteki hâli okunur.
        .task { await deepSeek.load() }
    }

    private var statusText: String {
        if deepSeek.isInstalled {
            return deepSeek.hasUnsavedKey
                ? "Configured — the key in the field is not saved yet"
                : "Configured · \(pathHint)"
        }
        // Alan dolu ama kurulum butonu pasifse sebebi söylenir; yoksa buton
        // açıklamasız kilitli dururdu.
        return deepSeek.isDraftKeyRejected
            ? "This key can't be used — it contains spaces, quotes, $ or \\"
            : "Not configured"
    }

    /// Yol henüz okunmadıysa konvansiyonel gösterim.
    private var pathHint: String {
        deepSeek.envFilePath ?? "~/\(DeepSeekEnvironment.directoryName)/\(DeepSeekEnvironment.fileName)"
    }

    private func install() {
        Task { await deepSeek.install() }
    }

    private func remove() {
        Task { await deepSeek.remove() }
    }
}
