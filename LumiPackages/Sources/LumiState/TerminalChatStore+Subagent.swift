import Foundation
import LumiKit

/// Alt ajanın kendi sohbeti (karar 214): kart ya da arka plan listesi açar,
/// chat'in üstünü kaplar; `Back to Main agent` / Esc ile dönülür. Salt okunur.
///
/// Alt ajanın konuşması store'da ayrı bir oturumdur (`TerminalChatSubagentThread`):
/// aynı kurucu, pencere, arama ve kalınan yerden sürdürme onu da taşır. Altındaki
/// ana sohbet yerinde durur, dönüşte kaydırma konumu değişmemiştir.
public extension TerminalChatStore {
    /// `agentID`: Claude görev kimliği (`TerminalChatAgentRun.agentID`), onu
    /// başlatan çağrının kimliği ya da Codex alt thread kimliği. `id` alt ajan
    /// görünümünün kendi oturumuysa bir düzey daha içeri girilir.
    func openSubagent(_ agentID: String, in id: TerminalID) {
        let owner = conversationOwner(id)
        guard isOpen(owner) else { return }
        let reader = reader(for: owner)
        let thread = thread(agentID, parent: id, owner: owner)
        guard reader.subagentPath.last != thread else { return }
        if let index = reader.subagentPath.firstIndex(of: thread) {
            reader.subagentPath.removeSubrange((index + 1)...)
        } else {
            reader.subagentPath.append(thread)
        }
    }

    /// Geçiş menüsü: yol yerine seçilen ana düzey alt ajan.
    func switchSubagent(_ agentID: String, in id: TerminalID) {
        let owner = conversationOwner(id)
        reader(for: owner).subagentPath = [thread(agentID, parent: owner, owner: owner)]
    }

    /// Bir düzey yukarı (Esc / geri).
    func closeSubagent(_ id: TerminalID) {
        guard let reader = readers[conversationOwner(id)], !reader.subagentPath.isEmpty else { return }
        reader.subagentPath.removeLast()
        if reader.subagentPath.isEmpty { composer(for: conversationOwner(id)).requestFocus() }
    }

    /// Doğrudan ana sohbete.
    func closeAllSubagents(_ id: TerminalID) {
        guard let reader = readers[conversationOwner(id)], !reader.subagentPath.isEmpty else { return }
        reader.subagentPath = []
        composer(for: conversationOwner(id)).requestFocus()
    }

    /// Ekrandaki konuşma: açık alt ajan görünümü ya da ana sohbet (⌘F hedefi).
    func shownConversation(_ id: TerminalID) -> TerminalID {
        readers[id]?.subagentPath.last?.id ?? id
    }

    /// Alt ajanın konuşması: cevap, geri sarma ve dallanma sunulmaz.
    func isReadOnlyConversation(_ id: TerminalID) -> Bool { subagentOwners[id] != nil }

    /// Alt ajanın güncel kartı; onu başlatan konuşmadan okunur.
    func subagentRun(_ thread: TerminalChatSubagentThread) -> TerminalChatAgentRun? {
        sessions[thread.parentID].flatMap { TerminalChatSubagents.run(thread.key, in: $0.rawEntries) }
    }

    /// Alt ajanın transkriptini görünüm açıkken izler; görev iptal olunca durur.
    func followSubagent(_ thread: TerminalChatSubagentThread, agentID: String) async {
        guard let reference = terminals.meta(for: thread.terminalID).flatMap(transcript(for:)) else { return }
        await follow(thread.id, reference.subagent(agentID))
    }
}

extension TerminalChatStore {
    /// Alt ajan oturumunun ana sohbeti; ana sohbetin kendisi için kendisi.
    func conversationOwner(_ id: TerminalID) -> TerminalID {
        subagentOwners[id] ?? id
    }

    private func thread(_ key: String, parent: TerminalID, owner: TerminalID) -> TerminalChatSubagentThread {
        let reader = reader(for: owner)
        if let known = reader.threads[key] { return known }
        let made = TerminalChatSubagentThread(id: TerminalID(), terminalID: owner, parentID: parent, key: key)
        reader.threads[key] = made
        subagentOwners[made.id] = owner
        var session = Session()
        session.isOpen = true
        session.foldsTurns = false
        sessions[made.id] = session
        return made
    }

    /// Chat kapandı / terminal gitti: alt ajan oturumları bırakılır.
    func dropSubagents(of id: TerminalID) {
        guard let reader = readers[id] else { return }
        reader.subagentPath = []
        for thread in reader.threads.values {
            releaseConversation(thread.id)
            subagentOwners[thread.id] = nil
            // Kaybolan görünümün geç gelen çağrısı (pin, açık satırlar) kaydı
            // yeniden açmasın; kimlik bir daha kullanılmaz.
            exitedTerminals.insert(thread.id)
        }
        reader.threads = [:]
    }
}
