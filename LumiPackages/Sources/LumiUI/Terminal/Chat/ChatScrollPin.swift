import AppKit
import LumiKit
import SwiftUI

/// Chat listesini dibe sabitler (karar 192 eki): liste dipteyken gelen her
/// içerik — yeni mesaj, büyüyen araç satırı, sonradan yüklenen görsel, kartın
/// yeniden boyutlanması — listeyi dipte tutar; kullanıcı yukarı kaydırınca
/// sabitleme bırakılır, dibe dönünce (kaydırarak ya da `Jump to bottom` ile)
/// yeniden kurulur.
///
/// **Neden AppKit.** "Dipte miyim" bilgisi eskiden listenin son satırının
/// `onAppear` / `onDisappear`'ından çıkarılıyordu: yeni içerik o satırı
/// ekranın altına itince liste "dipte değil" sayılıyor ve bir daha
/// kendiliğinden kaymıyordu. Burada ölçü kaydırma görünümünün kendisidir:
/// sabitleme yalnız GERÇEK bir kaydırmayla (clip bounds değişimi) bırakılır,
/// içerik büyümesiyle (belge boyu değişimi) asla.
///
/// **Oturtma (karar 209).** SwiftUI konumu ve belge boyunu aynı yerleşimde ayrı
/// ayrı yazar; aradaki anlarda liste içeriğin sonunun ötesinde görünebilir ve
/// SwiftUI son sözü bizden sonra söyleyebilir. Bu yüzden her değişimden sonra,
/// yerleşim bitince (bir tur sonra) konum bir kez daha doğrulanır: içeriğin
/// ötesi hiçbir zaman geçerli değildir — orada ekran boştur ve eskiden
/// "dipte" sayıldığı için kullanıcı kaydırana kadar öyle kalırdı. Sabitleme
/// bildirimi de o anda, yerleşimin dışında yapılır (görünüm güncellenirken
/// SwiftUI durumu değiştirilmez).
///
/// **Okunan yer (karar 210).** Sabit değilken ekranın en üstündeki satır
/// (`ChatRowPositions`) yerinde tutulur: üste eski mesajlar eklenmesi, üstteki
/// bir görselin yüklenmesi ya da kartın genişlemesi o satırı kaydırmaz.
///
/// **Sayfa isteği (karar 210).** Kullanıcı listenin ucuna bir ekran kala
/// `onNearEdge` çağrılır; daha eski / daha yeni satırlar tıklamadan gelir.
///
/// **Bırakma ve yeniden kurma (karar 214).** Yukarı doğru HER kaydırma listeyi
/// bırakır; sabitleme ancak okur dibe `rearmDistance` kadar inince yeniden kurulur.
/// Okur bir satır ya da tur açınca da (`readerHold`) bırakılır: içerik dipteki
/// listeyi iter, tıklanan satır elin altından giderdi.
///
/// Listenin içeriğine `background` olarak konur; kaydırma görünümünü
/// `enclosingScrollView` ile bulur. AppKit tarafı `ChatScrollPin+View`'dadır.
struct ChatScrollPin: NSViewRepresentable {
    /// Her artışta liste dibe iner ve sabitlenir (`Jump to bottom`, gönderim).
    let pinRequest: Int
    /// Satır konumları; yoksa okunan yer korunmaz.
    var rows: ChatRowPositions?
    /// Satır yığınının belge içindeki başlangıcı.
    var rowsTop: CGFloat = 0
    /// Listenin üstünde / altında henüz çizilmemiş satır var mı.
    var hasEarlier = false
    var hasLater = false
    /// Satırlar, okurun açtığı içerikten önce listeyi buradan bırakır.
    var readerHold: TerminalChatReaderHold?
    /// Üst kenara hizalanacak satır.
    var topRequest: TerminalChatRevealRequest?
    let onPinnedChange: (Bool) -> Void
    /// Dipten belirgin uzaklaşıldı / dibe dönüldü (`Jump to latest`).
    var onFarChange: (Bool) -> Void = { _ in }
    /// Kaydırma durdu: görünen alanın en üstündeki satır.
    var onTopRowChange: (String?) -> Void = { _ in }
    var onNearEdge: (EdgeRequest) -> Void = { _ in }

    /// Listenin ucuna yaklaşıldı: o yöndeki satırlar istenir. Kimlik, karşı
    /// uçtan bırakılırken korunması gereken son satırdır (ekran + pay).
    enum EdgeRequest: Equatable {
        case earlier(keepingThrough: String?)
        case later(keepingFrom: String?)
    }

    func makeNSView(context: Context) -> PinView {
        let view = PinView()
        view.lastPinRequest = pinRequest
        view.lastTopRequest = topRequest
        configure(view)
        return view
    }

    func updateNSView(_ view: PinView, context: Context) {
        configure(view)
        // Belge boyu değişmeden satırlar yer değiştirebilir (üste eklenen kadar
        // alttan bırakıldı): aynı yerleşimin sonunda konuma yeniden bakılır.
        view.needsLayout = true
        if view.lastTopRequest != topRequest {
            view.lastTopRequest = topRequest
            if let topRequest { view.scrollToTop(of: topRequest.entryID) }
        }
        guard view.lastPinRequest != pinRequest else { return }
        view.lastPinRequest = pinRequest
        view.pin()
    }

    private func configure(_ view: PinView) {
        view.rows = rows
        view.rowsTop = rowsTop
        view.hasEarlier = hasEarlier
        view.hasLater = hasLater
        view.onPinnedChange = onPinnedChange
        view.onNearEdge = onNearEdge
        view.onFarChange = onFarChange
        view.onTopRowChange = onTopRowChange
        readerHold?.onHold = { [weak view] in view?.holdReader() }
    }

    static func dismantleNSView(_ view: PinView, coordinator: ()) {
        view.detach()
    }

    /// Okur aşağı kaydırıp dibe bu kadar yaklaşınca liste yeniden sabitlenir.
    static var rearmDistance: CGFloat { Theme.scaled(4) }
    /// Açılan satırın / katlanan turun animasyonu bu sürede biter.
    static let holdDuration: TimeInterval = 0.5
    /// `Jump to latest` ancak bu kadar uzaktayken görünür.
    static var farDistance: CGFloat { Theme.scaled(48) }
    /// Listenin ucuna "dayanılmış" sayılan pay (sayfa isteği).
    static var edgeTolerance: CGFloat { Theme.scaled(24) }

    /// Uca bu kadar kala sıradaki satırlar istenir: bir ekran, küçük kartta en
    /// az bu kadar (hızlı kaydırma ucu görmesin).
    static func lookahead(visibleHeight: CGFloat) -> CGFloat {
        max(visibleHeight, Theme.scaled(600))
    }

    /// Görünen alanın alt kenarından içeriğin sonuna kalan mesafe.
    static func distanceToBottom(
        documentHeight: CGFloat,
        visible: CGRect,
        bottomInset: CGFloat,
        isFlipped: Bool
    ) -> CGFloat {
        isFlipped
            ? documentHeight + bottomInset - visible.maxY
            : visible.minY + bottomInset
    }

    /// Listenin dipte durduğu clip origin'i.
    static func bottomOriginY(
        documentHeight: CGFloat,
        visibleHeight: CGFloat,
        insets: NSEdgeInsets,
        isFlipped: Bool
    ) -> CGFloat {
        isFlipped
            ? max(-insets.top, documentHeight + insets.bottom - visibleHeight)
            : -insets.bottom
    }
}

/// Kaydırma görünümünün o anki ölçüsü.
extension NSScrollView {
    /// Görünen alanın üst kenarından içeriğin başına kalan mesafe.
    var chatDistanceToTop: CGFloat? {
        guard let document = documentView else { return nil }
        let visible = contentView.bounds
        return document.isFlipped
            ? visible.minY + contentInsets.top
            : document.frame.height + contentInsets.top - visible.maxY
    }

    var chatDistanceToBottom: CGFloat? {
        guard let document = documentView else { return nil }
        return ChatScrollPin.distanceToBottom(
            documentHeight: document.frame.height, visible: contentView.bounds,
            bottomInset: contentInsets.bottom, isFlipped: document.isFlipped
        )
    }

    /// Dipte durulan clip origin'i.
    var chatBottomOriginY: CGFloat? {
        guard let document = documentView else { return nil }
        return ChatScrollPin.bottomOriginY(
            documentHeight: document.frame.height, visibleHeight: contentView.bounds.height,
            insets: contentInsets, isFlipped: document.isFlipped
        )
    }
}
