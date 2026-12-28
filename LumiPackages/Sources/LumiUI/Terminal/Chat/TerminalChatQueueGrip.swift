import AppKit
import SwiftUI

/// Kuyruk kartının tutamağı: fareyle sürüklenir, tıklanınca klavyeyi alır ve
/// ↑ / ↓ kartı bir sıra taşır. SwiftUI jesti yerine `NSView`: kaydırma alanının
/// içinde sürükleme ve klavye odağı tek yerden, olaylar kaybolmadan yürür.
struct TerminalChatQueueGrip: NSViewRepresentable {
    /// Başlangıçtan aşağı doğru kayma.
    let onDrag: (CGFloat) -> Void
    let onDrop: () -> Void
    let onMove: (Int) -> Void
    let onFocus: (Bool) -> Void

    static var threshold: CGFloat { Theme.scaled(4) }

    func makeNSView(context: Context) -> GripView { GripView() }

    func updateNSView(_ view: GripView, context: Context) {
        view.grip = self
    }

    final class GripView: NSView {
        var grip: TerminalChatQueueGrip?
        private var start: CGFloat?
        private var isDragging = false

        override var acceptsFirstResponder: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func resetCursorRects() {
            addCursorRect(bounds, cursor: .openHand)
        }

        override func mouseDown(with event: NSEvent) {
            window?.makeFirstResponder(self)
            start = event.locationInWindow.y
            isDragging = false
        }

        override func mouseDragged(with event: NSEvent) {
            guard let start else { return }
            let offset = start - event.locationInWindow.y
            guard isDragging || abs(offset) >= TerminalChatQueueGrip.threshold else { return }
            isDragging = true
            grip?.onDrag(offset)
        }

        override func mouseUp(with event: NSEvent) {
            start = nil
            guard isDragging else { return }
            isDragging = false
            grip?.onDrop()
        }

        override func keyDown(with event: NSEvent) {
            switch event.specialKey {
            case .upArrow: grip?.onMove(-1)
            case .downArrow: grip?.onMove(1)
            default: super.keyDown(with: event)
            }
        }

        override func becomeFirstResponder() -> Bool {
            grip?.onFocus(true)
            return true
        }

        override func resignFirstResponder() -> Bool {
            grip?.onFocus(false)
            return true
        }
    }
}
