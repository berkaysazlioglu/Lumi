import Foundation
import LumiKit
import LumiTestSupport

/// Yazılan tuşlara gerçek Codex 0.180 gibi tepki veren küçük TUI (karar 214):
/// kutu, `/permissions` ve `/model` seçicileri, tam erişim uyarısı, sorular ve
/// eski mesajlar arasında gezinme.
@MainActor
final class FakeCodexTUI {
    enum Surface: Equatable {
        case composer
        case permissions
        case fullAccessWarning
        case models
        case efforts
        case question(Int)
        case submitUnanswered
        case browsing(Int)
        case other(TerminalScreen)
    }

    var surface = Surface.composer
    var typed = ""
    var footer = CodexScreens.footer
    /// Gönderilen mesajlar (Enter kutudayken).
    private(set) var submitted: [String] = []
    /// Menülerde basılan rakam ve harfler.
    private(set) var picks: [String] = []
    /// Boş kutuda, çalışmıyorken basılan Esc sayısı.
    private(set) var idleEscapes = 0
    var history: [String] = []
    var unknownCommands: Set<String> = []
    /// Enter'ı yutan TUI.
    var ignoresEnter = false
    /// Effort ekranı `s session` sunuyor mu; sunmayan sürümde Enter varsayılanı yazar.
    var offersSessionOnly = true

    private let permissionRows = ["Ask for approval", "Approve for me", "Full Access", "Read Only"]
    private let modelRows = ["GPT-6.3 Astra", "GPT-6 Astra", "GPT-6 Sol"]
    private let effortRows = ["Low", "Medium", "High", "Extra high", "More reasoning…"]
    private var mark = 0
    private(set) var model = "GPT-6 Astra"
    private(set) var effort = "low"
    private(set) var permission = "Ask for approval"
    private var pickedModel = ""
    private var isArmed = false
    private var rejected: String?
    let questionTitles = ["Which scope should I use?", "Which name fits?"]
    private var isTypingNote = false

    func receive(_ keys: String) {
        rejected = nil
        if keys.hasPrefix(PromptInjection.pasteStart) {
            let text = keys.dropFirst(PromptInjection.pasteStart.count).dropLast(PromptInjection.pasteEnd.count)
            if surface == .composer { typed += text }
            return
        }
        switch surface {
        case .composer: receiveInComposer(keys)
        case .browsing(let index): receiveWhileBrowsing(keys, at: index)
        case .question(let index): receiveAnswer(keys, for: index)
        case .submitUnanswered: if keys == "\r" { surface = .composer }
        case .permissions, .models, .efforts, .fullAccessWarning: receiveInMenu(keys)
        case .other: if keys == "\u{1B}" { surface = .composer }
        }
    }

    private func receiveInComposer(_ keys: String) {
        switch keys {
        case "\r": submit()
        case "\u{1B}":
            idleEscapes += 1
            if isArmed, !history.isEmpty { surface = .browsing(history.count - 1) }
            isArmed.toggle()
        case "\u{1B}[Z": footer = footer.contains("Plan mode") ? CodexScreens.footer : CodexScreens.footer + "   Plan mode (⇧tab to cycle)"
        case _ where keys.contains("\u{15}"): typed = ""
        case _ where !keys.hasPrefix("\u{1B}"): typed += keys
        default: break
        }
    }

    private func submit() {
        guard !ignoresEnter else { return }
        let text = typed.trimmingCharacters(in: .whitespaces)
        typed = ""
        switch text {
        case "/permissions": surface = .permissions; mark = permissionRows.firstIndex(of: permission) ?? 0
        case "/model": surface = .models; mark = modelRows.firstIndex(of: model) ?? 0
        case _ where unknownCommands.contains(text): (typed, rejected) = (text, text)
        default: submitted.append(text); history.append(text)
        }
    }

    private func receiveInMenu(_ keys: String) {
        let count = surface == .permissions ? permissionRows.count : surface == .models ? modelRows.count : effortRows.count
        switch keys {
        case "\u{1B}[B": mark = (mark + 1) % count
        case "\u{1B}": surface = surface == .fullAccessWarning ? .permissions : .composer
        case "\r", "s": choose(keys)
        case "1" where surface == .fullAccessWarning: picks.append(keys); permission = "Full Access"; surface = .composer
        case "2" where surface == .fullAccessWarning: picks.append(keys); surface = .permissions
        default: picks.append(keys)
        }
    }

    private func choose(_ key: String) {
        switch surface {
        case .permissions where permissionRows[mark] == "Full Access": surface = .fullAccessWarning
        case .permissions: permission = permissionRows[mark]; surface = .composer
        case .models: pickedModel = modelRows[mark]; surface = .efforts; mark = 1
        case .efforts:
            picks.append(key)
            (model, effort) = (pickedModel, CodexEffort.ids.first { CodexEffort.title($0) == effortRows[mark] } ?? "?")
            footer = CodexScreens.footer.replacingOccurrences(of: "GPT-6 Astra low", with: "\(model) \(effort)")
            surface = .composer
        default: break
        }
    }

    private func receiveWhileBrowsing(_ keys: String, at index: Int) {
        switch keys {
        case "\u{1B}[D": surface = .browsing(max(0, index - 1))
        case "\u{1B}": surface = .composer
        case "\r":
            typed = history[index]
            history.removeSubrange(index...)
            surface = .composer
        default: break
        }
    }

    private func receiveAnswer(_ keys: String, for index: Int) {
        let advance = { [self] in
            isTypingNote = false
            surface = index + 1 < questionTitles.count ? .question(index + 1) : picks.contains("skip") ? .submitUnanswered : .composer
        }
        switch keys {
        case "\t": isTypingNote = true
        case "\u{7F}": picks.append("skip")
        case "\u{1B}": surface = .composer
        case "\u{1B}[C", "\r": advance()
        case _ where Int(keys) != nil: picks.append(keys); advance()
        default: break
        }
    }

    // MARK: - Ekran

    func screen() -> TerminalScreen {
        switch surface {
        case .composer:
            if let rejected { return CodexScreens.rejected(rejected) }
            if isArmed { return CodexScreens.rewindArmed }
            return typed.isEmpty && footer == CodexScreens.footer ? CodexScreens.idle : CodexScreens.composer(typed, footer: footer)
        case .permissions: return picker("Update Model Permissions", permissionRows, footer: "enter select · esc back")
        case .models: return picker("Select Model and Effort", modelRows, footer: "enter select · esc back")
        case .efforts:
            let footer = offersSessionOnly ? "enter default · s session · esc back" : "enter default · esc back"
            return picker("Select Reasoning Level for \(pickedModel)", effortRows, footer: footer)
        case .fullAccessWarning: return CodexScreens.fullAccessWarning
        case .question(let index): return CodexScreens.question(index + 1, title: questionTitles[index], typing: isTypingNote)
        case .submitUnanswered: return CodexScreens.submitUnanswered
        case .browsing(let index): return browsing(index)
        case .other(let screen): return screen
        }
    }

    private func picker(_ title: String, _ rows: [String], footer: String) -> TerminalScreen {
        let options = rows.enumerated().map { ($0 == mark ? "▓› " : "  ") + "\($0 + 1). \($1)   detail" }
        return TerminalScreenFixture.screen((["  " + title, "", ""] + options + ["", "  " + footer]).joined(separator: "\n"))
    }

    private func browsing(_ selected: Int) -> TerminalScreen {
        let rows = history.enumerated().map { index, prompt in index == selected ? "~› ⟦\(prompt)⟧" : "~› \(prompt)" }
        return TerminalScreenFixture.screen(rows.joined(separator: "\n\n") + "\n\n  Browsing transcript · ↵ rewind · esc back")
    }
}
