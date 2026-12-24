import Foundation
import LumiKit

/// Chat'ten mesaj gönderme (karar 192). Mesaj o terminalin PTY'sine, Claude'un
/// prompt'una yazılır — telefonun kanıtlanmış sırasıyla (karar 88,
/// `RemoteService.handleChatSend`): önce görsel yolları (sürükle-bırak biçimi,
/// Claude `[Image #N]` eki yapar), sonra metin bracketed paste ile (çok satırlı
/// metin satır sonunda gönderilmesin), oturma payı, en son AYRI `\r`.
///
/// Güvenlik kapısı: yazım yalnız claude ön plandayken ve karar BEKLEMİYORKEN
/// yapılır; kapı gönderimin başında, ön plan sorgusundan sonra ve her
/// yazımdan önce yeniden kontrol edilir — aksi hâlde metin shell'e düşer ya
/// da `\r` izin menüsünü cevaplardı.
public extension TerminalChatStore {
    /// Claude TUI'si paste'i sindirmeden gelen CR'ı yutar (karar 88).
    nonisolated static let submitSettle: Duration = .milliseconds(500)
    /// Claude görsel yolunu okuyup eke çevirene kadar.
    nonisolated static let imageSettle: Duration = .milliseconds(500)

    func composer(for id: TerminalID) -> TerminalChatComposer {
        if let existing = composers[id] { return existing }
        let made = TerminalChatComposer()
        composers[id] = made
        return made
    }

    /// Metin alanını odaklar (kart seçimi terminale odak verdikten sonra geri alır).
    func focusComposer(_ id: TerminalID) {
        composer(for: id).requestFocus()
    }

    /// Composer yazabilir mi — görünüm ve gönderim aynı kuralı okur.
    func composerAvailability(_ id: TerminalID) -> TerminalChatComposerAvailability {
        TerminalChatComposerAvailability.evaluate(
            meta: terminals.meta(for: id),
            isAwaitingDecision: terminals.isAwaitingDecision(id) && composers[id]?.isDecisionSettled != true
        )
    }

    /// Enter / gönder butonu.
    func send(_ id: TerminalID) async {
        let composer = composer(for: id)
        guard !composer.isSending, composer.hasContent else { return }
        guard composerAvailability(id).acceptsInput,
              let sessionID = terminals.meta(for: id)?.claudeSessionID else { return }
        if isSideQuestion(composer.draft, in: id) {
            let question = TerminalChatSlashCommands.parse(composer.draft)?.args ?? ""
            composer.setDraft("")
            openSideThread(id)
            await askSideQuestion(question, in: id)
            return
        }
        composer.isSending = true
        defer { composer.isSending = false }
        composer.notice = nil
        // Hook/OSC sinyalleri claude'un çöküşünü kaçırabilir; ön plan süreci son sözdür.
        guard await terminals.isClaudeInForeground(id) != false else {
            composer.notice = "Claude isn't running in this terminal — the message wasn't sent."
            return
        }
        guard composerAvailability(id).acceptsInput else { return }

        let text = messageText(composer, repoPath: terminals.meta(for: id)?.repoPath ?? "")
        let imagePaths = composer.attachments.filter(\.isImage).map(\.path)
        let pendingID = echo(text: text, imagePaths: imagePaths, sessionID: sessionID, in: id)
        composer.setDraft("")
        composer.attachments = []
        guard await deliver(text: text, imagePaths: imagePaths, to: id) else {
            if let pendingID { sessions[id]?.pending.removeAll { $0.id == pendingID } }
            composer.notice = "The message wasn't sent — finish it in the terminal."
            return
        }
        if TerminalChatSlashCommands.parse(text)?.name == TerminalChatSlashCommands.compactName {
            // Okuma ve yazma ayrı ifadelerde: aynı sözlüğe iç içe erişim çakışır.
            let baseline = sessions[id]?.entries.count
            sessions[id]?.compactionBaseline = baseline
        }
        // Karar 196: TUI'de ekran açan komut (`/config`, argümansız `/model`…)
        // chat'te görünmez — kullanıcı terminalde sürdürür.
        if imagePaths.isEmpty, TerminalChatSlashCommands.opensTerminalScreen(text), isOpen(id) {
            toggle(id)
        }
    }

    /// Görsel olmayan ekler `@yol` referansı olarak metne katılır (karar 211);
    /// slash komutunun adı başta kalmalıdır.
    private func messageText(_ composer: TerminalChatComposer, repoPath: String) -> String {
        let text = composer.draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let references = composer.attachments.filter { !$0.isImage }.map {
            TerminalChatFileMention.reference(to: TerminalChatFileMention.displayPath($0.path, relativeTo: repoPath))
        }
        guard !references.isEmpty else { return text }
        let parts = text.hasPrefix("/") ? [text] + references : references + [text]
        return parts.filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// Composer taslağına dokunmadan tek bir slash komutu gönderir (model
    /// seçici — karar 196). Yalnız Claude boştayken: çalışırken yazılan komut
    /// kuyruğa düşer ve sonucu beklenen anda görünmez.
    @discardableResult
    func sendCommand(_ text: String, to id: TerminalID) async -> Bool {
        let composer = composer(for: id)
        guard !composer.isSending, composerAvailability(id) == .ready(isWorking: false) else { return false }
        composer.isSending = true
        defer { composer.isSending = false }
        composer.notice = nil
        guard await terminals.isClaudeInForeground(id) != false else {
            composer.notice = "Claude isn't running in this terminal — the command wasn't sent."
            return false
        }
        guard composerAvailability(id) == .ready(isWorking: false),
              await deliver(text: text, imagePaths: [], to: id) else {
            composer.notice = "The command wasn't sent — finish it in the terminal."
            return false
        }
        return true
    }

    /// Çalışırken alan boşsa gönder butonu Stop olur: Esc turn'ü keser.
    func stop(_ id: TerminalID) {
        guard composerAvailability(id).isWorking else { return }
        terminals.press(.esc, in: id)
    }

    // MARK: - Ekler

    /// `+` paneli, sürükle-bırak ya da ⌘V: her dosya eklenebilir (karar 211).
    func addAttachments(paths: [String], to id: TerminalID) {
        let composer = composer(for: id)
        let room = TerminalChatComposer.maxAttachments - composer.attachments.count
        let accepted = paths.prefix(max(0, room)).map { TerminalChatComposer.Attachment(path: $0) }
        composer.attachments.append(contentsOf: accepted)
        if accepted.count < paths.count {
            composer.notice = "Up to \(TerminalChatComposer.maxAttachments) files per message."
        }
        composer.requestFocus()
    }

    /// ⌘V: panodaki görsel Lumi'nin geçici dizinine yazılıp eklenir.
    func addPastedImage(_ data: Data, to id: TerminalID) async {
        do {
            let file = try await images.storeAttachment(data)
            addAttachments(paths: [file.path], to: id)
        } catch {
            composer(for: id).notice = "This image couldn't be attached."
        }
    }

    func removeAttachment(_ attachmentID: UUID, from id: TerminalID) {
        composer(for: id).attachments.removeAll { $0.id == attachmentID }
    }

    // MARK: - Gönderim

    /// Bekleyen balon; slash komutları echo'lanmaz.
    private func echo(text: String, imagePaths: [String], sessionID: String, in id: TerminalID) -> String? {
        guard TerminalChatPendingEchoes.shouldEcho(text: text, imageCount: imagePaths.count),
              let session = sessions[id] else { return nil }
        let pendingID = "pending-\(UUID().uuidString)"
        sessions[id]?.pending = TerminalChatPendingEchoes.appending(
            session.pending, id: pendingID, text: text, imagePaths: imagePaths,
            sessionID: sessionID, baselineEntryID: session.entries.last?.id
        )
        return pendingID
    }

    /// Yazma kapısı. "Diyalog kapandı" bilgisi ekrandan okunmuştur ve eskimiş
    /// olabilir (karar 211): her yazımdan önce ekrana yeniden bakılır.
    private func canWrite(_ id: TerminalID) -> Bool {
        if terminals.isAwaitingDecision(id) { refreshDecision(id) }
        return composerAvailability(id).acceptsInput
    }

    /// Yazım sırası; her adımdan önce kapı. `false` = yarıda kaldı.
    func deliver(text: String, imagePaths: [String], to id: TerminalID) async -> Bool {
        for path in imagePaths {
            guard canWrite(id), terminals.insertFilePaths([path], into: id) else { return false }
            try? await scheduler.sleep(Self.imageSettle)
        }
        if !text.isEmpty {
            guard canWrite(id), terminals.paste(text, into: id) else { return false }
            try? await scheduler.sleep(Self.submitSettle)
        }
        // Oturma payında izin menüsü açıldıysa CR onu cevaplardı.
        guard canWrite(id) else { return false }
        return terminals.press(.enter, in: id)
    }
}
