import Foundation
import LumiKit

/// Gönderilmiş mesajları geri almak (karar 211): Claude'un kuyruğundaki mesajı
/// düzenlemek ve konuşmayı bir mesajdan öncesine sarmak (Claude'da `/rewind`;
/// Codex'in ekranı `+CodexRewind`'da).
public extension TerminalChatStore {
    /// `/rewind` listesinde en fazla bu kadar yukarı çıkılır.
    nonisolated static let rewindLimit = 500
    /// Geri sarınca mesaj TUI'nin prompt'una yazılır; ondan sonra silinir.
    nonisolated static let rewindSettle: Duration = .milliseconds(700)

    // MARK: - Kuyruk

    /// Kuyruktaki mesajlar composer'a döner. Claude Code ↑ ile hepsini birden
    /// kendi prompt'una alır; oradan silinip taslağa yazılırlar.
    func editQueue(_ id: TerminalID) async {
        let composer = composer(for: id)
        guard composerAvailability(id).isWorking, !composer.isEditingQueue, !composer.isSending,
              let session = sessions[id], !session.queue.isEmpty else { return }
        composer.isEditingQueue = true
        defer { composer.isEditingQueue = false }
        composer.notice = nil
        await composer.lane.run { await popQueue(session, in: id) }
    }

    private func popQueue(_ session: Session, in id: TerminalID) async {
        let before = session.popped.count
        guard canWrite(id), terminals.press(.up, in: id) else { return }
        // Doğruluk kaynağı transkript: mesaj bu arada teslim edildiyse ↑ eski
        // bir mesajı getirir ve hiçbir şey geri alınmamıştır.
        let popped = await waitForScreen(id) { [weak self] _ in
            let texts = self?.sessions[id]?.popped.dropFirst(before) ?? []
            return texts.isEmpty ? nil : Array(texts)
        }
        clearTerminalPrompt(id, holding: session.queue.joined(separator: "\n"))
        guard let popped else {
            composer(for: id).notice = "Claude already picked up the queued message."
            return
        }
        restore(popped, in: id)
    }

    /// Bekleyen kuyruk kartı geri sarma bitince gider (kart açıksa bekler).
    private func rewindEnded(_ id: TerminalID) {
        composer(for: id).isRewinding = false
        advanceQueue(id)
    }

    /// Geri alınan mesajlar taslağa; bekleyen balonları düşer, görselleri eklere döner.
    private func restore(_ popped: [String], in id: TerminalID) {
        let composer = composer(for: id)
        var texts: [String] = []
        for text in popped {
            guard let index = sessions[id]?.pending.firstIndex(where: { !$0.text.isEmpty && text.contains($0.text) }),
                  let pending = sessions[id]?.pending[index] else {
                texts.append(text)
                continue
            }
            texts.append(pending.text)
            composer.attachments += pending.imagePaths.map { TerminalChatComposer.Attachment(path: $0) }
            sessions[id]?.pending.remove(at: index)
        }
        composer.setDraft((texts + [composer.draft]).filter { !$0.isEmpty }.joined(separator: "\n"))
        composer.requestFocus()
    }

    // MARK: - Geri sarma

    /// `/rewind` ekranı açık: yazılan her şey onun menüsüne düşerdi.
    internal func isRewindOpen(_ id: TerminalID) -> Bool {
        guard let composer = composers[id] else { return false }
        return composer.rewind != nil || composer.isRewinding
    }

    func canRewind(_ id: TerminalID) -> Bool {
        guard screens != nil, composerAvailability(id) == .ready(isWorking: false) else { return false }
        // Codex ilk mesajda kimlik alır; ondan önce geri sarılacak bir şey yoktur.
        guard terminals.meta(for: id)?.chatSessionID != nil else { return false }
        let composer = composer(for: id)
        return !composer.isSending && !isRewindOpen(id)
    }

    /// `/rewind`'ı açar, listede bu mesajı bulur ve Claude'un o mesaj için
    /// sunduğu seçenekleri karta taşır (kod değişmediyse kod seçeneği yoktur).
    func beginRewind(to entryID: String, in id: TerminalID) async {
        guard canRewind(id) else {
            if composerAvailability(id).isWorking {
                composer(for: id).notice = "Wait for \(agentName(for: id)) to finish (or stop it) before rewinding."
            }
            return
        }
        // Katlanmış turlardaki mesajlar da sayılır.
        guard let entries = sessions[id]?.rawEntries,
              let index = entries.firstIndex(where: { $0.id == entryID }) else { return }
        let prompt = entries[index].copyText
        let later = entries[(index + 1)...].filter { $0.author == .user && !$0.isPending }.map(\.copyText)
        let composer = composer(for: id)
        composer.isRewinding = true
        defer { rewindEnded(id) }
        composer.notice = nil
        await driving(id) {
            guard provider(of: id) != .codex else {
                await beginCodexRewind(to: entryID, prompt: prompt, later: later, in: id)
                return
            }
            await openRewindMenu(entryID: entryID, prompt: prompt, later: later, in: id)
        }
    }

    private func openRewindMenu(entryID: String, prompt: String, later: [String], in id: TerminalID) async {
        let composer = composer(for: id)
        guard await terminals.isAgentInForeground(id, provider: .claude) != false,
              await deliver(text: "/rewind", imagePaths: [], to: id),
              await waitForScreen(id, { TerminalRewindScreen.isListOpen($0) ? true : nil }) != nil,
              await selectRewindRow(prompt: prompt, later: later, in: id),
              terminals.press(.enter, in: id),
              let menu = await waitForScreen(id, { lines in
                  TerminalScreenMenu.parse(lines).flatMap { $0.options.contains { $0.restoresAnything } ? $0 : nil }
              }), isOpen(id) else {
            closeRewindScreen(id)
            composer.notice = "This message couldn't be found in Claude's rewind list."
            return
        }
        composer.rewind = TerminalChatComposer.Rewind(entryID: entryID, prompt: prompt, menu: menu, detail: menu.rewindDetail)
    }

    /// Listede yukarı çıkar. Aynı metin birden çok kez gönderilmiş olabilir:
    /// satırla eşleşen daha yeni mesajlar kadar eşleşme atlanır.
    private func selectRewindRow(prompt: String, later: [String], in id: TerminalID) async -> Bool {
        var skipped = 0
        for _ in 0..<Self.rewindLimit {
            let before = screen(id)
            guard isOpen(id), terminals.press(.up, in: id),
                  let row = await waitForScreen(id, attempts: 5, { lines in
                      lines == before ? nil : TerminalRewindScreen.markedRow(lines)
                  }) else { return false }
            guard TerminalRewindScreen.matches(row: row, prompt: prompt) else { continue }
            if skipped == later.filter({ TerminalRewindScreen.matches(row: row, prompt: $0) }).count { return true }
            skipped += 1
        }
        return false
    }

    /// Kartta seçilen işlem. Konuşma geri sarıldıysa sonraki satırlar chat'ten
    /// düşer ve mesaj düzenlenmek üzere taslağa gelir.
    func applyRewind(_ option: TerminalScreenMenu.Option, in id: TerminalID) async {
        let composer = composer(for: id)
        guard let rewind = composer.rewind, !composer.isRewinding else { return }
        guard option.restoresAnything else {
            cancelRewind(id)
            return
        }
        guard provider(of: id) != .codex else {
            composer.isRewinding = true
            defer { rewindEnded(id) }
            composer.rewind = nil
            await driving(id) { await applyCodexRewind(rewind, in: id) }
            return
        }
        guard TerminalScreenMenu.parse(screen(id)) == rewind.menu else {
            cancelRewind(id)
            composer.notice = "Claude's rewind screen changed — try again."
            return
        }
        composer.isRewinding = true
        defer { rewindEnded(id) }
        composer.rewind = nil
        await driving(id) { await restore(option, of: rewind, in: id) }
    }

    private func restore(_ option: TerminalScreenMenu.Option, of rewind: TerminalChatComposer.Rewind, in id: TerminalID) async {
        guard terminals.write(keys: String(option.number), to: id), option.restoresConversation else { return }
        _ = await waitForScreen(id) { TerminalScreenMenu.parse($0) == rewind.menu ? nil : true }
        try? await scheduler.sleep(Self.rewindSettle)
        clearTerminalPrompt(id, holding: rewind.prompt)
        await dropEntries(from: rewind.entryID, in: id)
    }

    /// Esc seçeneklerden listeye, ikincisi prompt'a döner.
    func cancelRewind(_ id: TerminalID) {
        composer(for: id).rewind = nil
        closeRewindScreen(id)
    }

    /// Sıraya girer: ardından gönderilen mesaj Esc'lerle iç içe geçmesin.
    private func closeRewindScreen(_ id: TerminalID) {
        Task {
            await composer(for: id).lane.run {
                guard provider(of: id) != .codex else {
                    await closeCodexBrowsing(id)
                    return
                }
                for _ in 0..<2 {
                    let lines = screen(id)
                    guard TerminalRewindScreen.isListOpen(lines) || TerminalRewindScreen.isOpen(lines) else { return }
                    terminals.press(.esc, in: id)
                    try? await scheduler.sleep(Self.answerStep)
                }
            }
            advanceQueue(id)
        }
    }

    func dropEntries(from entryID: String, in id: TerminalID) async {
        guard var session = sessions[id], let entry = session.rawEntries.first(where: { $0.id == entryID }) else { return }
        transcripts[id]?.builder.rewind(toEntryID: entryID)
        if let snapshot = transcripts[id]?.builder.snapshot(liveSince: terminals.meta(for: id)?.createdAt) {
            session.pending = []
            install(snapshot, in: &session, of: id)
            sessions[id] = session
            refreshMatches(for: id, keepingCurrent: true)
        }
        let composer = composer(for: id)
        composer.setDraft(entry.text)
        composer.attachments = []
        for image in entry.images {
            guard let file = await images.file(for: image) else { continue }
            composer.attachments.append(TerminalChatComposer.Attachment(path: file.path))
        }
        composer.requestFocus()
    }
}

public extension TerminalScreenMenu.Option {
    var restoresConversation: Bool {
        let label = label.lowercased()
        return label.hasPrefix("restore") && label.contains("conversation")
    }

    /// Kartın sunduğu seçenekler; `Summarize …` ve `Never mind` kartta yoktur.
    var restoresAnything: Bool { label.lowercased().hasPrefix("restore") }
}

private extension TerminalScreenMenu {
    /// Seçeneklerin üstündeki açıklamanın kod satırı; mesajın kendisi ve
    /// başlık kartta zaten yazar.
    var rewindDetail: String {
        ([title] + context.components(separatedBy: "\n")).first { $0.hasPrefix("The code") } ?? ""
    }
}
