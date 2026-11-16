import AppKit
import LumiKit

/// Karar 158–159: farenin geri/ileri tuşunu `MouseNavigation` eşlemesiyle
/// komuta çevirir. Yerel monitör, olayı terminal view'ından (SwiftTerm fare
/// raporu) ÖNCE görür; eşlenen tuş yutulur ki PTY'ye düşmesin.
@MainActor
final class MouseNavigationMonitor {
    private var monitor: Any?

    /// `isEnabled` false iken (girdi bloklayan modal açık) olay olduğu gibi geçer.
    func start(isEnabled: @escaping () -> Bool, perform: @escaping (CommandID) -> Void) {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .otherMouseDown) { event in
            guard Thread.isMainThread,
                  let command = MouseNavigation.command(forButton: event.buttonNumber) else { return event }
            let handled = MainActor.assumeIsolated { () -> Bool in
                guard isEnabled() else { return false }
                perform(command)
                return true
            }
            return handled ? nil : event
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}
