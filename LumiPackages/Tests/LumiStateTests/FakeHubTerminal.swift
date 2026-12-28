import Foundation
import LumiKit
import LumiTestSupport
@testable import LumiState

/// Hub'daki terminal, controller'ın gözünden (karar 215): iki ekran vardır — hub'ın
/// canlısı ve controller'ın geriden gelen aynası. Yazım aynaya bakılarak yollanır
/// (gerçek `RemoteWriteLane`), hub kuralı (`TerminalScreenGuard`) canlı ekranına uygular.
@MainActor
final class FakeHubTerminal: TerminalScreenReading, RemoteWriteConfirming {
    /// Controller'ın gördüğü; `nil` = ayna hazır değil (ilk görüntü gelmedi, bağlantı koptu).
    var mirror: TerminalScreen?
    /// Hub'ın şu anki ekranı.
    var live: TerminalScreen
    /// Doluysa hub'ın hükmünün yerine geçer; `nil` dönerse kural işler.
    var verdict: ((String) -> RemoteWriteVerdict?)?
    /// Hub'ın yazdığı tuşa TUI'nin tepkisi.
    var onWritten: ((String) -> Void)?
    /// Yazım yoldayken, hüküm dönmeden.
    var onSent: ((String) async -> Void)?
    /// Hub'a ulaşan yazımlar.
    private(set) var sent: [String] = []
    /// Hub'ın terminale yazdıkları.
    private(set) var written: [String] = []

    private let provider: AgentProvider
    private lazy var lane = RemoteWriteLane { [unowned self] write in await receive(write) }

    init(_ screen: TerminalScreen, provider: AgentProvider) {
        (live, mirror) = (screen, screen)
        self.provider = provider
    }

    /// Ekran iki tarafta da değişti.
    func show(_ screen: TerminalScreen) {
        (live, mirror) = (screen, screen)
    }

    /// Hub'ın ekranı aynaya ulaştı.
    func sync() {
        if mirror != nil { mirror = live }
    }

    func write(_ text: String) throws {
        guard let mirror else { throw RemoteControllerError.notConnected }
        lane.write(.init(text: text, expecting: TerminalScreenGuard.read(mirror, provider: provider)))
    }

    private func receive(_ write: RemoteWriteLane.Write) async -> RemoteWriteVerdict {
        sent.append(write.text)
        await onSent?(write.text)
        if let forced = verdict?(write.text) { return forced }
        guard TerminalScreenGuard.read(live, provider: provider) == write.expecting else {
            return .refused(RemoteChatError.screenChanged)
        }
        written.append(write.text)
        onWritten?(write.text)
        return .written
    }

    // MARK: - Store'un gördüğü yüz

    func screen(_ id: TerminalID) -> TerminalScreen { mirror ?? TerminalScreen(lines: []) }
    func screenLines(_ id: TerminalID) -> [String] { screen(id).lines }
    func settleWrites(to id: TerminalID) async -> RemoteWriteVerdict { await lane.settle() }
}
