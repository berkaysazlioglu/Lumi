import Foundation
import LumiKit

/// Codex'in model, effort ve izin seçicilerini chat'ten sürmek (karar 214).
/// Doğrudan komutları yoktur (`/model x` yazılamaz): ekran açılır, işaret
/// aranan satıra taşınır ve ancak orada olduğu görülünce seçilir. Beklenmeyen
/// bir ekran çıkarsa hiçbir şey seçilmez, açılan ekranlar kapatılır.
extension TerminalChatStore {
    private nonisolated static let pickerRowLimit = 60
    private nonisolated static let menuDepth = 4
    private nonisolated static let moreEfforts = "More reasoning…"
    /// `s`: yalnız bu oturum. Enter kullanıcının varsayılanını değiştirirdi.
    private nonisolated static let sessionOnly = "s"
    nonisolated static let defaultOnlyNotice =
        "Codex would save this as your default here, so nothing was changed — choose the model in the terminal."
    private nonisolated static let permissionCommand = "/permissions"
    private nonisolated static let modelCommand = "/model"

    // MARK: - Durum

    func refreshCodexStatus(_ id: TerminalID) {
        let composer = composer(for: id)
        loadCodexCatalog(id)
        let screen = liveScreen(id)
        if let isPlan = CodexScreen.isPlanMode(in: screen), composer.isCodexPlanMode != isPlan { composer.isCodexPlanMode = isPlan }
        if let status = CodexScreen.status(in: screen), composer.codexStatus != status { composer.codexStatus = status }
    }

    /// Listeler dosyadan bir kez okunur; Codex'e istek gitmez.
    func loadCodexCatalog(_ id: TerminalID) {
        let composer = composer(for: id)
        guard let codexCatalog, !composer.hasLoadedCodexCatalog, let meta = terminals.meta(for: id), meta.chatProvider == .codex else { return }
        composer.hasLoadedCodexCatalog = true
        Task { [weak composer] in
            composer?.codexModels = await codexCatalog.models(codexHome: meta.codexHome)
            composer?.codexSkills = await codexCatalog.skills(codexHome: meta.codexHome, repoPath: meta.repoPath)
        }
    }

    // MARK: - İzin

    func pickCodexPermission(_ mode: CodexPermissionMode, in id: TerminalID) async {
        await drivingPicker(id, failure: "The permission couldn't be changed from here — use /permissions in the terminal.") {
            guard await open(Self.permissionCommand, .permissions, in: id),
                  await mark(mode.menuLabel, in: .permissions, id), terminals.press(.enter, in: id),
                  let isWarning = await waitForLiveScreen(id, { screen -> Bool? in
                      if CodexScreen.composer(isVisibleIn: screen) { return false }
                      return CodexScreen.menu(in: screen) != nil && CodexScreen.picker(in: screen) != .permissions ? true : nil
                  }) else { return false }
            // Tam erişim uyarısını kullanıcı kendisi onaylar: kart olarak görünür.
            composer(for: id).pendingPermission = mode
            if isWarning {
                setScreenMenuOpen(true, for: id)
                refreshDecision(id)
            } else {
                confirmPendingPermission(id, accepted: true)
            }
            return true
        }
    }

    func confirmPendingPermission(_ id: TerminalID, accepted: Bool) {
        let composer = composer(for: id)
        guard let mode = composer.pendingPermission else { return }
        composer.pendingPermission = nil
        if accepted { composer.pickedPermission = .init(mode: mode, replacing: sessions[id]?.codexPermission) }
    }

    /// Plan modu ⇧⇥ ile açılıp kapanır.
    func leaveCodexPlanMode(_ id: TerminalID) async {
        await drivingPicker(id, failure: "Plan mode couldn't be turned off from here — use ⇧⇥ in the terminal.") {
            guard canWrite(id), CodexScreen.isPlanMode(in: liveScreen(id)) == true else { return true }
            guard terminals.write(keys: Self.backTab, to: id) else { return false }
            return await waitForLiveScreen(id) { CodexScreen.isPlanMode(in: $0) == false ? true : nil } != nil
        }
    }

    // MARK: - Model ve effort

    /// `model` yoksa şimdiki modelin effort'u değişir; `effort` yoksa şimdiki
    /// seviye (yeni modelde yoksa onun varsayılanı) kalır.
    @discardableResult
    func pickCodexModel(_ model: CodexModel?, effort: String?, in id: TerminalID) async -> Bool {
        let wanted = effort ?? codexEffortID(id)
        return await drivingPicker(id, failure: "Codex's model picker didn't respond as expected — choose the model in the terminal.") {
            guard await open(Self.modelCommand, .model, in: id) else { return false }
            if let model, !(await mark(model.displayName, in: .model, id)) { return false }
            guard terminals.press(.enter, in: id),
                  await waitForLiveScreen(id, { CodexScreen.picker(in: $0) == .effort ? true : nil }) != nil else { return false }
            if let wanted, model == nil || model?.efforts.contains(wanted) == true {
                guard await markEffort(wanted, in: id) else { return false }
            }
            // Karar 214: seçim yalnız bu oturum içindir. `s session` sunulmuyorsa
            // Enter kullanıcının varsayılanını yazardı: basılmaz, seçici kapatılır.
            guard CodexScreen.offersSessionOnly(liveScreen(id)) else {
                composer(for: id).notice = Self.defaultOnlyNotice
                return false
            }
            guard terminals.write(keys: Self.sessionOnly, to: id) else { return false }
            return await waitForPrompt(id)
        }
    }

    private func markEffort(_ effort: String, in id: TerminalID) async -> Bool {
        guard CodexEffort.isAdvanced(effort) else { return await mark(CodexEffort.title(effort), in: .effort, id) }
        guard await mark(Self.moreEfforts, in: .effort, id), terminals.press(.enter, in: id),
              await waitForLiveScreen(id, { CodexScreen.picker(in: $0) == .advancedEffort ? true : nil }) != nil else { return false }
        return await mark(CodexEffort.title(effort), in: .advancedEffort, id)
    }

    // MARK: - Ekranı sürmek

    /// `false` = hiçbir şey değişmedi (ajan müsait değildi ya da ekran beklenmedik).
    @discardableResult
    private func drivingPicker(_ id: TerminalID, failure: String, _ steps: () async -> Bool) async -> Bool {
        let composer = composer(for: id)
        guard composerAvailability(id) == .ready(isWorking: false), !composer.isSending, !composer.isSwitchingMode,
              !isRewindOpen(id) else { return false }
        composer.isSwitchingMode = true
        defer { composer.isSwitchingMode = false }
        return await driving(id) {
            guard await isAgentReady(id, "nothing was changed") else { return false }
            if await steps() {
                refreshCodexStatus(id)
                return true
            }
            composer.pendingPermission = nil
            await closeCodexMenus(id)
            composer.notice = composer.notice ?? failure
            // Tanınmayan ekran açık kaldıysa kartı kullanıcıyı terminale yollar.
            if promptLine(id) == .blocked { watchScreen(id) }
            return false
        }
    }

    private func open(_ command: String, _ picker: CodexScreen.Picker, in id: TerminalID) async -> Bool {
        guard await deliver(text: command, imagePaths: [], to: id) else { return false }
        return await waitForLiveScreen(id) { CodexScreen.picker(in: $0) == picker ? true : nil } != nil
    }

    /// İşareti ↓ ile satıra taşır; liste başa sarınca satır yoktur. Chat
    /// kapandıysa vazgeçilir: terminalde artık kullanıcı yazıyor.
    private func mark(_ label: String, in picker: CodexScreen.Picker, _ id: TerminalID) async -> Bool {
        var seen: Set<String> = []
        for _ in 0..<Self.pickerRowLimit {
            let screen = liveScreen(id)
            guard isOpen(id), CodexScreen.picker(in: screen) == picker,
                  let marked = CodexScreen.markedLabel(in: screen) else { return false }
            if CodexScreen.isSameName(marked, label) { return true }
            guard seen.insert(marked).inserted, terminals.press(.down, in: id),
                  await waitForLiveScreen(id, attempts: 5, { screen in
                      CodexScreen.markedLabel(in: screen).flatMap { $0 == marked ? nil : true }
                  }) != nil else { return false }
        }
        return false
    }

    private func waitForPrompt(_ id: TerminalID) async -> Bool {
        await waitForLiveScreen(id) { CodexScreen.composer(isVisibleIn: $0) ? true : nil } != nil
    }

    /// Chat'in açtığı seçicileri birer Esc ile kapatır. Esc yalnız o seçici
    /// EKRANDAYKEN basılır: boş kutuda iki Esc eski mesajları açar, araya giren
    /// bir izin menüsünü ise reddederdi.
    func closeCodexMenus(_ id: TerminalID) async {
        for _ in 0..<Self.menuDepth {
            let screen = liveScreen(id)
            let isWarning = CodexScreen.menu(in: screen)?.title.hasPrefix(CodexScreen.fullAccessTitle) == true
            guard isWarning || CodexScreen.picker(in: screen) != nil else { return }
            terminals.press(.esc, in: id)
            _ = await waitForLiveScreen(id, attempts: 10) { $0 == screen ? nil : true }
        }
    }

    // MARK: - Gösterilen değerler

    /// Durum satırı her zaman günceldir; kullanıcı onu değiştirdiyse rollout.
    func codexModelID(_ id: TerminalID) -> String? {
        guard let title = composer(for: id).codexStatus?.modelTitle else { return sessions[id]?.modelID }
        return composer(for: id).codexModels.first { CodexScreen.isSameName($0.displayName, title) }?.id ?? sessions[id]?.modelID
    }

    func codexEffortID(_ id: TerminalID) -> String? {
        composer(for: id).codexStatus?.effortID ?? sessions[id]?.effortID
    }

    func codexPermission(_ id: TerminalID) -> CodexPermissionMode? {
        let known = sessions[id]?.codexPermission
        guard let picked = composer(for: id).pickedPermission, picked.replacing == known else { return known }
        return picked.mode
    }
}
