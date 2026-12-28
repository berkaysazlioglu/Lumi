import AppKit
import LumiKit
import LumiState
import SwiftUI

/// Sohbet satırlarının ortak yapı taşları (karar 214): açılır satırın durumu,
/// chevron, eylem düğmesi ve satırların okuduğu ortam değerleri.

// MARK: - Açılır satır

/// Satırın açık/kapalı durumu `TerminalChatDisclosures`'ta yaşar: satır pencereden
/// çıkıp dönse, kart yeniden kurulsa da açtığı şey açık kalır.
struct TerminalChatDisclosure<Content: View>: View {
    let key: String
    var startsOpen = false
    @ViewBuilder let content: (Binding<Bool>) -> Content

    @Shell private var shell
    @Environment(\.chatTerminalID) private var terminalID

    var body: some View {
        content(isOpen)
    }

    private var isOpen: Binding<Bool> {
        guard let terminalID else { return .constant(startsOpen) }
        let states = shell.terminalChat.disclosures(for: terminalID)
        return Binding(
            get: { states.isOpen(key, default: startsOpen) },
            set: { states.set(key, isOpen: $0) }
        )
    }
}

/// Satır parçalarının `TerminalChatDisclosures.key` anahtarları.
enum TerminalChatRowKey {
    static func make(_ entry: TerminalChatEntry, _ part: String? = nil) -> String {
        part.map { TerminalChatDisclosures.key(turnID: entry.turnID, entry.id, $0) }
            ?? TerminalChatDisclosures.key(turnID: entry.turnID, entry.id)
    }

    /// Düşüncenin anahtarı satırdan bağımsızdır: canlı satırda açık olan düşünce
    /// bitince kendi satırında da açık gelir.
    static func thought(_ thought: TerminalChatReasoning, turnID: String?) -> String {
        TerminalChatDisclosures.key(turnID: turnID, "thought:" + thought.id)
    }
}

/// Listenin, okur bir satır açınca dipten ayrılması için çağrılır: yoksa dibe
/// sabit liste açılan içerik kadar kayar ve tıklanan satır elin altından gider.
/// Liste bağlar; sınıf olduğu için ortamda taşınması satırları yeniden çizdirmez.
///
/// **Dip çapası.** Liste dipteyken satır açılınca SwiftUI konumu yeni sona,
/// `ChatScrollPin` aynı yerleşimin içinde eski yerine yazardı. SwiftUI kendi
/// yazdığının geri alındığını görmez: tık geometrisi açılan içeriğin boyu kadar
/// kayık kalır ve başlığa basılan tık kapatmaz (kaydırınca düzelirdi). Bu yüzden
/// okur satır açtığı andan liste yeniden dibe sabitlenene dek SwiftUI'ın dip
/// çapası kapalıdır (`releasesAnchor`): konumu iki taraf birden yazmaz.
@MainActor
@Observable
final class TerminalChatReaderHold {
    /// Yalnız listenin çapası okur; satırlar okumaz.
    private(set) var releasesAnchor = false
    /// `ChatScrollPin` bağlar.
    @ObservationIgnored var onHold: () -> Void = {}

    /// Açılan içerikten ÖNCE çağrılır: çapa aynı güncellemede kalkar.
    func hold() {
        if !releasesAnchor { releasesAnchor = true }
        onHold()
    }

    /// Liste bildirir: yeniden dibe sabitlendiyse çapa geri gelir.
    func pinned(_ isPinned: Bool) {
        if isPinned, releasesAnchor { releasesAnchor = false }
    }
}

/// Tıkla açılan satır: hover'ı ve açma animasyonunu taşır. `holdsReader`
/// kapalıyken (canlı satır) liste sonu izlemeyi sürdürür.
struct TerminalChatRowButton<Label: View>: View {
    @Binding var isOpen: Bool
    var isEnabled = true
    var holdsReader = true
    @ViewBuilder let label: (Bool) -> Label

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.chatReaderHold) private var readerHold

    var body: some View {
        if isEnabled {
            HoverReader { isHovering in
                Button(action: toggle) {
                    label(isHovering).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityValue(isOpen ? "Expanded" : "Collapsed")
            }
        } else {
            // Açacak bir şeyi olmayan satır hover'da tıklanabilir gibi parlamaz.
            label(false)
        }
    }

    private func toggle() {
        if !isOpen, holdsReader { readerHold?.hold() }
        withAnimation(reduceMotion ? nil : Theme.Chat.disclosureOpen) { isOpen.toggle() }
    }
}

/// Satırın sözcüklerini izleyen ok: hover'da ya da açıkken görünür, açılınca döner.
struct TerminalChatChevron: View {
    let isOpen: Bool
    var isVisible = true

    private static let restOpacity = 0.75

    var body: some View {
        Image(systemName: "chevron.right")
            .font(Theme.Typography.ui(.tiny, weight: .semibold))
            .rotationEffect(.degrees(isOpen ? 90 : 0))
            .opacity(isVisible || isOpen ? Self.restOpacity : 0)
            .frame(width: Theme.Chat.iconSlot, height: Theme.Chat.iconSlot)
            .accessibilityHidden(true)
    }
}

/// 14pt'lik yuvasında satır başı simgesi.
struct TerminalChatRowIcon: View {
    let systemName: String
    var color: Color = Theme.Chat.textMuted

    var body: some View {
        Image(systemName: systemName)
            .font(Theme.Chat.icon)
            .foregroundStyle(color)
            .frame(width: Theme.Chat.iconSlot, height: Theme.Chat.iconSlot)
            .accessibilityHidden(true)
    }
}

// MARK: - Eylem düğmeleri

/// 24pt'lik ikon düğmesi (cevapla, dallandır, geri sar…).
struct TerminalChatActionButton: View {
    let systemName: String
    let label: String
    let action: () -> Void

    var body: some View {
        IconButton(
            systemName: systemName, label: label, size: Theme.Chat.metaSize, weight: .regular,
            side: Theme.Chat.iconButtonSide, cornerRadius: Theme.Chat.rowRadius, action: action
        )
    }
}

struct TerminalChatCopyButton: View {
    let text: String
    let label: String

    var body: some View {
        CopyIconButton(
            text: text, label: label, size: Theme.Chat.metaSize, weight: .regular,
            side: Theme.Chat.iconButtonSide, cornerRadius: Theme.Chat.rowRadius, confirmedColor: Theme.Chat.success
        )
    }
}

/// 12pt'lik küçük metin düğmesi: `Show full message`, `Details`.
struct TerminalChatGhostButton: View {
    let title: String
    var color: Color = Theme.Chat.textMuted
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(Theme.Chat.meta.weight(.medium))
                .padding(.horizontal, Theme.Spacing.md)
                .frame(height: Theme.Chat.rowHeight)
        }
        .buttonStyle(HoverButtonStyle(
            foreground: color,
            hoverForeground: Theme.Chat.hoverText,
            background: .clear,
            hoverBackground: Theme.Chat.hover.opacity(ghostHoverOpacity),
            cornerRadius: Theme.Chat.rowRadius
        ))
    }

    private var ghostHoverOpacity: Double { 0.5 }
}

/// Chat yüzeyindeki ikon düğmelerinin tonları.
enum TerminalChatPalette {
    static var iconTint: IconButtonTint { tint(rest: Theme.Chat.textMuted) }
    /// Cevabın altındaki eylemler dururken daha soluktur.
    static var hintTint: IconButtonTint { tint(rest: Theme.Chat.textHint) }

    private static func tint(rest: Color) -> IconButtonTint {
        IconButtonTint(
            rest: rest, hover: Theme.Chat.hoverText, hoverBackground: Theme.Chat.hover, fill: Theme.Chat.accent
        )
    }
}

/// Mesajın saati: bugün `2:15 PM`, dün `Yesterday 2:15 PM`, eskiler tarihle.
struct TerminalChatTimestamp: View {
    let date: Date

    var body: some View {
        Text(TerminalChatTimestamp.text(date))
            .font(Theme.Chat.meta)
            .monospacedDigit()
            .foregroundStyle(Theme.Chat.textMuted)
            .lineLimit(1)
            .fixedSize()
            .help(date.formatted(date: .complete, time: .shortened))
    }

    static func text(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let time = date.formatted(date: .omitted, time: .shortened)
        if calendar.isDate(date, inSameDayAs: now) { return time }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            return "Yesterday \(time)"
        }
        let isThisYear = calendar.isDate(date, equalTo: now, toGranularity: .year)
        let day = Date.FormatStyle.dateTime.month(.abbreviated).day()
        return "\(date.formatted(isThisYear ? day : day.year())), \(time)"
    }
}

// MARK: - Kutular

/// İçeriği kadar yüksek, sınırı aşınca kendi içinde kayan alan.
struct TerminalChatScrollBox<Content: View>: View {
    let maxHeight: CGFloat
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView(.vertical) { content }
            .frame(maxHeight: maxHeight)
            .fixedSize(horizontal: false, vertical: true)
    }
}

extension View {
    /// Kod, komut ve çıktı kutusu: ince kenarlıklı koyu zemin.
    func chatCodeBox() -> some View {
        background(Theme.Chat.codeBlock)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Chat.boxRadius))
            .overlay {
                RoundedRectangle(cornerRadius: Theme.Chat.boxRadius)
                    .strokeBorder(Theme.Chat.codeBorder, lineWidth: Theme.Stroke.hairline)
                    .allowsHitTesting(false)
            }
    }

    /// CSS'in satır yüksekliği gibi: pay satırların arasına ve yarısı uçlara.
    func chatLeading(_ spacing: CGFloat = Theme.Chat.lineSpacing) -> some View {
        lineSpacing(spacing).padding(.vertical, spacing / 2)
    }
}

// MARK: - Ortam

/// Satırların terminalden bilmesi gerekenler. Satır bunları terminalden okusaydı
/// terminalin her durum değişimi bütün satırları yeniden çizdirirdi.
struct TerminalChatRowContext: Equatable {
    /// Etiketlerde geçen ad: `Claude` / `Codex`.
    var agentName = "Agent"
    /// Dosya yolları bu dizine göre kısalır.
    var workingDirectory = ""

    init() {}

    init(_ meta: TerminalMeta) {
        agentName = meta.chatAgentName
        workingDirectory = meta.repoPath
    }
}

private struct ChatRowContextKey: EnvironmentKey {
    static let defaultValue = TerminalChatRowContext()
}

private struct ChatReaderHoldKey: EnvironmentKey {
    static let defaultValue: TerminalChatReaderHold? = nil
}

extension EnvironmentValues {
    /// `chatRowContext`'in ajan adı.
    var chatAgentName: String {
        get { chatRowContext.agentName }
        set { chatRowContext.agentName = newValue }
    }

    var chatRowContext: TerminalChatRowContext {
        get { self[ChatRowContextKey.self] }
        set { self[ChatRowContextKey.self] = newValue }
    }

    var chatReaderHold: TerminalChatReaderHold? {
        get { self[ChatReaderHoldKey.self] }
        set { self[ChatReaderHoldKey.self] = newValue }
    }
}

extension TerminalMeta {
    /// Satır etiketlerindeki ajan adı.
    var chatAgentName: String { chatProvider?.displayName ?? "Agent" }
}
