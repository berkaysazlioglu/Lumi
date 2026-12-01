import AppKit
import LumiKit
import LumiState

/// Karar 161: ⌃Tab terminal değiştiricisinin klavye ucu. Yerel monitör olayı
/// terminal view'ından (SwiftTerm) ÖNCE görür; değiştiricinin tuşları yutulur
/// ki PTY'ye düşmesin. ⌃'nin bırakılması `flagsChanged` ile yakalanır; uygulama
/// arka plana geçerse (bırakma kaçabilir) değiştirici iptal edilir.
@MainActor
final class TerminalSwitcherMonitor {
    private var monitor: Any?
    private var resignObserver: NSObjectProtocol?

    /// `isEnabled` false iken (girdi bloklayan modal, Settings, FileViewer)
    /// ⌃Tab olduğu gibi geçer.
    func start(
        store: TerminalSwitcherStore,
        isEnabled: @escaping () -> Bool,
        switchTo: @escaping (TerminalID) -> Void
    ) {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { event in
            guard Thread.isMainThread else { return event }
            let isHandled = MainActor.assumeIsolated {
                Self.handle(event, store: store, isEnabled: isEnabled, switchTo: switchTo)
            }
            return isHandled ? nil : event
        }
        resignObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: nil,
            queue: .main
        ) { _ in
            MainActor.assumeIsolated { store.cancel() }
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        if let resignObserver { NotificationCenter.default.removeObserver(resignObserver) }
        monitor = nil
        resignObserver = nil
    }

    private static func handle(
        _ event: NSEvent,
        store: TerminalSwitcherStore,
        isEnabled: () -> Bool,
        switchTo: (TerminalID) -> Void
    ) -> Bool {
        let modifiers = TerminalSwitcherInput.Modifiers(event.modifierFlags)
        let input: TerminalSwitcherInput? = switch event.type {
        case .keyDown:
            TerminalSwitcherInput.keyDown(keyCode: event.keyCode, modifiers: modifiers, isActive: store.isActive)
        case .flagsChanged:
            TerminalSwitcherInput.modifiersChanged(modifiers, isActive: store.isActive)
        default:
            nil
        }
        guard let input else { return false }
        switch input {
        case .cycle(let reverse):
            guard store.isActive || isEnabled() else { return false }
            store.cycle(reverse: reverse)
            return true
        case .move(let offset):
            store.move(by: offset)
            return true
        case .commit:
            if let id = store.commit() { switchTo(id) }
            // ⌃'nin bırakılması uygulamanın geri kalanına da ulaşsın.
            return event.type == .keyDown
        case .cancel:
            store.cancel()
            return true
        case .swallow:
            return true
        }
    }
}

private extension TerminalSwitcherInput.Modifiers {
    init(_ flags: NSEvent.ModifierFlags) {
        self.init(
            control: flags.contains(.control),
            shift: flags.contains(.shift),
            command: flags.contains(.command),
            option: flags.contains(.option)
        )
    }
}
