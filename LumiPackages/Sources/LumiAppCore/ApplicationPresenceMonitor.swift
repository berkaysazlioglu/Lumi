import AppKit

/// Uygulama önde mi ve penceresi ekranda mı — `NSApplication`'ın aktiflik ve
/// örtülme (occlusion) bildirimlerinden. Görünür bir şey tazeleyen periyodik
/// işler (Resource Manager örneklemesi, karar 43 eki) bu sinyalle durur ve
/// sürer; store'lar AppKit'i tanımaz, değer onlara itilir.
///
/// Okuma enjekte edilir: testler `NSApplication`'a dokunmadan bildirim
/// sürer ve durumu verir.
@MainActor
final class ApplicationPresenceMonitor {
    struct Presence: Equatable, Sendable {
        var isActive: Bool
        /// Uygulamanın en az bir penceresi ekranda (küçültülmüş, gizlenmiş,
        /// tamamen örtülmüş ya da başka Space'teyken `false`).
        var isVisible: Bool
    }

    static let observedNotifications: [Notification.Name] = [
        NSApplication.didBecomeActiveNotification,
        NSApplication.didResignActiveNotification,
        NSApplication.didHideNotification,
        NSApplication.didUnhideNotification,
        NSApplication.didChangeOcclusionStateNotification,
    ]

    private let center: NotificationCenter
    private let read: @MainActor () -> Presence
    private var tokens: [NSObjectProtocol] = []
    private var last: Presence?

    init(
        center: NotificationCenter = .default,
        read: @escaping @MainActor () -> Presence = { ApplicationPresenceMonitor.current() }
    ) {
        self.center = center
        self.read = read
    }

    /// Başlangıç değerini hemen, sonra yalnız DEĞİŞİMLERİ bildirir.
    func start(_ onChange: @escaping @MainActor (Presence) -> Void) {
        stop()
        let emit: @MainActor () -> Void = { [weak self] in
            guard let self else { return }
            let presence = read()
            guard presence != last else { return }
            last = presence
            onChange(presence)
        }
        emit()
        for name in Self.observedNotifications {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { emit() }
            }
            tokens.append(token)
        }
    }

    func stop() {
        for token in tokens { center.removeObserver(token) }
        tokens.removeAll()
        last = nil
    }

    static func current() -> Presence {
        let app = NSApplication.shared
        return Presence(isActive: app.isActive, isVisible: app.occlusionState.contains(.visible))
    }
}
