import LumiKit
import LumiState
import SwiftUI

public extension OverlayID {
    /// Karar 152: etiket kümesi düzenleyicisi ve toplu silme onayı.
    static let promptTags = OverlayID("promptTags")
    static let promptDeletion = OverlayID("promptDeletion")
    /// Karar 153: sohbet silme onayı.
    static let promptChatDeletion = OverlayID("promptChatDeletion")
}

/// Prompts route'unun gövdesi (karar 152, karar 153): iki sekme.
///
/// `Prompts` — kullanıcının Claude'a yazdığı prompt'ların kütüphanesi (yakalama,
/// toplu yükleme, filtreler, silme, haiku ile etiketleme). `Chats` — o
/// prompt'ların okunduğu Claude sohbetleri (transcript dosyaları); buradan
/// silmek sohbeti diskten kaldırır. Son seçilen sekme hatırlanır.
public struct PromptsScreen: View {
    let store: PromptLibraryStore
    let chats: PromptChatStore

    public init(store: PromptLibraryStore, chats: PromptChatStore) {
        self.store = store
        self.chats = chats
    }

    private static var tabSwitchWidth: CGFloat { Theme.scaled(190) }

    public var body: some View {
        Group {
            if store.isLoaded {
                VStack(spacing: 0) {
                    tabBar
                    Rectangle().fill(Theme.border).frame(height: Theme.Stroke.hairline)
                    switch store.settings.selectedTab {
                    case .prompts: promptsTab
                    case .chats: PromptChatsView(store: chats)
                    }
                }
            } else {
                // Seçili sekme ayarlarla birlikte gelir; yüklenmeden çizmek
                // yanlış sekmeyi bir an gösterirdi.
                ProgressView()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.bgDeep)
        .task { await store.load() }
    }

    private var tabBar: some View {
        HStack {
            SegmentedModeSwitch(
                options: PromptLibraryTab.allCases,
                selection: Binding(
                    get: { store.settings.selectedTab },
                    set: { store.selectTab($0) }
                ),
                title: \.title,
                accessibilityLabel: "Section"
            )
            .frame(width: Self.tabSwitchWidth)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Theme.Spacing.xl)
        .padding(.vertical, Theme.Spacing.md)
        .background(Theme.bgSurface)
    }

    @ViewBuilder
    private var promptsTab: some View {
        if store.isEmpty {
            PromptsEmptyState(store: store)
        } else {
            PromptsHeaderBar(store: store)
            Rectangle().fill(Theme.border).frame(height: Theme.Stroke.hairline)
            PromptListView(store: store)
        }
    }
}

/// Kütüphane boşken: ne olduğunu anlatan metin, `Load All My Prompts` ve
/// yakalama anahtarı.
struct PromptsEmptyState: View {
    let store: PromptLibraryStore

    private static var textWidth: CGFloat { Theme.scaled(460) }

    var body: some View {
        VStack(spacing: Theme.Spacing.xl) {
            Image(systemName: TasksPanelSection.prompts.icon)
                .font(Theme.Typography.ui(.hero, weight: .light))
                .foregroundStyle(Theme.accentPrimary)
                .accessibilityHidden(true)
            Text("Every prompt you write, in one place")
                .font(Theme.Typography.mono(.headline, weight: .semibold))
                .foregroundStyle(Theme.textPrimary)
            Text("Load the prompts you have already written from all your Claude projects, and turn capture on to keep collecting the ones you send from Lumi's Claude terminals. Each prompt keeps its date, project and model, and Haiku can tag them by kind of request.")
                .font(Theme.Typography.bodyMono)
                .foregroundStyle(Theme.textSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: Self.textWidth)
            if let progress = store.importProgress {
                PromptImportStatus(progress: progress) { store.cancelImport() }
            } else {
                LumiActionButton(title: "Load All My Prompts", kind: .primary) { store.importAll() }
            }
            PromptCaptureToggle(store: store)
        }
        .padding(Theme.Spacing.xxxl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Yakalama anahtarı + durumu. Hook'lar kapalıyken yakalama çalışamaz; anahtar
/// bunu söyler.
struct PromptCaptureToggle: View {
    let store: PromptLibraryStore

    @Shell private var shell

    private var hooksEnabled: Bool { shell.settings.current.agentHooksEnabled }

    private var status: String {
        guard store.settings.captureEnabled else { return "Capture off" }
        return hooksEnabled ? "Capturing prompts from Lumi's Claude terminals" : "Agent hooks are off — turn them on in Settings ▸ Terminal"
    }

    var body: some View {
        HStack(spacing: Theme.Spacing.md) {
            LumiToggleSwitch(
                isOn: Binding(
                    get: { store.settings.captureEnabled },
                    set: { store.setCaptureEnabled($0) }
                ),
                label: "Capture prompts"
            )
            Text(status)
                .font(Theme.Typography.labelMono)
                .foregroundStyle(store.settings.captureEnabled && !hooksEnabled ? Theme.warning : Theme.textMuted)
                .lineLimit(1)
        }
        .help("When on, every prompt you send to Claude in a Lumi terminal is added to this list")
    }
}

/// Toplu yüklemenin ilerlemesi + durdurma.
struct PromptImportStatus: View {
    let progress: PromptImportProgress
    let onCancel: () -> Void

    var body: some View {
        HStack(spacing: Theme.Spacing.md) {
            ProgressView().controlSize(.small)
            Text(text)
                .font(Theme.Typography.labelMono)
                .foregroundStyle(Theme.textSecondary)
                .monospacedDigit()
            Button("Stop", action: onCancel)
                .buttonStyle(HoverButtonStyle(foreground: Theme.textMuted))
                .font(Theme.Typography.labelMono)
        }
    }

    private var text: String {
        guard progress.filesTotal > 0 else { return "Looking for transcripts…" }
        return "Reading \(progress.filesDone)/\(progress.filesTotal) sessions · \(progress.promptsFound.formatted()) prompts"
    }
}

/// Toplu silme onayı.
public struct PromptDeletionDialog: View {
    let store: PromptLibraryStore

    public init(store: PromptLibraryStore) {
        self.store = store
    }

    public var body: some View {
        if let deletion = store.pendingDeletion {
            ConfirmDialog(
                icon: "trash",
                iconColor: Theme.error,
                title: title(deletion),
                message: message(deletion),
                cancel: .init(title: "Cancel") { store.pendingDeletion = nil },
                actions: [.init(title: "Delete", kind: .destructive) { store.confirmDeletion() }]
            )
        }
    }

    private func title(_ deletion: PromptLibraryStore.Deletion) -> String {
        switch deletion {
        case .visible(let count): "Delete \(count.formatted()) shown prompts?"
        case .all(let count): "Delete all \(count.formatted()) prompts?"
        }
    }

    private func message(_ deletion: PromptLibraryStore.Deletion) -> String {
        switch deletion {
        case .visible:
            "The prompts matching the current filter are removed from the library and stay out when you load prompts again. Claude's own transcripts are not touched."
        case .all:
            "The library is emptied. Claude's own transcripts are not touched, so Load All Prompts can bring everything back."
        }
    }
}
