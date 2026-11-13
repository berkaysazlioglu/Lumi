import AppKit
import LumiKit
import LumiState
import SwiftUI

/// Prompt listesi (karar 152): yeni → eski. Satır tarih, proje, model ve
/// etiketleri taşır; tıklayınca tam metin açılır, hover'da kopyala / sil çıkar.
///
/// On binlerce kayıt tek seferde çizilmez: liste `pageSize`'lık dilimlerle
/// uzar, filtre değişince başa döner.
struct PromptListView: View {
    let store: PromptLibraryStore

    @State private var limit = PromptListView.pageSize
    @State private var expanded = Set<String>()

    private static let pageSize = 200

    var body: some View {
        let visible = store.visible
        Group {
            if visible.isEmpty {
                EmptyStatePlaceholder("No prompts match", density: .full)
            } else {
                ScrollView(.vertical) {
                    LazyVStack(spacing: 0) {
                        ForEach(visible.prefix(limit)) { record in
                            PromptRow(
                                record: record,
                                isExpanded: expanded.contains(record.id),
                                onToggle: { toggle(record.id) },
                                onDelete: { store.delete(record.id) }
                            )
                            Rectangle().fill(Theme.border).frame(height: Theme.Stroke.hairline)
                        }
                        if visible.count > limit {
                            showMore(remaining: visible.count - limit)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.bgSurface)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.lg))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.lg).stroke(Theme.border, lineWidth: Theme.Stroke.hairline))
        .padding(Theme.Spacing.xl)
        .onChange(of: store.filter) { _, _ in limit = Self.pageSize }
    }

    private func toggle(_ id: String) {
        if !expanded.insert(id).inserted { expanded.remove(id) }
    }

    private func showMore(remaining: Int) -> some View {
        Button("Show \(min(remaining, Self.pageSize)) more · \(remaining.formatted()) remaining") {
            limit += Self.pageSize
        }
        .buttonStyle(HoverButtonStyle(foreground: Theme.accentPrimary))
        .font(Theme.Typography.labelMono)
        .frame(maxWidth: .infinity)
        .padding(.vertical, Theme.Spacing.lg)
    }
}

private struct PromptRow: View {
    let record: PromptRecord
    let isExpanded: Bool
    let onToggle: () -> Void
    let onDelete: () -> Void

    private static let collapsedLineLimit = 3
    private static let hoverOpacity = 0.6

    var body: some View {
        HoverReader { isHovering in
            VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                meta(isHovering: isHovering)
                // Seçim yalnız açık satırda: kapalıyken metne tıklamak satırı açar.
                if isExpanded {
                    promptText.textSelection(.enabled)
                } else {
                    promptText.lineLimit(Self.collapsedLineLimit)
                }
            }
            .padding(.horizontal, Theme.Spacing.lg)
            .padding(.vertical, Theme.Spacing.md)
            .background(isHovering ? Theme.bgElevated.opacity(Self.hoverOpacity) : .clear)
            .contentShape(Rectangle())
            .onTapGesture(perform: onToggle)
        }
        .accessibilityElement(children: .contain)
    }

    private var promptText: some View {
        Text(record.text)
            .font(Theme.Typography.bodyMono)
            .foregroundStyle(Theme.textPrimary)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func meta(isHovering: Bool) -> some View {
        HStack(spacing: Theme.Spacing.md) {
            Text(PromptPresentation.timestamp(record.date))
                .font(Theme.Typography.mono(.caption))
                .foregroundStyle(Theme.textMuted)
                .monospacedDigit()
            Badge(text: record.project, color: Theme.accentCyan)
            if record.model != nil {
                Badge(text: record.modelLabel, style: .neutral)
            }
            ForEach(record.tags ?? [], id: \.self) { tag in
                Badge(text: tag, shape: .capsule)
            }
            Spacer(minLength: 0)
            // Butonlar hep yer tutar: hover'da satır yüksekliği oynamasın.
            HStack(spacing: Theme.Spacing.xs) {
                IconButton(systemName: "doc.on.doc", label: "Copy prompt", weight: .regular) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(record.text, forType: .string)
                }
                IconButton(systemName: "trash", label: "Delete prompt", weight: .regular, role: .destructive, action: onDelete)
            }
            .opacity(isHovering ? 1 : 0)
        }
        .lineLimit(1)
    }
}

/// Prompt satırlarının metin biçimleri.
enum PromptPresentation {
    /// `2026-11-12 21:44` — sıralı okunur, yerelden bağımsız genişlik.
    static func timestamp(_ date: Date) -> String {
        date.formatted(Date.VerbatimFormatStyle(
            format: "\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits)",
            timeZone: .current,
            calendar: .current
        ))
    }
}
