import Foundation
import LumiKit

/// Chat'ten mesaj gönderme (karar 192, Codex: karar 214). Mesaj o terminalin
/// PTY'sine, ajanın mesaj kutusuna yazılır: önce görsel yolları (sürükle-bırak
/// biçimi, `[Image #N]` eki olur), sonra metin bracketed paste ile (çok satırlı
/// metin satır sonunda gönderilmesin), oturma payı, en son AYRI gönderme tuşu.
///
/// Güvenlik kapısı: yazım yalnız ajan ön plandayken, karar BEKLEMİYORKEN ve
/// klavye mesaj kutusundayken yapılır; kapı gönderimin başında, ön
/// plan sorgusundan sonra ve her yazımdan önce yeniden kontrol edilir — aksi
/// hâlde metin shell'e düşer ya da Enter izin menüsünü cevaplardı.
///
/// Bir terminale yazan bütün akışlar tek sıradadır (`TerminalChatWriteLane`).
/// Gönderim görünümde değil burada koşar: chat kapansa da yarıda kalmaz.
public extension TerminalChatStore {
    /// TUI paste'i sindirmeden gelen CR'ı yutar (karar 88).
    nonisolated static let submitSettle: Duration = .milliseconds(500)
    /// Ajan görsel yolunu okuyup eke çevirene kadar.
    nonisolated static let imageSettle: Duration = .milliseconds(500)
    /// Codex hızlı gelen harfleri yapıştırma sayar; komut adı bu arayla yazılır.
    nonisolated static let keystrokeInterval: Duration = .milliseconds(16)
    nonisolated static let typedCommandSettle: Duration = .milliseconds(300)

    func composer(for id: TerminalID) -> TerminalChatComposer {
        if let existing = composers[id] { return existing }
        let made = TerminalChatComposer()
        // Kapanmış terminalin süren akışı (gönderim, geri sarma) ölü kimliğe
        // yeniden kayıt açmasın: geçici composer akışla birlikte bırakılır.
        if !exitedTerminals.contains(id) { composers[id] = made }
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
            isAwaitingDecision: composers[id]?.isScreenMenuOpen == true
                || (isAwaitingAnswer(id) && composers[id]?.isDecisionSettled != true)
        )
    }

    /// Enter / gönder butonu. Ajan çalışırken mesaj kuyruk kartı olur;
    /// `alternate` (⌘↩) ayarın tersini yapar (karar 214).
    func send(_ id: TerminalID, alternate: Bool = false) async {
        let composer = composer(for: id)
        guard composer.hasContent else { return }
        guard composer.uploads == 0 else {
            composer.notice = "Still copying the attachment to the hub — send again in a moment."
            return
        }
        let availability = composerAvailability(id)
        guard availability != .agentNotRunning else { return }
        if isSideQuestion(composer.draft, in: id) {
            let question = TerminalChatSlashCommands.parse(composer.draft)?.args ?? ""
            composer.setDraft("")
            openSideThread(id)
            await askSideQuestion(question, in: id)
            return
        }
        guard followUp(for: id, alternate: alternate) != .queue else {
            enqueueDraft(id)
            return
        }
        let draft = composer.draft
        let reply = composer.reply
        let attachments = composer.attachments
        let text = composer.takeMessageText()
        composer.attachments = []
        if await deliverMessage(text: text, attachments: attachments, to: id) {
            if !availability.isWorking || !composerAvailability(id).isWorking { noteTurnRequested(by: text, in: id) }
            return
        }
        pauseQueue(id, .failed)
        // Yazılmayan mesaj kaybolmaz: bu arada yazılanın önüne konur.
        composer.setDraft([draft, composer.draft].filter { !$0.isEmpty }.joined(separator: "\n"))
        composer.reply = composer.reply ?? reply
        composer.attachments = attachments + composer.attachments
    }

    /// Bir mesajı ajanın kutusuna yazar ve gönderir (composer, kuyruk); süren
    /// bir yazım varsa bitmesini bekler. `false` = gönderilmedi; nedeni
    /// `composer.notice`'tadır. `isUnattended`: chat kapalı, terminal görünür —
    /// kullanıcı araya yazmış olabilir.
    @discardableResult
    func deliverMessage(
        text draft: String, attachments: [TerminalChatComposer.Attachment], to id: TerminalID, isUnattended: Bool = false
    ) async -> Bool {
        guard composerAvailability(id).acceptsInput, let meta = terminals.meta(for: id) else { return false }
        guard !isRewindOpen(id) else {
            composer(for: id).notice = "Finish or cancel going back first."
            return false
        }
        let text = messageText(draft, attachments: attachments, repoPath: meta.repoPath)
        let imagePaths = attachments.filter(\.isImage).map(\.path)
        let pendingID = echo(text: text, imagePaths: imagePaths, sessionID: meta.chatSessionID ?? "", in: id)
        let isSent = await driving(id) {
            await writeMessage(text: text, imagePaths: imagePaths, to: id, isUnattended: isUnattended)
        }
        if !isSent, let pendingID { sessions[id]?.pending.removeAll { $0.id == pendingID } }
        return isSent
    }

    private func writeMessage(text: String, imagePaths: [String], to id: TerminalID, isUnattended: Bool) async -> Bool {
        let composer = composer(for: id)
        guard await isAgentReady(id, "the message wasn't sent") else { return false }
        let wasIdle = !composerAvailability(id).isWorking
        guard await deliver(text: text, imagePaths: imagePaths, to: id, isUnattended: isUnattended) else {
            composer.notice = composer.notice ?? "The message wasn't sent — finish it in the terminal."
            return false
        }
        noteCommandSent(text, wasIdle: wasIdle, in: id)
        // Karar 196: TUI'de ekran açan komut (`/config`, argümansız `/model`…)
        // chat'te görünmez — kullanıcı terminalde sürdürür. Kart seçili değilse
        // (kuyruktan giden komut) seçim ve klavye kullanıcının olduğu yerde kalır.
        if imagePaths.isEmpty, opensTerminalScreen(text, in: id), isOpen(id) { toggle(id, selectingCard: false) }
        return true
    }

    internal func opensTerminalScreen(_ text: String, in id: TerminalID) -> Bool {
        TerminalChatSlashCommands.opensTerminalScreen(text, provider: provider(of: id))
    }

    private func noteCommandSent(_ text: String, wasIdle: Bool, in id: TerminalID) {
        guard let name = TerminalChatSlashCommands.parse(text)?.name else { return }
        if name == TerminalChatSlashCommands.compactName {
            // Okuma ve yazma ayrı ifadelerde: aynı sözlüğe iç içe erişim çakışır.
            let baseline = sessions[id]?.rawEntries.count
            sessions[id]?.compactionBaseline = baseline
        }
        // Çalışırken Codex `/clear`'ı reddeder.
        if name == TerminalChatSlashCommands.clearName, wasIdle, provider(of: id) == .codex { hideClearedThread(id) }
    }

    /// Codex yeni thread'in kimliğini ancak ilk mesajda bildirir; eski satırlar
    /// o ana dek beklemeden gizlenir (karar 214).
    private func hideClearedThread(_ id: TerminalID) {
        guard sessions[id] != nil, let reference = terminals.meta(for: id)?.chatTranscript else { return }
        restartTranscript(id, reference)
        conversationReplaced(id)
        sessions[id]?.pending = []
        sessions[id]?.followedSessionID = nil
        sessions[id]?.clearedSessionID = reference.sessionID
        sessions[id]?.isLoaded = true
    }

    /// Sıraya girer; akış sürerken seçiciler ve gönder düğmesi kapalıdır.
    internal func driving<Result>(_ id: TerminalID, _ body: () async -> Result) async -> Result {
        let composer = composer(for: id)
        return await composer.lane.run {
            composer.isSending = true
            defer { composer.isSending = false }
            return await body()
        }
    }

    /// Hook/OSC sinyalleri ajanın çöküşünü kaçırabilir; ön plan süreci son sözdür.
    internal func isAgentReady(_ id: TerminalID, _ consequence: String) async -> Bool {
        let composer = composer(for: id)
        composer.notice = nil
        guard composerAvailability(id).acceptsInput else { return false }
        if await terminals.isAgentInForeground(id, provider: provider(of: id) ?? .claude) == false {
            composer.notice = "\(agentName(for: id)) isn't running in this terminal — \(consequence)."
            return false
        }
        return composerAvailability(id).acceptsInput
    }

    /// Görsel olmayan ekler `@yol` referansı olarak metne katılır (karar 211);
    /// slash komutunun adı başta kalmalıdır.
    private func messageText(
        _ draft: String, attachments: [TerminalChatComposer.Attachment], repoPath: String
    ) -> String {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let references = attachments.filter { !$0.isImage }.map {
            TerminalChatFileMention.reference(to: TerminalChatFileMention.displayPath($0.path, relativeTo: repoPath))
        }
        guard !references.isEmpty else { return text }
        let parts = text.hasPrefix("/") ? [text] + references : references + [text]
        return parts.filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// Composer taslağına dokunmadan tek bir slash komutu gönderir (model
    /// seçici — karar 196). Yalnız ajan boştayken: çalışırken yazılan komut
    /// kuyruğa düşer ve sonucu beklenen anda görünmez.
    @discardableResult
    func sendCommand(_ text: String, to id: TerminalID) async -> Bool {
        guard composerAvailability(id) == .ready(isWorking: false), !isRewindOpen(id) else { return false }
        return await driving(id) {
            let composer = composer(for: id)
            guard await isAgentReady(id, "the command wasn't sent"), !composerAvailability(id).isWorking else { return false }
            guard await deliver(text: text, imagePaths: [], to: id) else {
                composer.notice = composer.notice ?? "The command wasn't sent — finish it in the terminal."
                return false
            }
            return true
        }
    }

    /// Çalışırken alan boşsa gönder butonu Stop olur: TEK Esc turu keser. Boşta
    /// Esc basılmaz — ikincisi iki ajanda da eski mesajları açar. Süren bir
    /// yazım varsa onun Enter'ından sonra basılır.
    func stop(_ id: TerminalID) {
        let composer = composer(for: id)
        guard composerAvailability(id).isWorking, !composer.isStopping else { return }
        let pause = composer.queue.pause
        noteStopRequested(id)
        guard hubWrites == nil else {
            Task { await composer.lane.run { await stopOnHub(id, pauseBefore: pause) } }
            return
        }
        guard !composer.lane.runIfFree({ pressStop(id) }) else { return }
        Task { await composer.lane.run { pressStop(id) } }
    }

    /// Alt ajan çalışırken Codex'in kutusu boşta olabilir: ilk Esc eski
    /// mesajları açmaya hazırlar, ikincisi açardı. `false` = Esc'e gerek kalmadı.
    @discardableResult
    internal func pressStop(_ id: TerminalID) -> Bool {
        guard composerAvailability(id).isWorking,
              provider(of: id) != .codex || !CodexScreen.isRewindArmed(liveScreen(id)) else { return false }
        terminals.press(.esc, in: id)
        return true
    }

    // MARK: - Ekler

    /// `+` paneli, sürükle-bırak ya da ⌘V: her dosya eklenebilir (karar 211).
    func addAttachments(paths: [String], to id: TerminalID) {
        let composer = composer(for: id)
        let room = TerminalChatComposer.maxAttachments - composer.attachments.count
        let accepted = Array(paths.prefix(max(0, room)))
        if let uploadAttachment {
            Task { await upload(accepted, to: id, with: uploadAttachment) }
        } else {
            composer.attachments.append(contentsOf: accepted.map { TerminalChatComposer.Attachment(path: $0) })
        }
        if accepted.count < paths.count {
            composer.notice = "Up to \(TerminalChatComposer.maxAttachments) files per message."
        }
        composer.requestFocus()
    }

    /// Karar 215: ek, ajanın Mac'ine taşınınca listeye girer; o ana dek gönderilmez.
    private func upload(
        _ paths: [String], to id: TerminalID, with transfer: @MainActor (TerminalID, String) async throws -> String
    ) async {
        let composer = composer(for: id)
        composer.uploads += 1
        defer { composer.uploads -= 1 }
        for path in paths {
            do {
                composer.attachments.append(TerminalChatComposer.Attachment(path: try await transfer(id, path)))
            } catch {
                composer.notice = "\((path as NSString).lastPathComponent) couldn't be copied to the hub: \(RemoteControllerStore.describe(error))"
            }
        }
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
            sessionID: sessionID, baselineEntryID: session.rawEntries.last?.id
        )
        return pendingID
    }

    /// Yazma kapısı. "Diyalog kapandı" bilgisi ekrandan okunmuştur ve eskimiş
    /// olabilir (karar 211): her yazımdan önce ekrana yeniden bakılır.
    internal func canWrite(_ id: TerminalID) -> Bool {
        if isAwaitingAnswer(id) { refreshDecision(id) }
        return composerAvailability(id).acceptsInput && promptLine(id) != .blocked
    }

    /// Yazım sırası; her adımdan önce kapı. `false` = yarıda kaldı: kutuda kalan
    /// metin bizimdir (`unsentPaste`), sıradaki gönderim onu siler.
    internal func deliver(text: String, imagePaths: [String], to id: TerminalID, isUnattended: Bool = false) async -> Bool {
        let composer = composer(for: id)
        guard !isUnattended || !holdsForeignDraft(id), await preparePromptLine(id) else { return false }
        composer.unsentPaste = text
        for path in imagePaths {
            guard canWrite(id), terminals.insertFilePaths([path], into: id) else { return false }
            try? await scheduler.sleep(Self.imageSettle)
        }
        guard await write(TerminalChatOutgoingText.prepared(text, for: provider(of: id)), hasImages: !imagePaths.isEmpty, to: id),
              await hasLanded(id) else { return false }
        if isUnattended, !promptLine(id).holdsOnly(text) {
            composer.notice = "Something was typed in the terminal while this message was being sent."
            return false
        }
        let submit = await submitKey(id)
        // Oturma payında izin menüsü açıldıysa CR onu cevaplardı.
        guard canWrite(id) else { return false }
        composer.queue.finishedTurnsAtSubmit = composer.queue.finishedTurns
        guard terminals.write(keys: submit, to: id), await hasLeftPrompt(text, in: id) else { return false }
        composer.unsentPaste = nil
        return true
    }

    private func write(_ text: String, hasImages: Bool, to id: TerminalID) async -> Bool {
        guard !text.isEmpty else { return true }
        guard canWrite(id) else { return false }
        if provider(of: id) == .codex, !hasImages, let command = TerminalChatSlashCommands.parse(text) {
            return await type(command, into: id)
        }
        guard terminals.paste(text, into: id) else { return false }
        try? await scheduler.sleep(Self.submitSettle)
        return true
    }

    /// Codex komut adını yalnız tuş tuş yazılınca tanımayı garanti eder;
    /// argümanı mesaj gibi yapıştırılır.
    private func type(_ command: (name: String, args: String), into id: TerminalID) async -> Bool {
        for character in "/" + command.name + (command.args.isEmpty ? "" : " ") {
            guard terminals.write(keys: String(character), to: id) else { return false }
            try? await scheduler.sleep(Self.keystrokeInterval)
        }
        if !command.args.isEmpty {
            guard canWrite(id), terminals.paste(command.args, into: id) else { return false }
        }
        try? await scheduler.sleep(Self.typedCommandSettle)
        return true
    }

    private func submitKey(_ id: TerminalID) async -> String {
        guard provider(of: id) != .codex, let submitKeys else { return ClaudeSubmitKey.enter }
        return await submitKeys.submitSequence(configDirectory: terminals.meta(for: id)?.claudeConfigDir)
    }
}
