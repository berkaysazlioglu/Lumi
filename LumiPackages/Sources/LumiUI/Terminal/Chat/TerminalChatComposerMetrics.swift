import CoreGraphics

/// Metin alanının boyu (karar 214): kartın kabaca yarısına kadar büyür, sonra
/// kayar; alçak kartta (grid) tek satırdan başlar.
enum TerminalChatComposerMetrics {
    private static let paneRatio = 0.5
    private static let hardRatio = 0.6
    private static var tallest: CGFloat { Theme.scaled(408) }
    private static var comfortable: CGFloat { Theme.scaled(168) }
    private static var shortest: CGFloat { Theme.scaled(48) }
    /// Kutunun geri kalanı (alt satır, dolgu; eklerle birlikte).
    private static var chrome: CGFloat { Theme.scaled(100) }
    private static var chromeWithAttachments: CGFloat { Theme.scaled(170) }

    static func maxFieldHeight(card: CGFloat?, hasAttachments: Bool) -> CGFloat {
        guard let card else { return tallest }
        let reserve = hasAttachments ? chromeWithAttachments : chrome
        let preferred = min(max(card * paneRatio - reserve, comfortable), tallest)
        return min(preferred, max(shortest, card * hardRatio - reserve))
    }

    static func isShort(_ card: CGFloat?) -> Bool {
        (card ?? .infinity) < Theme.Chat.Dock.shortCardHeight
    }
}
