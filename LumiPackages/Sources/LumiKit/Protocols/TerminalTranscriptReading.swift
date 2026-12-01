import Foundation
import LumiWire

/// Bir ajan terminalinin konuşma transkriptini okuyan yüz: Lumi araçlarının
/// `read_terminal`'ı (karar 155) Claude terminallerinde ekranı değil transkripti
/// okur — TUI çerçevesi, renk ve kırpılmış satırlar olmadan. Bildirim gövdesi
/// (karar 145) de buradan okunur.
public protocol TerminalTranscriptReading: Sendable {
    /// `<cwd>`'de koşan Claude oturumunun SON mesajları (dosyanın kuyruğundan;
    /// eski mesajlar kesilebilir). Transkript yoksa boş.
    func recentClaudeMessages(sessionID: String, cwd: String) async -> [ChatMessage]
}
