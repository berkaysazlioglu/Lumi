import Foundation
import LumiKit

/// Ajanın terminaldeki mesaj kutusu (karar 214). Kullanıcı oraya yarım metin
/// bırakmış olabilir; ajan da durdurulunca kuyruktaki mesajı oraya geri koyar.
/// Kural: tanımadığımız metin önce chat taslağına alınır, sonra silinir —
/// hiçbir metin ne kaybolur ne de gönderilen mesaja yapışır.
extension TerminalChatStore {
    nonisolated static let clearSettle: Duration = .milliseconds(140)
    /// Yapıştırılan metnin kutuda görünmesi için en çok bu kadar yoklama (~5 sn).
    nonisolated static let landingAttempts = 50
    /// Enter'ın işlenmesi için en çok bu kadar yoklama (~3 sn).
    private nonisolated static let submissionAttempts = 30
    /// Yeniden çizim sırasında kutu bir an görünmeyebilir (~1 sn).
    private nonisolated static let settleAttempts = 10
    /// Uzakta ayna hazır değilken (bağlantı koptu) yapıştırmanın görünmesi bu kadar
    /// yoklamadan sonra beklenmez; kısa bir yeniden abonelik mesajı düşürmesin.
    private nonisolated static let unseenAttempts = 5
    /// Yeni başlatılan ajanın kutusunu çizmesi için (~8 sn).
    private nonisolated static let startupAttempts = 80
    private nonisolated static let clearRounds = 12
    /// Claude 64 baytlık yazımı yapıştırma sayar.
    private nonisolated static let clearPresses = 28
    private nonisolated static let killBefore = "\u{15}"
    private nonisolated static let killAfter = "\u{0B}"

    func provider(of id: TerminalID) -> AgentProvider? {
        terminals.meta(for: id)?.chatProvider
    }

    func liveScreen(_ id: TerminalID) -> TerminalScreen {
        screens?.screen(id) ?? TerminalScreen(lines: [])
    }

    func promptLine(_ id: TerminalID) -> TerminalPromptLine {
        let screen = liveScreen(id)
        return provider(of: id) == .codex ? CodexScreen.promptLine(in: screen) : ClaudePromptScreen.promptLine(in: screen)
    }

    func waitForLiveScreen<Value>(
        _ id: TerminalID, attempts: Int = screenAttempts, _ read: (TerminalScreen) -> Value?
    ) async -> Value? {
        for _ in 0..<attempts {
            if let value = read(liveScreen(id)) { return value }
            do { try await scheduler.sleep(Self.screenPoll) } catch { return nil }
        }
        return read(liveScreen(id))
    }

    // MARK: - Ajan başka bir Mac'teyse (karar 215)

    /// Yazımı hub yapıyorsa hükmünü bildiren uç; yerel terminalde `nil`. Uzakta
    /// okunamayan ekran "kural uygulanmaz" değil "kutu görülmüyor" demektir:
    /// görülmeden yazılmaz, görülmeden "gitti" de denmez.
    var hubWrites: (any RemoteWriteConfirming)? { screens as? any RemoteWriteConfirming }

    /// Hub'ın son yazımlar hakkındaki hükmü; reddettiyse nedeni `notice`'a yazılır.
    /// `nil` = yerel terminal.
    func settleHubWrites(_ id: TerminalID, toRetry action: String = "send") async -> RemoteWriteVerdict? {
        guard let verdict = await hubWrites?.settleWrites(to: id) else { return nil }
        if let notice = verdict.refusalNotice(agent: agentName(for: id), toRetry: action) { composer(for: id).notice = notice }
        return verdict
    }

    /// Önceki akışın sorulmamış hükmü (seçici, izin modu) başlayan akışa yazılmasın.
    func discardHubVerdict(_ id: TerminalID) async {
        _ = await hubWrites?.settleWrites(to: id)
    }

    /// Ayna okunamıyorken Enter'ın yazıldığını yalnız hub'ın hükmü söyleyebilir.
    private func didHubSubmit(_ verdict: RemoteWriteVerdict, in id: TerminalID) -> Bool {
        guard verdict != .written else { return true }
        composer(for: id).notice = RemoteWriteVerdict.unconfirmedNotice
        return false
    }

    // MARK: - Mesaj kutusu

    /// Yazmaya hazır, boş bir kutu. `false` = yazılamaz; nedeni `notice`'ta.
    func preparePromptLine(_ id: TerminalID) async -> Bool {
        let composer = composer(for: id)
        await discardHubVerdict(id)
        let line = await settledPromptLine(id)
        switch line {
        case .unknown where hubWrites != nil:
            composer.notice = RemoteWriteVerdict.unseenNotice(agent: agentName(for: id))
            return false
        case .unknown, .empty:
            composer.unsentPaste = nil
            composer.pickedUpDraft = nil
            return true
        case .blocked:
            composer.notice = showsDialog(id)
                ? "\(agentName(for: id)) is waiting on another screen in the terminal. Finish it there, then send again."
                : "\(agentName(for: id)) isn't ready for a message yet — try again in a moment."
            // Kartı kullanıcıyı terminale yollar.
            watchScreen(id)
            return false
        case .draft(let text, let isComplete):
            let isKnown = isKnownLeftover(line, in: composer)
            guard isKnown || isComplete else {
                composer.notice = "The terminal prompt holds a draft that can't be moved here. Send or clear it in the terminal first."
                return false
            }
            guard await emptyPromptLine(id) else {
                composer.notice = "The terminal prompt holds unsent text. Clear it there, then send again."
                return false
            }
            composer.unsentPaste = nil
            composer.pickedUpDraft = nil
            if !isKnown { moveToDraft(text, in: id) }
            return true
        }
    }

    /// Kutu bir an görünmeyebilir (yeniden çizim) ya da ajan açılıyordur; açık
    /// bir diyalog ise kendiliğinden gitmez.
    private func settledPromptLine(_ id: TerminalID) async -> TerminalPromptLine {
        for attempt in 0..<Self.startupAttempts {
            let line = promptLine(id)
            guard line == .blocked else { return line }
            guard attempt < Self.settleAttempts || !showsDialog(id) else { break }
            try? await scheduler.sleep(Self.screenPoll)
        }
        return promptLine(id)
    }

    /// Kullanıcının terminale bıraktığı metin mi.
    func holdsForeignDraft(_ id: TerminalID) -> Bool {
        let line = promptLine(id)
        return line.draft != nil && !isKnownLeftover(line, in: composer(for: id))
    }

    /// Kutudaki metin bizim bıraktığımız ya da taslağa zaten aldığımız mı.
    private func isKnownLeftover(_ line: TerminalPromptLine, in composer: TerminalChatComposer) -> Bool {
        if let picked = composer.pickedUpDraft, line.holds(picked) { return true }
        guard let paste = composer.unsentPaste, let text = line.draft else { return false }
        // Uzun yapıştırma yalnız çip olarak görünür.
        let isOnlyChips = text.range(of: #"^(\[[^\]]+\]\s*)+$"#, options: .regularExpression) != nil
        return line.holds(paste) || isOnlyChips
    }

    /// Kullanıcının (ya da ajanın kuyruktan geri koyduğu) metni taslağa gelir;
    /// aynı mesajın bekleyen balonu düşer.
    func moveToDraft(_ text: String, in id: TerminalID) {
        let composer = composer(for: id)
        let line = TerminalPromptLine.draft(text, isComplete: true)
        sessions[id]?.pending.removeAll { line.contains($0.text) }
        composer.setDraft([composer.draft, text].filter { !$0.isEmpty }.joined(separator: "\n"))
        composer.notice = "Unsent text from the terminal was moved here."
    }

    /// Kutuyu boşaltır ve boşaldığını ekrandan doğrular. İmleç metnin ortasında
    /// olabilir: ⌃U öncesini, ⌃K sonrasını siler.
    func emptyPromptLine(_ id: TerminalID) async -> Bool {
        let keys = String(repeating: Self.killBefore, count: Self.clearPresses)
            + String(repeating: Self.killAfter, count: Self.clearPresses)
        for _ in 0..<Self.clearRounds {
            switch promptLine(id) {
            case .unknown where hubWrites != nil: return false
            case .unknown, .empty: return true
            case .blocked: return false
            case .draft: break
            }
            guard composerAvailability(id).acceptsInput, terminals.write(keys: keys, to: id) else { return false }
            try? await scheduler.sleep(Self.clearSettle)
        }
        return promptLine(id) == .empty
    }

    /// Yazılan metin kutuya düştü mü: iki ardışık okumada aynı, dolu kutu.
    /// Yerelde okunamayan ekranda beklenmez; uzakta hub yapıştırmayı reddettiyse
    /// hemen, ayna okunamıyorsa birkaç yoklamada "düşmedi" denir.
    func hasLanded(_ id: TerminalID) async -> Bool {
        if case .refused? = await settleHubWrites(id) { return false }
        let isRemote = hubWrites != nil
        var previous: String?
        var unseen = 0
        for _ in 0..<Self.landingAttempts {
            guard composerAvailability(id).acceptsInput else { return false }
            switch promptLine(id) {
            case .unknown where isRemote:
                previous = nil
                unseen += 1
                guard unseen < Self.unseenAttempts else {
                    composer(for: id).notice = RemoteWriteVerdict.unseenNotice(agent: agentName(for: id))
                    return false
                }
            case .unknown: return true
            case .draft(let text, _) where text == previous: return true
            case .draft(let text, _): previous = text
            case .empty, .blocked: previous = nil
            }
            try? await scheduler.sleep(Self.screenPoll)
        }
        return false
    }

    /// Enter'dan sonra kutu boşaldı mı. Sıradaki gönderim eski metni görüp
    /// kullanıcının taslağı sanmasın; boşalmadıysa mesaj gönderilmemiştir.
    /// Codex tanımadığı komutu da kutuda bırakır: o hemen silinir.
    func hasLeftPrompt(_ text: String, in id: TerminalID) async -> Bool {
        // Hub Enter'ı reddettiyse mesaj gitmemiştir; kutudaki metin sonraki gönderimde silinir.
        let verdict = await settleHubWrites(id)
        if case .refused? = verdict { return false }
        let command = provider(of: id) == .codex ? TerminalChatSlashCommands.parse(text).map { "/" + $0.name } : nil
        for _ in 0..<Self.submissionAttempts {
            let line = promptLine(id)
            if line == .unknown, let verdict { return didHubSubmit(verdict, in: id) }
            guard case .draft = line else { return true }
            if let command, CodexScreen.rejectedCommand(in: liveScreen(id), command) {
                composer(for: id).notice = "Codex doesn't know \(command)."
                _ = await emptyPromptLine(id)
                return false
            }
            try? await scheduler.sleep(Self.screenPoll)
        }
        if case .draft = promptLine(id) { return false }
        return true
    }

    // MARK: - Chat'in açılıp kapanması

    /// Açılış terminale hiçbir şey yazmaz: kutudaki yarım metin taslağa
    /// KOPYALANIR, terminaldeki kopyası ancak gönderimde silinir.
    func chatOpened(_ id: TerminalID) {
        loadCodexCatalog(id)
        refreshPermissionMode(id)
        let composer = composer(for: id)
        let line = promptLine(id)
        if line == .blocked { watchScreen(id) }
        // Kutudaki metin Lumi'nin yazmakta olduğu (ya da yarım kalan) mesaj olabilir.
        guard !composer.hasContent, !composer.isSending, !isKnownLeftover(line, in: composer),
              case .draft(let text, true) = line else { return }
        composer.setDraft(text)
        composer.pickedUpDraft = text
    }

    /// Süren gönderim ve cevap kesilmez (store'dadırlar). Chat'in açtığı geri
    /// sarma ekranı kapanır: kullanıcı bilmediği bir menüye dönmesin.
    func chatClosed(_ id: TerminalID) {
        let composer = composer(for: id)
        if let picked = composer.pickedUpDraft, composer.draft == picked {
            composer.setDraft("")
            composer.pickedUpDraft = nil
        }
        if composer.rewind != nil { cancelRewind(id) }
        composer.watchesScreen = false
        composer.awaitsPlanMenu = false
        setScreenMenuOpen(false, for: id)
    }
}
