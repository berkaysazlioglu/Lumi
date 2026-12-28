import CoreGraphics

/// Chat görünümünün ne göstereceği (karar 214).
public enum TerminalChatStage: Sendable, Equatable {
    /// Terminalde tanınan bir ajan yok.
    case noConversation
    case loading
    /// Ajanın kimliği biliniyor ama transkripti bulunamadı.
    case missing
    /// Ajan bekliyor, henüz mesaj yok (Codex kimliğini ilk mesajla alır).
    case empty
    case conversation

    /// - Parameters:
    ///   - hasRows: çizilecek satır, bekleyen balon ya da süren iş var.
    ///   - sourceEnded: transkript kaynağı hiçbir şey vermeden bitti.
    public static func resolve(
        supportsChat: Bool, hasTranscript: Bool, isLoaded: Bool, hasRows: Bool, sourceEnded: Bool
    ) -> Self {
        if hasRows { return .conversation }
        guard supportsChat else { return .noConversation }
        guard hasTranscript, !isLoaded else { return .empty }
        return sourceEnded ? .missing : .loading
    }
}

/// Okuma sütununun yerleşimi (karar 214): ortalı ve en fazla `maximum` geniş;
/// mesaj rayı varken sağda ona yer kalır.
public struct TerminalChatColumn: Sendable, Equatable {
    public let width: CGFloat
    public let leading: CGFloat
    public let trailing: CGFloat

    public init(available: CGFloat, maximum: CGFloat, gutter: CGFloat, reserved: CGFloat = 0) {
        let right = max(gutter, reserved)
        width = max(0, min(maximum, available - gutter - right))
        trailing = max(right, (available - width) / 2)
        leading = max(0, available - width - trailing)
    }
}
