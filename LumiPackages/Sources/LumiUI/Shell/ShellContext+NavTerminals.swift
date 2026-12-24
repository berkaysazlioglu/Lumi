import LumiKit
import LumiState

/// Terminal yüzeyi intent'leri: açma, terminale gitme, Edit modu ve ajana
/// referans yapıştırma (karar 82/97/100/103/108/135/139/161).
///
/// "Bir terminale git" kuralları `TerminalNavigator`'dadır (LumiState); burada
/// yalnız kabuğun kapıları durur.
extension ShellContext {
    /// Terminale gitmenin kural seti — Projects, ⌃Tab, toast ve geçmiş aynı yolu
    /// kullanır.
    public var terminalNavigator: TerminalNavigator {
        TerminalNavigator(navigation: navigation, terminals: terminals, layout: layout)
    }

    /// Yüzeyden terminal açmanın TEK intent'i (top bar, boş durum, focus bar,
    /// dropdown). Repo yüzeyi kendi checkout'unda açar; All Terminals serbest
    /// terminali geçerli konumda açar (karar 108) — konum silinmişse store
    /// uyarır ve terminal açılmaz. Custom View (karar 135) çapa üyesinin
    /// checkout'unda açar ve terminal view'a katılır — o projeye ait olur.
    public func spawnTerminal(in scope: TerminalScope, command: String?, task: String? = nil) {
        let directory: String
        switch scope {
        case .repo(let repoPath):
            directory = repoPath
        case .all:
            guard let location = looseTerminals.locationForSpawn() else { return }
            directory = location
        case .custom(let view):
            // Boş view yoktur; çapa yoksa view o an silinmiş demektir.
            guard let anchor = terminals.spawnAnchor(in: view) else { return }
            terminals.spawn(in: anchor.repoPath, command: command, task: task, joining: view)
            return
        }
        terminals.spawn(in: directory, command: command, task: task)
    }

    /// Sidebar ajan satırı (karar 51): terminalin sekmesi açık değilse açılır,
    /// sonra minimize edilmişse geri getirilip odaklanır. Checkout zaten
    /// maximize modundaysa seçim aynı solo yüzeyde terminal değiştirir (karar
    /// 82). Serbest terminal repo tab'ı açmaz, All Terminals'ta öne gelir
    /// (karar 108); açık Custom View'ın üyesi view'dan çıkmaz (karar 135).
    public func focusAgent(_ meta: TerminalMeta) {
        terminalNavigator.goToAgent(meta)
    }

    /// Karar 161: ⌃Tab değiştiricisinin seçimi — toast tıklaması da bunu
    /// kullanır. Terminal açık yüzeyde (repo / All Terminals / Custom View)
    /// zaten varsa yüzey değişmez; yoksa `focusAgent` yolundan gidilir.
    public func switchToTerminal(_ id: TerminalID) {
        terminalNavigator.reveal(id)
    }

    /// Karar 97: Edit modunu aç/kapa. Çıkışta klavye odağı (Edit modunda grid'e
    /// alınmıştı) bu repo'nun son aktif terminaline geri verilir — global aktif
    /// terminal başka repo'da olabilir.
    public func toggleArrangingTerminals(in repoPath: String) {
        toggleArrangingTerminals(in: .repo(repoPath))
    }

    /// Kapsamlı hâli (karar 103): All Terminals'ta çıkış odağı o yüzeyin son
    /// aktif kartına döner.
    public func toggleArrangingTerminals(in scope: TerminalScope) {
        layout.toggleArranging(in: scope)
        guard !layout.isArranging(in: scope),
              let id = terminals.lastActiveVisible(in: scope) else { return }
        terminals.focus(id)
    }

    /// Karar 100: FileViewer seçiminin referansını ajan terminalinin prompt'una
    /// yapıştırır (göndermez), viewer'ı kapatır ve terminale odaklanır —
    /// kullanıcı sorusunu doğrudan yazmaya devam eder.
    public func mentionSelection(in target: TerminalMeta) {
        guard let reference = fileViewer.mentionReference, insert(reference, into: target) else { return }
        fileViewer.close()
        focusAgent(target)
    }

    /// Karar 139: yapıştırılan görselin `[Image #N]` referansını terminalin
    /// prompt'una yapıştırır (göndermez) ve terminale odaklanır.
    public func mentionPastedImage(_ image: ClaudePastedImage, in target: TerminalMeta) {
        guard insert(image.reference + " ", into: target) else { return }
        focusAgent(target)
    }

    /// Karar 211: kart chat görünümündeyse referans composer'a yazılır —
    /// terminale yapıştırmak onu görünmeyen prompt'ta bırakıyordu.
    private func insert(_ reference: String, into target: TerminalMeta) -> Bool {
        guard terminalChat.isOpen(target.id) else { return terminals.paste(reference, into: target.id) }
        terminalChat.insertReference(reference, into: target.id)
        return true
    }
}
