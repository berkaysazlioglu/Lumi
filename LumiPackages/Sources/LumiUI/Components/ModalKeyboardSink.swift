import AppKit
import SwiftUI

/// Modal açıkken klavyeyi modala bağlar (karar 187).
///
/// **Neden.** Settings menüden, alt bar dişlisinden ya da usage popover'ından
/// açıldığında first responder arkadaki terminal kalıyordu: SwiftUI
/// butonları odak almadığı için modalın `onExitCommand`'ı hiç çalışmıyor,
/// Esc (ve yazılan her tuş) terminale — Claude'a "kesme" olarak — gidiyordu.
///
/// **Ne yapar.**
/// - Pencereye girince first responder'ı devralır (arkadaki terminal
///   tuş almaz); modalın kendi alanı zaten odaktaysa (field editor)
///   dokunmaz.
/// - Esc'i yerel bir event monitor'la yakalar: odak modalın bir metin
///   alanında olsa da Esc modalı kapatır (Orca paritesi). Yazı birleştirme
///   (IME `markedText`) sürerken ve modalın açılır listesi (child window)
///   açıkken Esc onlarındır.
/// - Pencereden çıkınca odağı önceki sahibine (terminal) geri verir — ama
///   yalnız odak hâlâ modala aitse; kapanış sırasında başka bir görünüm
///   odağı aldıysa ona dokunmaz.
struct ModalKeyboardSink: NSViewRepresentable {
    let onEscape: () -> Void

    func makeNSView(context: Context) -> SinkView {
        let view = SinkView()
        view.onEscape = onEscape
        return view
    }

    func updateNSView(_ nsView: SinkView, context: Context) {
        nsView.onEscape = onEscape
    }

    /// Modal kapandı (pencere kapanışında çağrılmaz).
    static func dismantleNSView(_ nsView: SinkView, coordinator: ()) {
        nsView.relinquishFocus()
    }

    final class SinkView: NSView {
        var onEscape: () -> Void = {}
        private weak var previousResponder: NSResponder?
        /// Odağın alındığı pencere. Kapanışta `self.window` artık boş
        /// olabilir; pencereye `viewWillMove(toWindow: nil)` içinden
        /// dokunulmaz — pencere dealloc olurken de çağrılır.
        private weak var hostWindow: NSWindow?
        private var monitor: Any?

        override var acceptsFirstResponder: Bool { true }

        /// Görünmez ve tıklanamaz: yalnız odak tutar.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            hostWindow = window
            installMonitor()
            // SwiftUI kurulumu bitsin: modalın kendisi bir alana odak
            // veriyorsa önce o gerçekleşir.
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated { self?.captureFocus() }
            }
        }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            super.viewWillMove(toWindow: newWindow)
            if newWindow == nil { removeMonitor() }
        }

        /// Modal kapanınca: Esc dinlenmez, odak önceki sahibine döner.
        func relinquishFocus() {
            removeMonitor()
            restoreFocusLater()
        }

        // MARK: - Odak

        private func captureFocus() {
            guard let window, window.firstResponder !== self else { return }
            if Self.isFieldEditor(window.firstResponder) { return }
            previousResponder = window.firstResponder
            window.makeFirstResponder(self)
        }

        /// Kaldırılan first responder'ın yerini AppKit pencerenin kendisine
        /// verir; bu yüzden karar bir tur sonra, kaldırma bittikten sonra
        /// verilir.
        private func restoreFocusLater() {
            DispatchQueue.main.async { [weak window = hostWindow, weak previous = previousResponder as? NSView] in
                MainActor.assumeIsolated {
                    guard let window, let previous, previous.window === window else { return }
                    let current = window.firstResponder
                    let isUnowned = current == nil || current === window || Self.isFieldEditor(current)
                    guard isUnowned else { return }
                    window.makeFirstResponder(previous)
                }
            }
        }

        private static func isFieldEditor(_ responder: NSResponder?) -> Bool {
            (responder as? NSTextView)?.isFieldEditor == true
        }

        // MARK: - Esc

        static let escapeKeyCode: UInt16 = 53

        private func installMonitor() {
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, self.shouldHandleEscape(event) else { return event }
                self.onEscape()
                return nil
            }
        }

        private func removeMonitor() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }

        private func shouldHandleEscape(_ event: NSEvent) -> Bool {
            guard let window else { return false }
            return ModalKeyboardSink.shouldHandleEscape(
                keyCode: event.keyCode,
                modifiers: event.modifierFlags,
                isInModalWindow: event.window === window,
                hasOpenChildWindow: window.childWindows?.contains(where: \.isVisible) == true,
                isComposingText: (window.firstResponder as? NSTextInputClient)?.hasMarkedText() == true
            )
        }
    }

    /// Esc modalı kapatır mı? Yalnız düz Esc (değiştirici tuşsuz), yalnız
    /// modalın penceresinde. Açılır liste (`DropdownPanel`, child window)
    /// açıkken Esc onu kapatır; yazı birleştirme (IME) sürerken giriş
    /// yönteminindir.
    static func shouldHandleEscape(
        keyCode: UInt16,
        modifiers: NSEvent.ModifierFlags,
        isInModalWindow: Bool,
        hasOpenChildWindow: Bool,
        isComposingText: Bool
    ) -> Bool {
        keyCode == SinkView.escapeKeyCode
            && modifiers.intersection([.command, .option, .control, .shift]).isEmpty
            && isInModalWindow
            && !hasOpenChildWindow
            && !isComposingText
    }
}
