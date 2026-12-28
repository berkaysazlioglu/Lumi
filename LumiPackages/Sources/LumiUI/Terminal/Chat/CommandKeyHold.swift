import AppKit
import SwiftUI

/// ⌘ kısa bir süre basılı tutulunca `isHeld` açılır (kısayola basıp geçmek
/// düğmeyi titretmez); bırakılınca hemen kapanır. Yalnız `isActive` iken dinler.
struct CommandKeyHold: ViewModifier {
    let isActive: Bool
    @Binding var isHeld: Bool

    @State private var watcher = Watcher()

    func body(content: Content) -> some View {
        content
            .onChange(of: isActive, initial: true) { _, active in
                active ? watcher.start { isHeld = $0 } : watcher.stop()
                if !active, isHeld { isHeld = false }
            }
            .onDisappear { watcher.stop() }
    }

    @MainActor
    final class Watcher {
        private var monitor: Any?
        private var resignation: (any NSObjectProtocol)?
        private var pending: Task<Void, Never>?

        func start(_ report: @escaping @MainActor (Bool) -> Void) {
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
                let isCommandOnly = event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command
                MainActor.assumeIsolated { self?.changed(isCommandOnly, report) }
                return event
            }
            // ⌘⇥: tuşun bırakıldığı bize bildirilmez.
            resignation = NotificationCenter.default.addObserver(
                forName: NSApplication.didResignActiveNotification, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.changed(false, report) }
            }
        }

        func stop() {
            pending?.cancel()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            if let resignation { NotificationCenter.default.removeObserver(resignation) }
            resignation = nil
        }

        private func changed(_ isDown: Bool, _ report: @escaping @MainActor (Bool) -> Void) {
            pending?.cancel()
            guard isDown else { return report(false) }
            pending = Task {
                try? await Task.sleep(for: Theme.Chat.Dock.alternateReveal)
                if !Task.isCancelled { report(true) }
            }
        }
    }
}

extension View {
    func commandKeyHold(isActive: Bool, isHeld: Binding<Bool>) -> some View {
        modifier(CommandKeyHold(isActive: isActive, isHeld: isHeld))
    }
}
