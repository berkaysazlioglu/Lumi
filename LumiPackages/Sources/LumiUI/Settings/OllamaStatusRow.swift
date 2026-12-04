import LumiKit
import LumiState
import SwiftUI

/// Settings ▸ Agent ▸ Ollama'nın durum satırı (karar 178 + 184): çalışıyor;
/// durdu — Lumi'nin kullandığı kurulumla (uygulama ya da CLI); kurulu değil —
/// `Install Ollama` + elle kurulum sayfası; kuruluyor — ilerleme + iptal.
struct OllamaStatusRow: View {
    let store: OllamaStore
    let openDownloadPage: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            HStack(spacing: Theme.Spacing.md) { line }
            if let progress = store.installProgress {
                OllamaProgressBar(fraction: progress.fraction, caption: Self.caption(progress), label: "Install progress")
            } else if let installation = store.status.installation {
                Text("Using \(installation.summary)")
                    .font(Theme.Typography.labelMono)
                    .foregroundStyle(Theme.textMuted)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(installation.path)
            }
        }
    }

    @ViewBuilder private var line: some View {
        switch store.status {
        case .unknown:
            LumiSpinner(size: .caption, label: "Checking Ollama")
            Text("Checking Ollama…").font(Theme.Typography.labelMono).foregroundStyle(Theme.textMuted)
        case .running(let version):
            SettingsStatusLine(icon: "checkmark.circle", tint: Theme.success, text: "Ollama \(version) is running")
        case .stopped(.some):
            SettingsStatusLine(icon: "pause.circle", tint: Theme.textMuted, text: "Ollama is not running")
            Spacer(minLength: 0)
            if store.isStarting {
                LumiSpinner(size: .caption, label: "Starting Ollama")
            }
            LumiBrowseButton(icon: "play.fill", label: "Start Ollama") {
                Task { await store.start() }
            }
            .settingsEnabled(!store.isStarting)
        case .stopped(.none):
            if store.isInstalling {
                SettingsStatusLine(icon: "arrow.down.circle", tint: Theme.textMuted, text: "Installing Ollama")
                Spacer(minLength: 0)
                LumiBrowseButton(icon: "xmark", label: "Cancel") { store.cancelInstall() }
            } else {
                SettingsStatusLine(icon: "pause.circle", tint: Theme.textMuted, text: "Ollama is not installed")
                Spacer(minLength: 0)
                IconButton(systemName: "arrow.up.right.square", label: "Open the Ollama download page", action: openDownloadPage)
                LumiBrowseButton(icon: "arrow.down.circle", label: "Install Ollama") { store.install() }
            }
        }
    }

    private static func caption(_ progress: OllamaInstallProgress) -> String {
        guard let fraction = progress.fraction else { return progress.stageTitle }
        let done = OllamaSettingsSection.bytes(progress.completedBytes)
        let total = OllamaSettingsSection.bytes(progress.totalBytes)
        return "\(progress.stageTitle) \(Int(fraction * 100))% · \(done) of \(total)"
    }
}
