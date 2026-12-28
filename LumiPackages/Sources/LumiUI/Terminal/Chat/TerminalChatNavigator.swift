import LumiKit
import LumiState
import SwiftUI

/// Bir sohbet listesindeki yer (karar 214): rayın etkin mesajı, "şu satıra git"
/// isteği ve gidilen balonun parlaması. Listeden ayrıdır ki kaydırdıkça satırlar
/// değil yalnız bunu okuyan küçük görünümler çizilsin.
@MainActor
@Observable
final class TerminalChatNavigator {
    /// Görünen alanın en üstündeki satır; kaydırma durunca yazılır.
    var topRowID: String?
    var isAtEnd = true
    var isFarFromEnd = false
    /// Görünen alanın üstüne getirilecek satır.
    private(set) var topRequest: TerminalChatRevealRequest?
    private(set) var flash: TerminalChatRevealRequest?
    @ObservationIgnored private var serial = 0

    /// Satır pencerenin dışındaysa önce pencere taşınır, sonra liste ona gider.
    func jump(to entryID: String, in id: TerminalID, store: TerminalChatStore) {
        serial += 1
        store.reveal(entryID: entryID, in: id)
        topRequest = TerminalChatRevealRequest(entryID: entryID, serial: serial)
        flash = topRequest
    }

    /// Liste başka bir yoldan (arka plan görevi, cevap verilen mesaj) bu satıra
    /// kaydı: geldiği yer kısa süre vurgulanır.
    func highlight(_ entryID: String) {
        serial += 1
        flash = TerminalChatRevealRequest(entryID: entryID, serial: serial)
    }

    func endFlash(_ request: TerminalChatRevealRequest) {
        if flash == request { flash = nil }
    }
}

/// Gidilen satırın çevresinde kısa süre duran halka: kullanıcı mesajında balonu,
/// öteki satırlarda (araç, ajan, cevap) satırın kendisini sarar.
struct TerminalChatFlashRing: View {
    let entryID: String
    var radius: CGFloat = Theme.Chat.bubbleRadius
    /// Halka satırın bu kadar dışından geçer (metne yapışmasın).
    var outset: CGFloat = 0

    @Environment(\.chatNavigator) private var navigator

    var body: some View {
        if let flash = navigator?.flash, flash.entryID == entryID {
            Ring(radius: radius, onEnd: { navigator?.endFlash(flash) })
                .padding(-outset)
                .id(flash.serial)
        }
    }

    private struct Ring: View {
        let radius: CGFloat
        let onEnd: () -> Void
        @State private var isFading = false
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            RoundedRectangle(cornerRadius: radius)
                .stroke(Theme.Chat.flash, lineWidth: Theme.Chat.flashWidth)
                .opacity(isFading ? 0 : 1)
                .animation(reduceMotion ? nil : .easeOut(duration: Theme.Motion.flashFade), value: isFading)
                .allowsHitTesting(false)
                .task {
                    try? await Task.sleep(for: Theme.Motion.flashHold)
                    guard !Task.isCancelled else { return }
                    isFading = true
                    try? await Task.sleep(for: .seconds(Theme.Motion.flashFade))
                    guard !Task.isCancelled else { return }
                    onEnd()
                }
        }
    }
}

private struct ChatNavigatorKey: EnvironmentKey {
    static let defaultValue: TerminalChatNavigator? = nil
}

extension EnvironmentValues {
    /// Listenin gezgini; sınıf olduğu için ortamda taşınması satırları çizdirmez.
    var chatNavigator: TerminalChatNavigator? {
        get { self[ChatNavigatorKey.self] }
        set { self[ChatNavigatorKey.self] = newValue }
    }
}
