import AppKit
import LumiKit
import LumiState
import SwiftUI

/// Sağ proje panelinin (Explorer / Agent History / Source Control) ortak
/// küçük parçaları.
///
/// Üç sekmenin her biri arama kutusunu, "yükleniyor" göstergesini, hata
/// metnini ve panoya kopyalamayı kendi kopyasıyla çiziyordu: kutuların
/// yüksekliği aynıydı ama yalnız Explorer'ınki Esc'le temizleniyor ve
/// VoiceOver etiketi taşıyordu; yükleme göstergesi bir yerde `ProgressView`,
/// başka yerde "Loading…" metniydi.

/// Çerçeveli arama kutusu: büyüteç + alan + temizle düğmesi + isteğe bağlı
/// sağ ek (Explorer'ın `Aa` / `ab` / `.*` anahtarları). Esc metni temizler.
struct ToolsSearchField<Accessory: View>: View {
    let placeholder: String
    /// VoiceOver etiketi — yer tutucu metni alan dolunca kaybolur.
    let accessibilityLabel: String
    @Binding var text: String
    @ViewBuilder var accessory: () -> Accessory

    init(
        _ placeholder: String,
        text: Binding<String>,
        accessibilityLabel: String,
        @ViewBuilder accessory: @escaping () -> Accessory
    ) {
        self.placeholder = placeholder
        self._text = text
        self.accessibilityLabel = accessibilityLabel
        self.accessory = accessory
    }

    var body: some View {
        HStack(spacing: Theme.Spacing.sm) {
            Image(systemName: "magnifyingglass")
                .font(Theme.Typography.ui(.body))
                .foregroundStyle(Theme.textMuted)
                .accessibilityHidden(true)
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .font(Theme.Typography.ui(.body))
                .foregroundStyle(Theme.textPrimary)
                .accessibilityLabel(accessibilityLabel)
                .onKeyPress(.escape) {
                    guard !text.isEmpty else { return .ignored }
                    text = ""
                    return .handled
                }
            if !text.isEmpty {
                IconButton(systemName: "xmark", label: "Clear search", size: .caption) { text = "" }
            }
            accessory()
        }
        .padding(.horizontal, Theme.Spacing.md)
        .frame(height: Theme.Spacing.xxxl - Theme.Spacing.xs)
        .background(Theme.bgDeep)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.md))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.md)
                .stroke(Theme.border, lineWidth: Theme.Stroke.hairline)
        )
    }
}

extension ToolsSearchField where Accessory == EmptyView {
    init(_ placeholder: String, text: Binding<String>, accessibilityLabel: String) {
        self.init(placeholder, text: text, accessibilityLabel: accessibilityLabel, accessory: { EmptyView() })
    }
}

/// Source Control'ün Changes | History anahtarı — Git ve Plastic görünümleri
/// aynı seçimi paylaşır; seçim `LayoutStore`'dadır (sekme değişince ve panel
/// kapanıp açılınca korunur, `ui-state`'e iner).
struct SourceControlSectionSwitch: View {
    @Shell private var shell

    var body: some View {
        SegmentedModeSwitch(
            options: SourceControlSection.allCases,
            selection: Binding(
                get: { shell.layout.sourceControlSection },
                set: { shell.layout.setSourceControlSection($0) }
            ),
            title: \.title,
            accessibilityLabel: "Source control section"
        )
        .padding(.horizontal, Theme.Spacing.md)
        .padding(.bottom, Theme.Spacing.md)
    }
}

/// Liste gövdesinin ilk yüklemesi — her sekmede aynı küçük gösterge.
struct ToolsLoadingRow: View {
    var body: some View {
        ProgressView()
            .controlSize(.small)
            .frame(maxWidth: .infinity)
            .padding(.vertical, Theme.Spacing.lg)
            .accessibilityLabel("Loading")
    }
}

/// Liste gövdesindeki okuma hatası (içerik araması, Agent History taraması).
struct ToolsErrorText: View {
    let message: String

    init(_ message: String) {
        self.message = message
    }

    var body: some View {
        Text(message)
            .font(Theme.Typography.ui(.body))
            .foregroundStyle(Theme.error)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Theme.Spacing.md)
    }
}

/// Panelin "Copy …" eylemlerinin tek kapısı.
@MainActor
enum ToolsPasteboard {
    static func copy(_ value: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)
    }
}

/// Dosya durum rozetinin (`M`, `A`, `U` …) VoiceOver karşılığı — harf tek
/// başına okununca anlamsızdı.
extension FileChangeStatus {
    var accessibilityName: String {
        switch self {
        case .modified: return "modified"
        case .added: return "added"
        case .deleted: return "deleted"
        case .renamed: return "renamed"
        case .untracked: return "untracked"
        }
    }
}

#if DEBUG
#Preview("ProjectToolsCommon") {
    VStack(spacing: Theme.Spacing.md) {
        ToolsSearchField("Search sessions…", text: .constant(""), accessibilityLabel: "Search sessions")
        ToolsSearchField("Filter files…", text: .constant("theme"), accessibilityLabel: "Filter files")
        ToolsLoadingRow()
        ToolsErrorText("Invalid regular expression")
    }
    .frame(width: 320)
    .padding(Theme.Spacing.xxl)
    .background(Theme.bgSurface)
}
#endif
