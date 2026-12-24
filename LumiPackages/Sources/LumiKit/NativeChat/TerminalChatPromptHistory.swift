import Foundation

/// Composer'da ↑ / ↓ ile önceki mesajlar (karar 211) — saf gezinme.
public enum TerminalChatPromptHistory {
    /// Sohbetteki kullanıcı mesajları, yeniden eskiye; art arda aynı metin bir kez.
    public static func prompts(in entries: [TerminalChatEntry]) -> [String] {
        var result: [String] = []
        for entry in entries.reversed()
        where entry.author == .user && (entry.kind == .message || entry.kind == .command) && !entry.isPending {
            let text = entry.copyText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty, result.last != text { result.append(text) }
        }
        return result
    }

    /// ↑: boş taslakta en yeni mesaj, geçmişteyken bir eskisi. Kullanıcının
    /// yazdığı (geçmişten gelmeyen) metin ezilmez → `nil`.
    public static func older(than index: Int?, draft: String, in prompts: [String]) -> Int? {
        guard let index else { return draft.isEmpty && !prompts.isEmpty ? 0 : nil }
        guard prompts.indices.contains(index), prompts[index] == draft else { return nil }
        return min(index + 1, prompts.count - 1)
    }

    /// ↓: bir yenisi; en yenideyken `-1` (boş taslağa dönülür).
    public static func newer(than index: Int?, draft: String, in prompts: [String]) -> Int? {
        guard let index, prompts.indices.contains(index), prompts[index] == draft else { return nil }
        return index - 1
    }
}
