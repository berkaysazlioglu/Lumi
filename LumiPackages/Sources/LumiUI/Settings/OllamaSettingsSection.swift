import LumiKit
import LumiState
import SwiftUI

/// Settings ▸ Agent ▸ Ollama (karar 178): yerel sunucunun durumu, Qwen
/// modellerini indirme, RAM'deki modeli boşaltma. Durum yalnız bölüm
/// görünürken sorulur; Lumi Ollama'yı kendiliğinden başlatmaz.
struct OllamaSettingsSection: View {
    @Shell private var shell

    private var models: CustomModelStore { shell.customModels }
    private var store: OllamaStore { models.ollama }

    var body: some View {
        SettingsSection(title: "Ollama", icon: "shippingbox") {
            InfoCard(
                "Download models to run on this Mac. A downloaded model gets its own \"New …\" row in "
                    + "the New Claude dropdown. It loads into memory on your first message and leaves on "
                    + "its own after 5 idle minutes — Unload frees the memory right away."
            )
            .padding(.bottom, Theme.Spacing.xxl)
            statusRow.padding(.bottom, Theme.Spacing.lg)
            if store.status.isRunning {
                content
            }
        }
        .task { await store.watch() }
    }

    // MARK: - Durum

    @ViewBuilder private var statusRow: some View {
        HStack(spacing: Theme.Spacing.md) {
            switch store.status {
            case .unknown:
                LumiSpinner(size: .caption, label: "Checking Ollama")
                Text("Checking Ollama…").font(Theme.Typography.labelMono).foregroundStyle(Theme.textMuted)
            case .running(let version):
                SettingsStatusLine(icon: "checkmark.circle", tint: Theme.success, text: "Ollama \(version) is running")
            case .stopped(let isInstalled):
                SettingsStatusLine(
                    icon: "pause.circle",
                    tint: Theme.textMuted,
                    text: isInstalled ? "Ollama is not running" : "Ollama is not installed"
                )
                Spacer(minLength: 0)
                if isInstalled {
                    if store.isStarting {
                        LumiSpinner(size: .caption, label: "Starting Ollama")
                    }
                    LumiBrowseButton(icon: "play.fill", label: "Start Ollama") {
                        Task { await store.start() }
                    }
                    .settingsEnabled(!store.isStarting)
                } else {
                    LumiBrowseButton(icon: "arrow.up.right.square", label: "Get Ollama") {
                        shell.actions.openURL(Self.downloadURL)
                    }
                }
            }
        }
    }

    private static let downloadURL = URL(string: "https://ollama.com/download")!

    // MARK: - İçerik

    @ViewBuilder private var content: some View {
        if !store.loaded.isEmpty {
            group("In Memory") {
                ForEach(store.loaded) { model in loadedRow(model) }
            }
        }
        if !store.installed.isEmpty {
            group("Downloaded") {
                ForEach(store.installed) { model in installedRow(model) }
            }
        }
        group("Download") {
            ForEach(OllamaCatalogEntry.qwen) { entry in catalogRow(entry) }
            ForEach(customDownloads, id: \.self) { tag in
                OllamaDownloadRow(store: store, tag: tag, title: tag, detail: nil, downloadBytes: nil)
            }
            OllamaTagField(store: store)
        }
    }

    /// Listede olmayan, serbest adla başlatılmış indirmeler.
    private var customDownloads: [String] {
        store.downloadOrder.filter { tag in
            !OllamaCatalogEntry.qwen.contains { OllamaStore.sameModel($0.tag, tag) }
        }
    }

    private func group<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            Text(title.uppercased())
                .font(Theme.Typography.labelMono)
                .foregroundStyle(Theme.textMuted)
                .accessibilityAddTraits(.isHeader)
            content()
        }
        .padding(.bottom, Theme.Spacing.xl)
    }

    private func loadedRow(_ model: OllamaLoadedModel) -> some View {
        OllamaRowCard {
            OllamaRowText(title: model.name, detail: "\(Self.bytes(model.sizeBytes)) in memory")
            Spacer(minLength: 0)
            LumiBrowseButton(icon: "eject", label: "Unload") {
                Task { await store.unload(model.name) }
            }
            .settingsEnabled(!store.busyModels.contains(model.name))
        }
    }

    private func installedRow(_ model: OllamaInstalledModel) -> some View {
        let record = models.ollamaRecord(for: model.name)
        return OllamaRowCard {
            OllamaRowText(
                title: model.name,
                detail: record.map { "\(Self.bytes(model.sizeBytes)) · New \($0.name)" } ?? Self.bytes(model.sizeBytes)
            )
            Spacer(minLength: 0)
            if record == nil {
                LumiBrowseButton(icon: "plus", label: "Use") {
                    Task { await models.addOllamaRecord(for: model.name) }
                }
            }
            OllamaDeleteButton(name: model.name) {
                Task { await store.delete(model.name) }
            }
            .settingsEnabled(!store.busyModels.contains(model.name))
        }
    }

    @ViewBuilder private func catalogRow(_ entry: OllamaCatalogEntry) -> some View {
        if !store.isInstalled(entry.tag) {
            OllamaDownloadRow(
                store: store, tag: entry.tag, title: entry.title,
                detail: "\(entry.tag) · \(entry.summary)", downloadBytes: entry.downloadBytes
            )
        }
    }

    static func bytes(_ value: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: value, countStyle: .file)
    }
}

// MARK: - Satırlar

private struct OllamaRowCard<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        HStack(spacing: Theme.Spacing.md, content: content)
            .padding(.horizontal, Theme.Spacing.lg)
            .padding(.vertical, Theme.Spacing.md)
            .background(Theme.bgElevated)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.md))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Radius.md)
                    .stroke(Theme.border, lineWidth: Theme.Stroke.hairline)
            )
    }
}

private struct OllamaRowText: View {
    let title: String
    let detail: String?
    var detailTint: Color = Theme.textMuted

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
            Text(title)
                .font(Theme.Typography.mono(.body, weight: .medium))
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(1)
            if let detail {
                Text(detail)
                    .font(Theme.Typography.labelMono)
                    .foregroundStyle(detailTint)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(detail)
            }
        }
    }
}

/// İndirilebilir model: boyut + RAM uyarısı, indirirken ilerleme + iptal.
private struct OllamaDownloadRow: View {
    let store: OllamaStore
    let tag: String
    let title: String
    let detail: String?
    let downloadBytes: Int64?

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            HStack(spacing: Theme.Spacing.md) {
                OllamaRowText(title: title, detail: subtitle, detailTint: isTooLarge ? Theme.warning : Theme.textMuted)
                Spacer(minLength: 0)
                if store.isDownloading(tag) {
                    LumiBrowseButton(icon: "xmark", label: "Cancel") { store.cancelDownload(tag) }
                } else {
                    LumiBrowseButton(icon: "arrow.down.circle", label: sizeLabel) { store.download(tag) }
                }
            }
            if let progress = store.downloads[tag] {
                OllamaProgressBar(progress: progress)
            }
        }
        .padding(.horizontal, Theme.Spacing.lg)
        .padding(.vertical, Theme.Spacing.md)
        .background(Theme.bgElevated)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.md))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.md)
                .stroke(Theme.border, lineWidth: Theme.Stroke.hairline)
        )
    }

    private var isTooLarge: Bool {
        downloadBytes.map(store.exceedsMemory) ?? false
    }

    private var subtitle: String? {
        guard isTooLarge else { return detail }
        let memory = OllamaSettingsSection.bytes(store.physicalMemoryBytes)
        return "Needs more memory than this Mac comfortably has (\(memory)) — it may run very slowly"
    }

    private var sizeLabel: String {
        downloadBytes.map { "Download · \(OllamaSettingsSection.bytes($0))" } ?? "Download"
    }
}

private struct OllamaProgressBar: View {
    let progress: OllamaPullProgress

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.border)
                    Capsule()
                        .fill(Theme.accentPrimary)
                        .frame(width: proxy.size.width * (progress.fraction ?? 0))
                }
            }
            .frame(height: Theme.Spacing.xs)
            Text(caption)
                .font(Theme.Typography.labelMono)
                .foregroundStyle(Theme.textMuted)
                .lineLimit(1)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Download progress")
        .accessibilityValue(caption)
    }

    private var caption: String {
        guard let fraction = progress.fraction else { return progress.status }
        let done = OllamaSettingsSection.bytes(progress.completedBytes)
        let total = OllamaSettingsSection.bytes(progress.totalBytes)
        return "\(Int(fraction * 100))% · \(done) of \(total)"
    }
}

/// Silme iki adımlıdır: ilk tık "Delete?" olur, 3 sn içinde ikinci tık siler
/// — on gigabaytlık bir indirmeyi tek yanlış tıkla kaybetmemek için.
private struct OllamaDeleteButton: View {
    static let confirmWindow: Duration = .seconds(3)

    let name: String
    let action: () -> Void
    @State private var isArmed = false

    var body: some View {
        if isArmed {
            LumiBrowseButton(icon: "trash", label: "Delete?") {
                isArmed = false
                action()
            }
            .foregroundStyle(Theme.error)
            .task {
                try? await Task.sleep(for: Self.confirmWindow)
                isArmed = false
            }
        } else {
            IconButton(systemName: "trash", label: "Delete \(name)", role: .destructive) { isArmed = true }
        }
    }
}

/// Listede olmayan bir modeli adıyla indirme (`qwen3.5:27b` gibi).
private struct OllamaTagField: View {
    let store: OllamaStore
    @State private var tag = ""

    var body: some View {
        HStack(spacing: Theme.Spacing.md) {
            LumiTextInput(text: $tag, placeholder: "Other model, e.g. qwen3.5:27b", onSubmit: download)
                .accessibilityLabel("Model name to download")
            LumiBrowseButton(icon: "arrow.down.circle", label: "Download", action: download)
                .settingsEnabled(isValid)
        }
    }

    private var trimmed: String { tag.trimmingCharacters(in: .whitespaces) }

    /// Ollama model adı: harf, rakam, `.`, `-`, `_`, `:`, `/`.
    private var isValid: Bool {
        !trimmed.isEmpty && trimmed.allSatisfy { $0.isLetter || $0.isNumber || ".-_:/".contains($0) }
    }

    private func download() {
        guard isValid else { return }
        store.download(trimmed)
        tag = ""
    }
}
