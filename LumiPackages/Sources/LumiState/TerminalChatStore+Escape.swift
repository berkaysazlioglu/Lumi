import Foundation
import LumiKit

/// Mesaj kutusunda Esc'in sırası (karar 214): önce açık geçici katman, sonra
/// menüler ve cevap şeridi, EN SON koşan tur. Eskiden Esc açık paneli bilmiyordu:
/// ajan çalışırken hap panelini, aramayı ya da `/btw` panelini kapatmak için
/// basılan tuş turu kesiyordu.
///
/// Görev listesi (`Tasks 2/5`) katman DEĞİLDİR: dışarı tıkla kapanmayan, açık
/// bırakılan kalıcı bir durumdur. Zincirde olsaydı listeyi açık tutan kullanıcının
/// turu durdurmak için bastığı ilk Esc yalnız listeyi katlardı.
public extension TerminalChatStore {
    /// `true` = tuş tüketildi. Boştayken tuş sisteme kalır; karar beklenirken
    /// Esc "reddet" demek olurdu — terminale gitmez ama tüketilir.
    func escape(_ id: TerminalID) -> Bool {
        if dismissTopLayer(id) { return true }
        let composer = composer(for: id)
        if composer.mentionMenu != nil {
            dismissMentions(id)
            return true
        }
        if slashMenu(for: id) != nil {
            dismissSlashMenu(id)
            return true
        }
        if composer.reply != nil {
            cancelReply(id)
            return true
        }
        let availability = composerAvailability(id)
        guard availability.isWorking else { return availability == .awaitingDecision }
        stop(id)
        return true
    }

    /// En üstteki geçici katmanı kapatır — tuş başına bir katman: hap paneli,
    /// arama çubuğu, `/btw` paneli. Ekranda olmayan panelin bayrağı (görev bitti,
    /// hap kalktı) tuşu yutmaz.
    @discardableResult
    func dismissTopLayer(_ id: TerminalID) -> Bool {
        let composer = composer(for: id)
        if composer.isBackgroundPanelOpen {
            composer.isBackgroundPanelOpen = false
            if sessions[id]?.backgroundTasks.isEmpty == false { return true }
        }
        if sessions[id]?.search.isOpen == true {
            closeSearch(id)
            return true
        }
        if composer.sideThread.isOpen {
            closeSideThread(id)
            return true
        }
        return false
    }
}
