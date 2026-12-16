import LumiKit

/// 6 durumlu, provider-agnostic terminal durum makinesi (birebir port).
/// Saf mantıktır; io queue'ya confine edilerek kullanılır, kendi senkronizasyonu yoktur.
/// Girdileri hook etkileri, Codex'in OSC 7501 raporu (karar 189) ve (hook'suz
/// Claude'da) OSC başlığıdır; Codex'in çıktı sessizliği / Enter sezgileri
/// karar 176 ile kalktı.
final class StatusStateMachine {
    private(set) var status: TerminalStatus = .idle
    private var focused = false
    private var windowFocused = true

    /// Aynı duruma geçiş no-op'tur; onChange yalnızca gerçek değişimde tetiklenir.
    var onChange: ((TerminalStatus) -> Void)?

    private var isEffectivelyFocused: Bool { focused && windowFocused }

    func onTitleChange(isWorking: Bool) {
        if isWorking {
            transition(to: .working)
        } else {
            guard status == .working else { return }
            transition(to: isEffectivelyFocused ? .waitingFocused : .waitingUnseen)
        }
    }

    /// Turn hatayla bitti (OSC 7501 `error`, karar 189). Bir sonraki
    /// `working` ya da oturum sınırı hatayı kaldırır.
    func onTurnFailed() {
        transition(to: .error)
    }

    func onFocus() {
        focused = true
        applyFocusGain()
    }

    func onBlur() {
        focused = false
        dropFocusedToSeen()
    }

    func onWindowFocus() {
        windowFocused = true
        applyFocusGain()
    }

    func onWindowBlur() {
        windowFocused = false
        dropFocusedToSeen()
    }

    func onExit(code: Int32) {
        transition(to: code == 0 ? .idle : .error)
    }

    func reset() {
        transition(to: .idle)
    }

    private func applyFocusGain() {
        guard isEffectivelyFocused else { return }
        if status == .waitingUnseen || status == .waitingSeen {
            transition(to: .waitingFocused)
        }
    }

    private func dropFocusedToSeen() {
        if status == .waitingFocused {
            transition(to: .waitingSeen)
        }
    }

    private func transition(to newStatus: TerminalStatus) {
        guard newStatus != status else { return }
        status = newStatus
        onChange?(newStatus)
    }
}
