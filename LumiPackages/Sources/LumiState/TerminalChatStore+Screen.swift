import Foundation
import LumiKit

/// Claude'un TUI'sini chat'ten sürmenin ortak parçaları (karar 211): ekranı
/// okumak, bir ekranı beklemek, terminaldeki prompt'u boşaltmak ve izin modu.
extension TerminalChatStore {
    nonisolated static let screenPoll: Duration = .milliseconds(100)
    /// Bir ekranın açılması için en çok bu kadar yoklama (~3 sn).
    nonisolated static let screenAttempts = 30
    private nonisolated static let backTab = "\u{1B}[Z"
    private nonisolated static let killLine = "\u{15}"
    /// Uzun satır TUI'de sarılır ve ⌃U görünen satırı siler; en dar kart payı.
    private nonisolated static let narrowestPrompt = 20

    func screen(_ id: TerminalID) -> [String] {
        screens?.screenLines(id) ?? []
    }

    /// Koşul sağlanana kadar ekranı yoklar; `nil` = süresinde sağlanmadı.
    func waitForScreen<Value>(
        _ id: TerminalID, attempts: Int = screenAttempts, _ read: ([String]) -> Value?
    ) async -> Value? {
        for _ in 0..<attempts {
            if let value = read(screen(id)) { return value }
            do { try await scheduler.sleep(Self.screenPoll) } catch { return nil }
        }
        return read(screen(id))
    }

    /// TUI'nin prompt'unda kalan metni siler (⌃U satır siler; fazlası zararsız).
    func clearTerminalPrompt(_ id: TerminalID, holding text: String) {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        let presses = lines.reduce(2) { $0 + 2 + 2 * ($1.count / Self.narrowestPrompt) }
        terminals.write(keys: String(repeating: Self.killLine, count: presses), to: id)
    }
}

// MARK: - İzin modu

public extension TerminalChatStore {
    func permissionMode(for id: TerminalID) -> ClaudePermissionMode? {
        composer(for: id).permissionMode ?? sessions[id]?.permissionMode
    }

    /// Mod terminalden (⇧⇥) de değişir ve o an hiçbir kayıt düşmez: görünüm
    /// açılırken ve durum değiştikçe ekrandan okunur.
    func refreshPermissionMode(_ id: TerminalID) {
        let composer = composer(for: id)
        guard !composer.isSwitchingMode, let mode = ClaudePermissionMode.onScreen(screen(id)),
              composer.permissionMode != mode else { return }
        composer.permissionMode = mode
    }

    /// Claude Code modu yalnız ⇧⇥ ile sırayla değiştirir: istenen mod ekranda
    /// görünene kadar basılır; tur tamamlandıysa bu oturumda yoktur.
    func switchPermissionMode(to target: ClaudePermissionMode, in id: TerminalID) async {
        let composer = composer(for: id)
        guard composerAvailability(id).acceptsInput, !composer.isSending, !composer.isSwitchingMode else { return }
        composer.isSwitchingMode = true
        defer { composer.isSwitchingMode = false }
        composer.notice = nil
        guard await terminals.isClaudeInForeground(id) != false,
              var current = ClaudePermissionMode.onScreen(screen(id)) else {
            composer.notice = "The permission mode can't be changed from here right now — use ⇧⇥ in the terminal."
            return
        }
        let start = current
        repeat {
            guard current != target else { break }
            guard composerAvailability(id).acceptsInput, terminals.write(keys: Self.backTab, to: id) else { break }
            let previous = current
            guard let next = await waitForScreen(id, attempts: 10, { lines in
                ClaudePermissionMode.onScreen(lines).flatMap { $0 == previous ? nil : $0 }
            }) else { break }
            current = next
        } while current != start
        composer.permissionMode = current
        if current != target {
            composer.notice = "\(target.displayName) mode isn't available in this session."
        }
    }
}
