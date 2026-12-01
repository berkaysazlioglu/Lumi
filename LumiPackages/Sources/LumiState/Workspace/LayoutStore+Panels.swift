import Foundation
import LumiKit

/// Panel yuvaları: focus mode, görünürlük, genişlik (sürükleme + pencereye
/// sığdırma) ve auto-reveal (K33/K34, kararlar 44, 125; design/03 §7).
///
/// Kalıcı olan yalnız `panelLayout`'tur ve her mutasyonu `updatePanelLayout`
/// tek kapısından geçer; focus mode, canlı genişlik, pencere genişliği ve
/// açık overlay oturumluktur.
extension LayoutStore {
    // MARK: - Focus mode

    public func toggleFocusMode() {
        isFocusMode.toggle()
        revealedSlots = []
        setFocusHeaderRevealed(false)
        onFocusModeChanged?(isFocusMode)
    }

    public func exitFocusMode() {
        guard isFocusMode else { return }
        isFocusMode = false
        setFocusHeaderRevealed(false)
        onFocusModeChanged?(false)
    }

    /// Focus mode dışında bar zaten kabukta durur; açık sayılmaz.
    public func setFocusHeaderRevealed(_ revealed: Bool) {
        let value = revealed && isFocusMode
        guard value != isFocusHeaderRevealed else { return }
        isFocusHeaderRevealed = value
        onFocusHeaderRevealChanged?(value)
    }

    // MARK: - Panel yuvaları (her mutasyon persist)

    /// Kalıcı görünürlük — focus mode'un GEÇİCİ override'ını içermez.
    public var visibleSlots: Set<PanelSlot> { panelLayout.visibleSlots }

    /// Kabuğun çizim kararı: focus mode açıkken hiçbir yuva görünmez ama
    /// `visibleSlots` (dolayısıyla disk) değişmez — çıkışta eski hal geri gelir.
    public func isSlotVisible(_ slot: PanelSlot) -> Bool {
        !isFocusMode && panelLayout.isVisible(slot)
    }

    public func items(in slot: PanelSlot) -> [PanelItemID] {
        panelLayout.items(in: slot)
    }

    /// Yuvanın ÇİZİM genişliği: sürükleme sürüyorsa canlı genişlik, sabit
    /// (docked) yan yuvada pencereye sığdırılmış genişlik
    /// (`PanelLayout.fittedWidths`), diğer durumlarda (gizli yuvanın
    /// auto-reveal overlay'i, focus mode) kalıcı genişlik. Top bar bölgeleri de
    /// buradan okur, böylece panel kenarıyla hizalı kalırlar.
    public func width(for slot: PanelSlot) -> Double {
        guard isSlotVisible(slot), PanelLayout.horizontalSlots.contains(slot) else {
            return liveWidths[slot] ?? panelLayout.width(for: slot)
        }
        return displayedWidths()[slot] ?? panelLayout.width(for: slot)
    }

    /// **Focus mode'da toggle görünür olmalı:** yuvalar o sırada çizilmediği
    /// için düz toggle kalıcı görünürlüğü sessizce değiştirir, çıkışta panel
    /// beklenmedik hâlde dönerdi. Menü / top bar toggle'ı focus mode'u bitirir
    /// ve yuvayı gösterir. Settings'in idempotent `setSlotVisible`'ı bu kurala
    /// girmez.
    public func toggleSlot(_ slot: PanelSlot) {
        guard isFocusMode else {
            updatePanelLayout(panelLayout.togglingVisible(slot))
            return
        }
        exitFocusMode()
        setSlotVisible(slot, true)
    }

    /// Idempotent (Settings → Appearance toggle'ları): değişmezse yazım yok.
    public func setSlotVisible(_ slot: PanelSlot, _ visible: Bool) {
        updatePanelLayout(panelLayout.settingVisible(slot, visible))
    }

    /// **Bir öğeyi soldan sağa taşımak: TEK mutasyon.**
    public func move(item: PanelItemID, to slot: PanelSlot, index: Int? = nil) {
        updatePanelLayout(panelLayout.moving(item, to: slot, index: index))
    }

    public func setWidth(_ width: Double, for slot: PanelSlot) {
        updatePanelLayout(panelLayout.settingWidth(width, for: slot))
    }

    // MARK: - Sürükleyerek yeniden boyutlandırma (karar 125)

    /// Sürükleme karesi: yalnız bellekte, kırpılmış. Yuva sabit (docked)
    /// değilse — gizli, auto-reveal overlay'i ya da focus mode — hiçbir şey olmaz.
    public func previewWidth(_ width: Double, for slot: PanelSlot) {
        guard isSlotVisible(slot) else { return }
        liveWidths[slot] = panelLayout.resizedWidth(width, for: slot, containerWidth: containerWidth)
    }

    /// Sürükleme bitti: tek yazımla kalıcılaşır.
    ///
    /// Yazılan, EKRANDA görülen genişliklerdir: dar pencerede sığdırma diğer
    /// yuvaları daraltmışsa onların o anki genişliği de kalıcılaşır. Yalnız
    /// sürüklenen yuva yazılsaydı bırakınca sığdırma onu da orantılı daraltır,
    /// kenar imlecin altından kayardı. Pencere yeterince genişse diğer yuvalar
    /// zaten kalıcı genişliklerindedir ve değişmez.
    public func commitWidth(for slot: PanelSlot) {
        guard liveWidths[slot] != nil else { return }
        let displayed = displayedWidths()
        liveWidths[slot] = nil
        var layout = panelLayout
        for (visibleSlot, width) in displayed {
            layout = layout.settingWidth(width, for: visibleSlot)
        }
        updatePanelLayout(layout)
    }

    /// Görünür yan yuvaların çizim genişlikleri (canlı genişlik sabitlenir).
    private func displayedWidths() -> [PanelSlot: Double] {
        panelLayout.fittedWidths(containerWidth: containerWidth, pinned: liveWidths)
    }

    // MARK: - Auto-reveal (karar 44)

    /// Kalıcı tercih: yuva gizliyken kenar hover'ı onu içeriğin üstünde açar.
    public func isAutoReveal(_ slot: PanelSlot) -> Bool {
        panelLayout.isAutoReveal(slot)
    }

    /// Idempotent (Settings → Appearance toggle'ları).
    public func setAutoReveal(_ slot: PanelSlot, _ enabled: Bool) {
        updatePanelLayout(panelLayout.settingAutoReveal(slot, enabled))
    }

    /// Kenar hover bölgesi bu yuva için çizilir mi: tercih açık + yuva sabit
    /// değil (gizli) + focus mode kapalı. Sabit (docked) yuvada overlay
    /// anlamsızdır — zaten görünür.
    public func canAutoReveal(_ slot: PanelSlot) -> Bool {
        !isFocusMode && panelLayout.isAutoReveal(slot) && !panelLayout.isVisible(slot)
    }

    /// Kabuğun çizim kararı: yuva o an overlay olarak açık mı.
    public func isSlotRevealed(_ slot: PanelSlot) -> Bool {
        canAutoReveal(slot) && revealedSlots.contains(slot)
    }

    /// Hover zamanlayıcıları (view) buraya iner; uygun olmayan yuva açılmaz.
    public func setRevealed(_ slot: PanelSlot, _ revealed: Bool) {
        if revealed {
            guard canAutoReveal(slot) else { return }
            revealedSlots.insert(slot)
        } else {
            revealedSlots.remove(slot)
        }
    }

    // MARK: - Tek kapı

    /// `panelLayout`'un TEK yazım kapısı: değişmediyse yazım yok (idempotent).
    /// Sabitlenen ya da tercihi kapanan yuvanın geçici overlay'i düşer.
    func updatePanelLayout(_ newLayout: PanelLayout) {
        guard newLayout != panelLayout else { return }
        panelLayout = newLayout
        revealedSlots = revealedSlots.filter { canAutoReveal($0) }
        persist()
    }
}
