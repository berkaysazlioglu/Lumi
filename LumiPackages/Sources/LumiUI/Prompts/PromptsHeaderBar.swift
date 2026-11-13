import LumiKit
import LumiState
import SwiftUI

/// Prompts route'unun başlık şeridi (karar 152). Üst satır: yakalama anahtarı ve
/// eylemler (etiketleme, toplu yükleme, silme). Alt satır: arama + proje / model
/// / etiket filtreleri ve sayaç.
struct PromptsHeaderBar: View {
    @Bindable var store: PromptLibraryStore

    private static var searchWidth: CGFloat { Theme.scaled(240) }
    private static var projectWidth: CGFloat { Theme.scaled(180) }
    private static var modelWidth: CGFloat { Theme.scaled(150) }
    private static var tagWidth: CGFloat { Theme.scaled(170) }

    var body: some View {
        VStack(spacing: Theme.Spacing.md) {
            actions
            filters
        }
        .padding(.horizontal, Theme.Spacing.xl)
        .padding(.vertical, Theme.Spacing.md)
        .background(Theme.bgSurface)
    }

    // MARK: - Eylemler

    private var actions: some View {
        HStack(spacing: Theme.Spacing.md) {
            PromptCaptureToggle(store: store)
            Spacer(minLength: Theme.Spacing.md)
            if let tagging = store.tagging {
                taggingStatus(tagging)
            } else {
                TaskMenuButton(items: tagItems) {
                    Image(systemName: "sparkles").font(Theme.Typography.ui(.label)).accessibilityHidden(true)
                    Text("Tags").font(Theme.Typography.labelMono).lineLimit(1)
                }
            }
            if let progress = store.importProgress {
                PromptImportStatus(progress: progress) { store.cancelImport() }
            } else {
                LumiActionButton(title: "Load All Prompts") { store.importAll() }
                    .help("Find every prompt in all your Claude projects and add the ones missing here")
            }
            TaskMenuButton(items: deleteItems) {
                Image(systemName: "trash").font(Theme.Typography.ui(.label)).accessibilityHidden(true)
                Text("Delete").font(Theme.Typography.labelMono).lineLimit(1)
            }
        }
    }

    private func taggingStatus(_ tagging: PromptLibraryStore.TaggingProgress) -> some View {
        HStack(spacing: Theme.Spacing.md) {
            ProgressView().controlSize(.small)
            Text("Tagging \(tagging.done.formatted())/\(tagging.total.formatted())")
                .font(Theme.Typography.labelMono)
                .foregroundStyle(Theme.textSecondary)
                .monospacedDigit()
            Button("Stop") { store.cancelTagging() }
                .buttonStyle(HoverButtonStyle(foreground: Theme.textMuted))
                .font(Theme.Typography.labelMono)
        }
    }

    private func tagItems() -> [PopoverMenu.Item] {
        let untagged = store.untaggedVisibleCount
        let shown = store.visible.count
        let scope = store.filter.isActive ? "Shown" : "All"
        let hasTags = !store.settings.tags.isEmpty
        return [
            .section("Tag with Haiku"),
            .action("Tag Untagged (\(untagged.formatted()))", icon: "sparkles", isEnabled: hasTags && untagged > 0) {
                store.tagUntagged()
            },
            .action("Retag \(scope) (\(shown.formatted()))", icon: "arrow.triangle.2.circlepath", isEnabled: hasTags && shown > 0) {
                store.retagVisible()
            },
            .divider,
            .action(hasTags ? "Edit Tags…" : "Set Up Tags…", icon: "tag") { store.isTagEditorPresented = true },
        ]
    }

    private func deleteItems() -> [PopoverMenu.Item] {
        var items: [PopoverMenu.Item] = []
        if store.filter.isActive {
            items.append(.action(
                "Delete Shown (\(store.visible.count.formatted()))…", icon: "line.3.horizontal.decrease",
                isDestructive: true, isEnabled: !store.visible.isEmpty
            ) { store.requestDeleteVisible() })
        }
        items.append(.action("Delete All (\(store.records.count.formatted()))…", icon: "trash", isDestructive: true) {
            store.requestDeleteAll()
        })
        return items
    }

    // MARK: - Filtreler

    private var filters: some View {
        HStack(spacing: Theme.Spacing.md) {
            LumiTextInput(text: $store.filter.query, placeholder: "Search prompts", width: Self.searchWidth)
            LumiDropdown(options: projectOptions, selection: $store.filter.project, placeholder: "All Projects")
                .frame(width: Self.projectWidth)
            LumiDropdown(options: modelOptions, selection: $store.filter.model, placeholder: "All Models")
                .frame(width: Self.modelWidth)
            LumiDropdown(options: tagOptions, selection: $store.filter.tag, placeholder: "All Tags")
                .frame(width: Self.tagWidth)
            if store.filter.isActive {
                Button("Clear") { store.filter = PromptFilter() }
                    .buttonStyle(HoverButtonStyle(foreground: Theme.textMuted))
                    .font(Theme.Typography.labelMono)
            }
            Spacer(minLength: Theme.Spacing.md)
            Text(countText)
                .font(Theme.Typography.mono(.caption))
                .foregroundStyle(Theme.textMuted)
                .monospacedDigit()
                .lineLimit(1)
        }
    }

    private var countText: String {
        let total = store.records.count.formatted()
        return store.filter.isActive ? "\(store.visible.count.formatted()) of \(total) prompts" : "\(total) prompts"
    }

    private var projectOptions: [LumiDropdown<String?>.Option] {
        [.init(value: nil, label: "All Projects")] + store.projects.map { .init(value: $0, label: $0) }
    }

    private var modelOptions: [LumiDropdown<String?>.Option] {
        [.init(value: nil, label: "All Models")] + store.models.map { .init(value: $0, label: $0) }
    }

    private var tagOptions: [LumiDropdown<PromptFilter.TagSelection>.Option] {
        [.init(value: .any, label: "All Tags"), .init(value: .untagged, label: "Untagged")]
            + store.settings.tags.map { .init(value: .tag($0.name), label: $0.name) }
    }
}
