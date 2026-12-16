import LumiKit

/// Codex'in turn ortasında açık tuttuğu engellemeyen sorular (karar 189; Orca
/// `trackCodexAsyncQuestions` / `skipCodexAsyncQuestion` çekirdeği).
///
/// Açık soru varken Codex çalışmaya devam eder ama kullanıcı bekleniyor:
/// terminal "karar bekliyor"dur. Orca'nın soru arkasında açık kalan onay
/// kartını seçme mantığı (hangi aracın kartı görünür) taşınmadı — Lumi kart
/// göstermez, yalnız bayrak tutar.
struct CodexAsyncQuestions {
    /// Çağrı kimliği → hâlâ cevap bekleyen soru indeksleri; en eski önce.
    private var calls: [(callID: String, unanswered: Set<Int>)] = []

    var isOpen: Bool { !calls.isEmpty }

    /// Kabul edilmiş bir `request_user_input_async` çağrısı (`PostToolUse`).
    mutating func open(callID: String, questionCount: Int) {
        guard questionCount > 0 else { return }
        calls.removeAll { $0.callID == callID }
        calls.append((callID, Set(0 ..< questionCount)))
    }

    /// `UserPromptSubmit`: zarf cevaplanan soruları düşürür; düz mesaj
    /// (zarf `nil`) hepsini cevaplar ya da bırakır.
    mutating func answer(_ replies: [CodexAsyncQuestionReply]?) {
        guard isOpen else { return }
        guard let replies else {
            calls.removeAll()
            return
        }
        for reply in replies {
            guard let index = calls.firstIndex(where: { $0.callID == reply.callID }) else { continue }
            calls[index].unanswered.remove(reply.index)
        }
        calls.removeAll { $0.unanswered.isEmpty }
    }

    /// Ctrl+]: TUI odaktaki soruyu atlar — kullanıcı gezinmediyse en eskisi.
    /// Dönüş: atlanacak açık soru var mıydı.
    mutating func skipFocused() -> Bool {
        guard let first = calls.first else { return false }
        if let index = first.unanswered.min() {
            calls[0].unanswered.remove(index)
        }
        if calls[0].unanswered.isEmpty { calls.removeFirst() }
        return true
    }

    /// Turn bitti / kesildi / yeni oturum: TUI cevaplanmamış soruları bırakır.
    mutating func clear() {
        calls.removeAll()
    }
}
