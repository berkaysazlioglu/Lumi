import AppKit
import SwiftUI

/// Karar kartının klavyesi (karar 214, Orca §5.5). Tuşlar yalnız odak KARTTAYKEN
/// gelir: görünmez bu görünüm composer'ın bıraktığı odağı alır, bir metin
/// alanından ya da başka bir karttan almaz. Pencere geneli dinleyici yoktur —
/// başka terminale basılan bir rakam izin veremez.
struct TerminalChatPromptKeys: NSViewRepresentable {
    enum Key: Equatable {
        case digit(Int)
        case up
        case down
        case left
        case right
        case tab
        case enter
        case escape
    }

    /// Kart aktif değilse odak hiç istenmez.
    let isActive: Bool
    /// Her artışta (metin alanından Esc ile dönüş) odak yeniden alınır.
    let focusRequest: Int
    /// Klavye sohbete devredildi (mesaj metnine tık): mesaj kutusunun yerinde kart
    /// durduğundan boştaki klavyeyi o alır. Her devirde artar.
    let handover: Int
    let onKey: (Key, _ isRepeat: Bool) -> Void
    /// Karta düşüp atılan yazı tuşu (harf, noktalama, silme): kart yazı alanı
    /// değildir ama okur hâlâ yazıyordur.
    let onStray: () -> Void
    /// Karta tık.
    let onEngage: () -> Void

    func makeNSView(context: Context) -> KeyView { KeyView() }

    func updateNSView(_ view: KeyView, context: Context) {
        view.onKey = onKey
        view.onStray = onStray
        view.onEngage = onEngage
        view.update(isActive: isActive, focusRequest: focusRequest, handover: handover)
    }

    final class KeyView: NSView {
        var onKey: ((Key, Bool) -> Void)?
        var onStray: (() -> Void)?
        var onEngage: (() -> Void)?
        private var isActive = false
        private var focusRequest = 0
        private var handover = 0

        override var acceptsFirstResponder: Bool { true }

        func update(isActive: Bool, focusRequest: Int, handover: Int) {
            if focusRequest != self.focusRequest {
                self.focusRequest = focusRequest
                DispatchQueue.main.async { [weak self] in self.map { _ = $0.window?.makeFirstResponder($0) } }
            }
            guard isActive != self.isActive || handover != self.handover else { return }
            self.isActive = isActive
            self.handover = handover
            if isActive { takeFreeFocus() }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if isActive { takeFreeFocus() }
        }

        /// Kart seçimi odağı bir tur sonra dağıtır (`reclaimKeyboard`); iki tur
        /// beklenir ve odak yalnız sahipsizse alınır. Üstünü bir modal kapladıysa
        /// alınmaz: rakam görünmeyen bir izni verirdi.
        private func takeFreeFocus() {
            Task { [weak self] in
                await Task.yield()
                await withCheckedContinuation { next in DispatchQueue.main.async { next.resume() } }
                guard let self, isActive, let window, window.firstResponder === window,
                      !ModalKeyboardSink.defersKeyboard(of: self) else { return }
                window.makeFirstResponder(self)
            }
        }

        override func mouseDown(with event: NSEvent) {
            window?.makeFirstResponder(self)
            onEngage?()
        }

        override func keyDown(with event: NSEvent) {
            // Kısayol (⌘ / ⌃ / ⌥) yazı değildir: karta da gitmez.
            guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return }
            // Diğer harfler sessizce düşer: kart yazı alanı değildir, sistem sesi de
            // çalmasın. Ama yazıdırlar — rakamların uykusunu yenilerler.
            guard let key = Self.key(for: event) else {
                onStray?()
                return
            }
            onKey?(key, event.isARepeat)
        }

        static func key(for event: NSEvent) -> Key? {
            switch event.specialKey {
            case .upArrow: return .up
            case .downArrow: return .down
            case .leftArrow: return .left
            case .rightArrow: return .right
            case .tab, .backTab: return .tab
            case .carriageReturn, .enter, .newline: return .enter
            default: break
            }
            let characters = event.charactersIgnoringModifiers ?? ""
            if characters == "\u{1B}" { return .escape }
            guard let digit = Int(characters), (1...9).contains(digit) else { return nil }
            return .digit(digit)
        }
    }
}
