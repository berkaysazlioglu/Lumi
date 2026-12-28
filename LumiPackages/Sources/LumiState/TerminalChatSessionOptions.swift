import Foundation
import LumiKit
import LumiWire

/// Composer'ın alt satırındaki seçicilerin ajandan bağımsız hâli (karar 214).
/// Görünüm yalnız bunu çizer; Claude ve Codex'e özgü tuşlar store'dadır.
public struct TerminalChatOption: Sendable, Equatable, Identifiable {
    public let id: String
    public let title: String
    public let detail: String
    /// SF Symbol; boşsa çizilmez.
    public let icon: String
    /// Uyarı rengiyle yazılır (`Full access`).
    public let isWarning: Bool

    public init(id: String, title: String, detail: String = "", icon: String = "", isWarning: Bool = false) {
        self.id = id
        self.title = title
        self.detail = detail
        self.icon = icon
        self.isWarning = isWarning
    }
}

public struct TerminalChatPermissionState: Sendable, Equatable {
    public let current: TerminalChatOption
    /// Seçilebilenler; `current` listede olmayabilir (yalnız başlatırken verilen mod).
    public let options: [TerminalChatOption]
    public let isPlanMode: Bool
    public let isEnabled: Bool

    public init(current: TerminalChatOption, options: [TerminalChatOption], isPlanMode: Bool, isEnabled: Bool) {
        self.current = current
        self.options = options
        self.isPlanMode = isPlanMode
        self.isEnabled = isEnabled
    }
}

public struct TerminalChatModelState: Sendable, Equatable {
    /// Gösterilen model adı; bilinmiyorsa `nil`.
    public let modelTitle: String?
    public let currentModelID: String?
    public let models: [TerminalChatOption]
    public let currentEffortID: String?
    /// Artan sırayla; boşsa kaydırıcı çizilmez.
    public let efforts: [TerminalChatOption]
    /// `nil` = bu ajanda / modelde hızlı mod yok.
    public let isFast: Bool?
    public let isEnabled: Bool
    /// Seçim terminalde tamamlanır (doğrudan komutu yoksa).
    public let opensTerminal: Bool

    public init(
        modelTitle: String?, currentModelID: String?, models: [TerminalChatOption],
        currentEffortID: String?, efforts: [TerminalChatOption],
        isFast: Bool? = nil, isEnabled: Bool, opensTerminal: Bool = false
    ) {
        self.modelTitle = modelTitle
        self.currentModelID = currentModelID
        self.models = models
        self.currentEffortID = currentEffortID
        self.efforts = efforts
        self.isFast = isFast
        self.isEnabled = isEnabled
        self.opensTerminal = opensTerminal
    }
}

public extension TerminalChatStore {
    func permissionState(for id: TerminalID) -> TerminalChatPermissionState? {
        guard provider(of: id) != .codex else { return codexPermissionState(for: id) }
        guard let mode = permissionMode(for: id) else { return nil }
        let composer = composer(for: id)
        return TerminalChatPermissionState(
            current: mode.chatOption,
            options: ClaudePermissionMode.switchable.filter { $0 != .plan }.map(\.chatOption),
            isPlanMode: mode == .plan,
            isEnabled: !composer.isSwitchingMode && !composer.isSending
        )
    }

    private func codexPermissionState(for id: TerminalID) -> TerminalChatPermissionState? {
        guard screens != nil else { return nil }
        let composer = composer(for: id)
        return TerminalChatPermissionState(
            current: codexPermission(id)?.chatOption ?? .init(id: "", title: "Permissions", icon: "hand.raised"),
            options: CodexPermissionMode.switchable.map(\.chatOption),
            isPlanMode: composer.isCodexPlanMode,
            isEnabled: !composer.isSwitchingMode && !composer.isSending && composerAvailability(id) == .ready(isWorking: false)
        )
    }

    func pickPermission(_ optionID: String, in id: TerminalID) async {
        if provider(of: id) == .codex, let mode = CodexPermissionMode(rawValue: optionID) {
            await pickCodexPermission(mode, in: id)
        } else if let mode = ClaudePermissionMode(rawValue: optionID) {
            await switchPermissionMode(to: mode, in: id)
        }
    }

    /// Plan çipi: moddan çıkar (Claude'da Manual'a döner).
    func leavePlanMode(_ id: TerminalID) async {
        guard provider(of: id) != .codex else { return await leaveCodexPlanMode(id) }
        await switchPermissionMode(to: .manual, in: id)
    }

    func modelState(for id: TerminalID) -> TerminalChatModelState? {
        guard provider(of: id) != .codex else { return codexModelState(for: id) }
        guard canSwitchModel(id) else { return nil }
        let session = sessions[id]
        let current = ClaudeModelAlias.allCases.first { session?.modelName?.lowercased().contains($0.rawValue) == true }
        return TerminalChatModelState(
            modelTitle: session?.modelName,
            currentModelID: current?.rawValue,
            models: ClaudeModelAlias.allCases.map { TerminalChatOption(id: $0.rawValue, title: $0.displayName) },
            currentEffortID: session?.effort?.rawValue,
            efforts: ClaudeEffortLevel.allCases.map { TerminalChatOption(id: $0.rawValue, title: $0.displayName) },
            isEnabled: composerAvailability(id) == .ready(isWorking: false) && !composer(for: id).isSending
        )
    }

    /// Liste okunamadıysa seçim Codex'in kendi ekranında yapılır.
    private func codexModelState(for id: TerminalID) -> TerminalChatModelState? {
        let composer = composer(for: id)
        let currentID = codexModelID(id)
        let current = composer.codexModels.first { $0.id == currentID }
        return TerminalChatModelState(
            modelTitle: current?.chatTitle ?? composer.codexStatus?.modelTitle ?? currentID,
            currentModelID: currentID,
            models: composer.codexModels.map { TerminalChatOption(id: $0.id, title: $0.chatTitle) },
            currentEffortID: codexEffortID(id),
            efforts: (current?.efforts ?? []).map { TerminalChatOption(id: $0, title: CodexEffort.title($0)) },
            isEnabled: composerAvailability(id) == .ready(isWorking: false) && !composer.isSending && !composer.isSwitchingMode,
            opensTerminal: screens == nil || composer.codexModels.isEmpty
        )
    }

    /// `false` = komut yazılmadı (ajan müsait değildi); seçici bunu bildirir.
    @discardableResult
    func pickModel(_ optionID: String, in id: TerminalID) async -> Bool {
        guard provider(of: id) == .codex else {
            guard let alias = ClaudeModelAlias(rawValue: optionID) else { return false }
            return await switchModel(to: alias, in: id)
        }
        guard let model = composer(for: id).codexModels.first(where: { $0.id == optionID }), screens != nil else {
            return await openCodexModelPicker(id)
        }
        return await pickCodexModel(model, effort: nil, in: id)
    }

    @discardableResult
    func pickEffort(_ optionID: String, in id: TerminalID) async -> Bool {
        guard provider(of: id) == .codex else {
            guard let level = ClaudeEffortLevel(rawValue: optionID) else { return false }
            return await switchEffort(to: level, in: id)
        }
        guard screens != nil, CodexEffort.ids.contains(optionID) else { return await openCodexModelPicker(id) }
        return await pickCodexModel(nil, effort: optionID, in: id)
    }

    /// `/model` yazılır ve kart terminale döner: seçim orada tamamlanır.
    @discardableResult
    func openCodexModelPicker(_ id: TerminalID) async -> Bool {
        let isSent = await sendCommand("/model", to: id)
        // Komut yazılırken kullanıcı başka karta geçmiş olabilir: seçim ondan alınmaz.
        if isSent, isOpen(id) { toggle(id, selectingCard: false) }
        return isSent
    }

    func toggleFast(_ id: TerminalID) async {}
}

private extension CodexModel {
    /// `GPT-6-Astra` → `GPT-6 Astra` (Codex'in ekranındaki yazım).
    var chatTitle: String {
        displayName.replacingOccurrences(of: #"(\d)-(\D)"#, with: "$1 $2", options: .regularExpression)
    }
}

private extension CodexPermissionMode {
    /// Orca'nın adları, ikonları ve açıklamaları.
    var chatOption: TerminalChatOption {
        switch self {
        case .ask:
            .init(id: rawValue, title: "Ask for approval",
                  detail: "Asks before edits or commands it isn't already allowed to make", icon: "hand.raised")
        case .autoReview:
            .init(id: rawValue, title: "Approve for me", detail: "Reviews approval requests for you", icon: "checkmark.shield")
        case .fullAccess:
            .init(id: rawValue, title: "Full access", detail: "Never asks; can edit any file and use the network",
                  icon: "exclamationmark.shield", isWarning: true)
        case .readOnly:
            .init(id: rawValue, title: "Read only", detail: "Asks before every edit and before using the internet", icon: "eye")
        }
    }
}

private extension ClaudePermissionMode {
    /// Orca'nın adları, ikonları ve açıklamaları.
    var chatOption: TerminalChatOption {
        switch self {
        case .manual:
            .init(id: rawValue, title: "Ask for approval",
                  detail: "Asks before edits and commands your settings don't allow", icon: "hand.raised")
        case .acceptEdits:
            .init(id: rawValue, title: "Accept edits",
                  detail: "Approves file edits and file commands; asks for the rest", icon: "pencil.line")
        case .plan:
            .init(id: rawValue, title: "Plan", detail: "Plans first; makes no changes", icon: "pencil.and.ruler")
        case .auto:
            .init(id: rawValue, title: "Approve for me", detail: "Reviews approval requests for you", icon: "checkmark.shield")
        case .bypassPermissions:
            .init(id: rawValue, title: "Full access", detail: "Never asks", icon: "exclamationmark.shield", isWarning: true)
        case .dontAsk:
            .init(id: rawValue, title: "Don't ask", detail: "Denies what your settings don't allow", icon: "nosign")
        }
    }
}
