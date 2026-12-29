import LumiKit
import LumiState
import SwiftUI

/// Tek hub: satırı ve ağacı. Ayrı görünümlerdir: bir hub'ın anlık görüntüsü yalnız kendi
/// dalını yeniden kurar, satırlar değerle karşılaştırıldığı için ötekiler çizilmez.
struct RemoteHubGroup: View {
    let hub: RemoteHubInfo
    let search: RemoteTreeSearch

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            RemoteHubRow(hub: hub)
            RemoteHubBranch(hub: hub, search: search)
        }
    }
}

/// Hub'ın ağacı. Bağlantı koparsa son bilinen hâl soluk ve etkileşimsiz kalır; store onu
/// yalnız kullanıcı bağlantıyı kesince siler.
private struct RemoteHubBranch: View {
    let hub: RemoteHubInfo
    let search: RemoteTreeSearch
    @Shell private var shell

    var body: some View {
        if search.isActive || !shell.layout.isRemoteHubCollapsed(hub.id),
           let snapshot = shell.remoteController.snapshots[hub.id] {
            let isLive = shell.remoteController.linkState(hub.id).isConnected
            Group {
                if snapshot.projects.isEmpty, snapshot.others.isEmpty {
                    if isLive {
                        Text("No projects on this hub.")
                            .modifier(RemoteHintStyle())
                            .padding(.vertical, Theme.Spacing.xs)
                    }
                } else {
                    RemoteHubTree(hubId: hub.id, snapshot: search.filtered(snapshot, of: hub), isSearching: search.isActive)
                }
            }
            .padding(.leading, Theme.Spacing.lg)
            .padding(.bottom, Theme.Spacing.xs)
            .opacity(isLive ? 1 : Theme.Interaction.disabledOpacity)
            .disabled(!isLive)
            .allowsHitTesting(isLive)
        }
    }
}

/// Hub satırı: durum, bağlanma ve menü.
///
/// Şifre, ret nedeni, adres ve yeniden adlandırma satırın popover'ındadır; ağacı aşağı
/// itmezler. Kullanıcının buradan başlattığı deneme reddedilirse form kendiliğinden
/// açılır (ilk bağlantıda anahtar böyle görünür); hub'ın sonradan düşürdüğü bağlantı
/// yalnız durumu değiştirir.
struct RemoteHubRow: View {
    let hub: RemoteHubInfo

    @Shell private var shell
    @State private var popover = RemoteHubPopover()
    @State private var remember = true
    /// Kullanıcının bu satırdan başlattığı denemenin sonucu bekleniyor.
    @State private var isAttempting = false

    private var controller: RemoteControllerStore { shell.remoteController }
    private var link: RemoteHubLinkState { controller.linkState(hub.id) }
    private var activation: RemoteHubActivation? { .resolve(hub: hub, link: link) }

    var body: some View {
        // Gövdede okunur: yalnız popover'ın closure'ında okunsaydı ilk açılış bir önceki
        // içeriği (şifre formu yerine menüyü) çiziyordu.
        let content = popover.content
        RemoteHubHeader(
            name: hub.name,
            isDirect: hub.isDirect,
            status: RemoteHubStatus(hub: hub, link: link),
            isCollapsed: link.isConnected ? shell.layout.isRemoteHubCollapsed(hub.id) : nil,
            help: help,
            action: activation.map { activation in { perform(activation) } },
            showMenu: { popover.show(.menu) }
        )
        .onRightClick { popover.show(.menu) }
        .popover(isPresented: $popover.isPresented, arrowEdge: .bottom) { popoverView(content) }
        .onChange(of: link) { _, link in linkChanged(to: link) }
        // Menü VoiceOver'dan açılmaz: eylemleri satırın kendisindedir (karar 174).
        .accessibilityActions {
            ForEach(menuActions, id: \.self) { action in
                Button(action.title) { perform(action) }
            }
        }
    }

    // MARK: - Popover

    @ViewBuilder
    private func popoverView(_ content: RemoteHubPopover.Content) -> some View {
        switch content {
        case .menu:
            // `dismiss` verilmez: popover'ı her eylem kendisi kapatır ya da forma çevirir.
            PopoverMenu(items: menuItems)
        case .password:
            RemoteHubPasswordForm(
                hub: hub, link: link, remember: $remember,
                connect: { attempt(password: $0) }, cancel: cancelAttempt)
        case .rename:
            RemoteHubRenameForm(hub: hub, save: rename, cancel: { popover.close() })
        }
    }

    private var menuActions: [RemoteHubMenuAction] { RemoteHubMenuAction.available(hub: hub, link: link) }

    private var menuItems: [PopoverMenu.Item] {
        menuActions.flatMap { action -> [PopoverMenu.Item] in
            let item = PopoverMenu.Item.action(
                action.title, icon: action.icon, isDestructive: action == .remove,
                isEnabled: action != .connect || activation != nil
            ) { perform(action) }
            return action == .remove ? [.divider, item] : [item]
        }
    }

    // MARK: - Eylemler

    private func perform(_ action: RemoteHubMenuAction) {
        switch action {
        case .connect:
            if let activation { perform(activation) }
        case .disconnect:
            popover.close()
            controller.disconnect(hubId: hub.id)
        case .rename:
            popover.show(.rename)
        case .remove:
            popover.close()
            shell.removeRemoteHub(hub.id)
        }
    }

    private func perform(_ activation: RemoteHubActivation) {
        switch activation {
        case .toggleTree:
            shell.layout.toggleRemoteHubCollapsed(hub.id)
        case .askPassword:
            popover.show(.password)
        case .connect:
            Task {
                if await controller.hasRememberedPassword(hubId: hub.id) {
                    popover.close()
                    attempt(password: nil)
                } else {
                    popover.show(.password)
                }
            }
        }
    }

    /// `password == nil` → hatırlanan şifre.
    private func attempt(password: String?) {
        isAttempting = true
        shell.layout.setRemoteHubCollapsed(hub.id, false)
        Task {
            await controller.connect(hubId: hub.id, password: password, remember: password == nil || remember)
        }
    }

    /// Formdaki `Cancel`: süren denemeyi de bırakır. Dışarı tıklamak yalnız formu kapatır.
    private func cancelAttempt() {
        popover.close()
        guard isAttempting, link == .connecting else { return }
        isAttempting = false
        controller.disconnect(hubId: hub.id)
    }

    private func linkChanged(to link: RemoteHubLinkState) {
        switch link {
        case .connecting:
            return
        case .rejected:
            if isAttempting { popover.show(.password) }
        case .connected:
            popover.close(.password)
        case .waitingForHub, .disconnected:
            if isAttempting { popover.close(.password) }
        }
        isAttempting = false
    }

    private func rename(to name: String) {
        controller.renameDirectHub(hub.id, name: name)
        popover.close()
    }

    /// Ad satırda kırpılabilir; adres ve ret nedeni yalnız burada ve popover'da yazar.
    private var help: String {
        let controllers = link.isConnected && hub.controllerCount > 1 ? "\(hub.controllerCount) Macs connected" : nil
        return [hub.name, hub.address.map { "Local network · \($0)" }, link.explanation, controllers]
            .compactMap { $0 }.joined(separator: "\n")
    }
}

/// Hub satırının tek popover'ı: aynı görünüme bağlanan iki `.popover` çakışır. Menüden
/// forma geçişte pencere kapanmaz, içeriği değişir — kapanırken yeniden açılmaz.
struct RemoteHubPopover: Equatable {
    enum Content: Equatable { case menu, password, rename }

    /// Kapanırken de durur: kapanış animasyonunda pencere boşalmasın.
    private(set) var content = Content.menu
    var isPresented = false

    mutating func show(_ content: Content) {
        self.content = content
        isPresented = true
    }

    mutating func close() { isPresented = false }

    /// Yalnız bu içerik açıksa kapatır.
    mutating func close(_ content: Content) {
        if self.content == content { close() }
    }
}
