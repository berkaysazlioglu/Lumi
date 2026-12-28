import SwiftUI

/// Sohbetin altındaki yüzeylerin (composer, tepsi, kartlar, menüler) token'ları
/// (karar 214, Orca chat'inin koyu teması). Ortak renkler `Theme.Chat`'tedir.
public extension Theme.Chat {
    enum Dock {
        // MARK: Renk

        /// Boş kutuda pasif Send'in zemini.
        public static let sendDisabled = Color(hex: 0x3F3F3F)
        /// Ajan çalışırken Stop'un zemini.
        public static let stop = Color(hex: 0x3A3A3A)
        /// Şıkkın hover'ı / seçili hâli, metin alanının zemini.
        public static let optionHover = Color(hex: 0x313131)
        public static let optionSelected = Color(hex: 0x373737)
        public static let field = Color(hex: 0x1E1E1E)
        public static let fieldBorder = Color(hex: 0x474747)
        /// Karar kartının kenarlığı ve içindeki istek bloğu.
        public static let cardBorder = Color(hex: 0x3B3B3B)
        public static let request = Color(hex: 0x313131)
        /// Kaldırılmış ikincil düğme.
        public static let button = Color(hex: 0x353535)
        /// Klavye odağının halkası.
        public static let focusRing = Color(hex: 0x828282)
        /// Tepsi ve menü bölümlerinin çizgisi.
        public static let separator = Color(hex: 0x343434)
        /// Limit kartının göstergesi, izin kalkanı.
        public static let caution = Color(hex: 0xEAB308)
        /// `(Recommended)` rozeti ve menü etiketi.
        public static let badge = Color(hex: 0x2F2F2F)
        public static let recommended = Color(hex: 0x2C3A31)
        /// Effort kaydırıcısı.
        public static let track = Color(hex: 0x404040)
        public static let trackStop = Color(hex: 0x8A8A8A)
        public static let shadowOpacity = 0.35
        public static let parkedOpacity = 0.55

        // MARK: Ölçü

        /// Composer, kart ve tepsinin köşesi.
        public static var radius: CGFloat { Theme.scaled(14) }
        /// İstek bloğu, şık satırı, menü kutusu.
        public static var innerRadius: CGFloat { Theme.scaled(10) }
        public static var cardPadding: CGFloat { Theme.scaled(6) }
        /// Tepsi composer'dan bu kadar dar ve onun altına bu kadar girer.
        public static var trayInset: CGFloat { Theme.scaled(8) }
        public static var trayTuck: CGFloat { Theme.scaled(8) }
        /// Gönder / `+`.
        public static var controlSide: CGFloat { Theme.scaled(32) }
        public static var iconSide: CGFloat { Theme.scaled(28) }
        public static var chipHeight: CGFloat { Theme.scaled(24) }
        /// Satır içi küçük ikon düğmesi.
        public static var toolSide: CGFloat { Theme.scaled(24) }
        public static var glyphColumn: CGFloat { Theme.scaled(16) }
        /// Model çipinin en fazla genişliği.
        public static var modelPillWidth: CGFloat { Theme.scaled(256) }
        public static var attachmentRemoveSide: CGFloat { Theme.scaled(16) }
        /// Composer'ın üstünde yüzen menüler.
        public static var menuMaxHeight: CGFloat { Theme.scaled(288) }
        public static var menuGap: CGFloat { Theme.scaled(4) }
        /// Kuyruk listesi; düzenleme açıkken büyür.
        public static var queueMaxHeight: CGFloat { Theme.scaled(160) }
        public static var queueEditingMaxHeight: CGFloat { Theme.scaled(288) }
        public static var dropLine: CGFloat { Theme.scaled(2) }
        public static var tasksMaxHeight: CGFloat { Theme.scaled(160) }
        public static var backgroundPanelWidth: CGFloat { Theme.scaled(420) }
        public static var backgroundPanelMaxHeight: CGFloat { Theme.scaled(260) }
        /// Açılır paneller.
        public static var permissionWidth: CGFloat { Theme.scaled(288) }
        public static var modelPopoverWidth: CGFloat { Theme.scaled(360) }
        public static var modelListMaxHeight: CGFloat { Theme.scaled(233) }
        public static var contextCardWidth: CGFloat { Theme.scaled(272) }
        public static var popoverPadding: CGFloat { Theme.scaled(6) }
        public static var pickerRowHeight: CGFloat { Theme.scaled(32) }
        public static var effortLabelWidth: CGFloat { Theme.scaled(76) }
        public static var trackHeight: CGFloat { Theme.scaled(16) }
        public static var trackStopSide: CGFloat { Theme.scaled(4) }
        public static var thumbSide: CGFloat { Theme.scaled(22) }
        public static var progressHeight: CGFloat { Theme.scaled(6) }
        public static var contextStroke: CGFloat { Theme.scaled(2) }
        public static var contextRing: CGFloat { Theme.scaled(16) }
        /// Kart içeriğinin (istek, plan, sorular) en fazla yüksekliği.
        public static var requestMaxHeight: CGFloat { Theme.scaled(220) }
        public static var planMaxHeight: CGFloat { Theme.scaled(384) }
        public static var limitHeight: CGFloat { Theme.scaled(32) }

        /// Bundan alçak kartta (grid) metin alanı tek satırdan başlar, tepsi
        /// katlı gelir.
        public static var shortCardHeight: CGFloat { Theme.scaled(420) }
        /// Bu kadar modelden sonra arama alanı çıkar.
        public static let modelSearchThreshold = 8
        public static let queueRows = 6
        public static let queueRowsWithPrompt = 3
        public static let queueRowsWhenShort = 1
        public static let composerMaxLines = 20
        public static let queueEditorMaxLines = 8
        /// Context doluluğu bu orandan sonra kırmızıdır.
        public static let contextCritical = 0.9

        // MARK: Yazı

        /// Kontroller ve başlıklar: ölçü ortak, ağırlık yere göre.
        public static var control: Font { Theme.Chat.meta }
        public static var title: Font { Theme.Chat.body.weight(.semibold) }
        public static var token: Font { Theme.Typography.mono(.body, weight: .medium) }
        public static var tokenHint: Font { Theme.Typography.mono(.label) }
        public static var chevron: Font { Theme.Typography.ui(.tiny, weight: .semibold) }

        // MARK: Hareket

        public static let slider = Animation.timingCurve(0.22, 0.8, 0.3, 1, duration: 0.18)
        public static let fade = Animation.easeOut(duration: 0.15)
        /// Tek seçimli cevap bu kadar görünür, sonra ilerler / gönderilir.
        public static let answerAdvance: Duration = .milliseconds(200)
        /// ⌘ bu kadar basılı kalınca Send'in diğer anlamı görünür.
        public static let alternateReveal: Duration = .milliseconds(150)
    }
}
