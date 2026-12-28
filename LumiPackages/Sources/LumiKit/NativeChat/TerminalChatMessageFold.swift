import Foundation

/// Uzun kullanıcı mesajının katlanma kuralı (karar 214): 600 karakterden uzun ya
/// da 8 satırdan çok. Kısa satırlı bir metin yine de sığabilir; son sözü yerleşim
/// söyler, bu kural yalnız hangi mesajın ölçüleceğini belirler.
public enum TerminalChatMessageFold {
    static let characterLimit = 600
    static let lineBreakLimit = 8

    public static func isCandidate(_ text: String) -> Bool {
        text.count > characterLimit || text.lazy.filter(\.isNewline).count >= lineBreakLimit
    }
}
