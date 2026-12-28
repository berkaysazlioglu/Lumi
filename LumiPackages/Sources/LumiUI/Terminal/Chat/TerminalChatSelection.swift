import AppKit
import LumiKit
import LumiState
import SwiftUI

/// Sohbette seçili metin (karar 214). SwiftUI `Text`'in seçimi bildirilmez;
/// macOS'ta seçim başlayınca AppKit'in salt okunur alan editörü (`NSTextView`)
/// ilk yanıtlayıcı olur ve değişimini `didChangeSelectionNotification` ile duyurur.
/// Buradan yalnız o okunur: SwiftUI'ın özel bir tipine dayanılmaz.
@MainActor
@Observable
final class TerminalChatSelection {
    struct Offer: Equatable {
        let text: String
        /// Bırakılan nokta, listenin içeriğine göre.
        let point: CGPoint
    }

    /// "Add to Chat" düğmesi; seçim oturunca doğar.
    fileprivate(set) var offer: Offer?
    /// Düğmenin çerçevesi: içindeki basış onu kapatmaz.
    @ObservationIgnored var offerFrame: CGRect = .zero
    @ObservationIgnored fileprivate weak var tracker: TerminalChatSelectionTracker.TrackerView?

    /// Şu an seçili metin; yoksa `nil`.
    var text: String? { tracker?.selectedText }

    func dismiss() {
        if offer != nil { offer = nil }
    }
}

/// Listenin içeriğine `background` olarak konur; seçimi ve basışları dinler.
struct TerminalChatSelectionTracker: NSViewRepresentable {
    let selection: TerminalChatSelection

    func makeNSView(context: Context) -> TrackerView {
        let view = TrackerView()
        view.selection = selection
        selection.tracker = view
        return view
    }

    func updateNSView(_ view: TrackerView, context: Context) {}

    static func dismantleNSView(_ view: TrackerView, coordinator: ()) {
        view.stop()
    }

    final class TrackerView: NSView {
        weak var selection: TerminalChatSelection?
        private var pressMonitor: Any?
        private static let selectedText: [NSAttributedString.Key: Any] = [
            .backgroundColor: Theme.Chat.NS.selection, .foregroundColor: Theme.Chat.NS.selectedText,
        ]
        private static let dragPoll: Duration = .milliseconds(50)
        /// Seçim denetimi sırası; gecikmiş eski denetim düşer.
        private var checkSerial = 0

        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard let window else { return }
            let center = NotificationCenter.default
            center.addObserver(
                self, selector: #selector(selectionChanged), name: NSTextView.didChangeSelectionNotification, object: nil
            )
            center.addObserver(self, selector: #selector(windowLeft), name: NSWindow.didResignKeyNotification, object: window)
            pressMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
                MainActor.assumeIsolated { self?.pressed(event) }
                return event
            }
        }

        override func setFrameSize(_ newSize: NSSize) {
            if newSize.width != frame.width { selection?.dismiss() }
            super.setFrameSize(newSize)
        }

        func stop() {
            NotificationCenter.default.removeObserver(self)
            if let pressMonitor { NSEvent.removeMonitor(pressMonitor) }
            pressMonitor = nil
        }

        /// Seçimi taşıyan alan editörü bu listenin içindeyse seçili metni.
        var selectedText: String? {
            guard let editor = window?.firstResponder as? NSTextView, isInTranscript(editor) else { return nil }
            let text = (editor.string as NSString).substring(with: editor.selectedRange())
            return text.contains { !$0.isWhitespace } ? text : nil
        }

        /// Yazılabilen alan (composer, arama) sohbet metni değildir.
        private func isInTranscript(_ editor: NSTextView) -> Bool {
            guard !editor.isEditable, editor.window === window, let document = enclosingScrollView?.documentView else { return false }
            return editor.isDescendant(of: document)
        }

        /// SwiftUI alanı kurarken ara seçimler bildirir: son hâline bir tur sonra
        /// bakılır. Çift tıkta beklenir, üçüncü tık düğmeye denk gelmesin.
        @objc private func selectionChanged(_ note: Notification) {
            guard let editor = note.object as? NSTextView, isInTranscript(editor) else { return }
            editor.selectedTextAttributes = Self.selectedText
            checkSerial += 1
            let serial = checkSerial
            let event = NSApp.currentEvent
            let isMouse = event.map { [.leftMouseDown, .leftMouseDragged, .leftMouseUp].contains($0.type) } ?? false
            let isMultiClick = isMouse && (event?.clickCount ?? 0) > 1
            // Klavyeyle seçimde düğme seçimin sonunda durur.
            let release = isMouse && event?.window === window ? event?.locationInWindow : nil
            Task { @MainActor [weak self] in
                if isMultiClick { try? await Task.sleep(for: Theme.Motion.selectionMultiClickDelay) }
                // Sürükleme sürerken de ara seçimler gelir: düğme bırakılınca bakılır.
                while NSEvent.pressedMouseButtons & 1 != 0, serial == self?.checkSerial {
                    try? await Task.sleep(for: Self.dragPoll)
                }
                guard let self, serial == self.checkSerial else { return }
                self.offerSelection(in: editor, releasedAt: release)
            }
        }

        private func offerSelection(in editor: NSTextView, releasedAt release: NSPoint?) {
            guard let window, let text = selectedText else { return selection?.dismiss() ?? () }
            let point = release ?? {
                let end = NSRange(location: NSMaxRange(editor.selectedRange()), length: 0)
                let screen = editor.firstRect(forCharacterRange: end, actualRange: nil)
                return window.convertPoint(fromScreen: NSPoint(x: screen.midX, y: screen.maxY))
            }()
            selection?.offer = TerminalChatSelection.Offer(text: text, point: convert(point, from: nil))
        }

        @objc private func windowLeft() { selection?.dismiss() }

        private func pressed(_ event: NSEvent) {
            guard let selection, event.window === window else { return }
            let isOnOffer = selection.offer != nil && selection.offerFrame.contains(convert(event.locationInWindow, from: nil))
            guard !isOnOffer else { return }
            // Bekleyen denetim, bu basışın kapattığı düğmeyi geri getirmesin.
            checkSerial += 1
            selection.dismiss()
        }
    }
}

/// Seçimin üstünde beliren "Add to Chat". İçeriğin üstüne bindirilir: metinle
/// birlikte kayar ve listenin dışında kırpılır.
struct TerminalChatSelectionOffer: View {
    let selection: TerminalChatSelection
    let terminalID: TerminalID
    let store: TerminalChatStore

    var body: some View {
        if let offer = selection.offer, store.composerAvailability(terminalID).acceptsInput {
            AbovePoint(point: offer.point, gap: Theme.Chat.selectionOffset) {
                Button {
                    selection.dismiss()
                    store.addQuote(offer.text, to: terminalID)
                } label: {
                    Label("Add to Chat", systemImage: "text.quote")
                        .font(Theme.Chat.meta.weight(.medium))
                        .labelStyle(.titleAndIcon)
                        .padding(.horizontal, Theme.Spacing.md)
                        .frame(height: Theme.Chat.controlSide)
                }
                .buttonStyle(HoverButtonStyle(
                    foreground: Theme.Chat.textStrong,
                    hoverForeground: Theme.Chat.railText,
                    background: .clear,
                    hoverBackground: Theme.Chat.hover,
                    cornerRadius: Theme.Chat.floatingRadius
                ))
                .padding(Theme.Spacing.xxs)
                .chatFloatingSurface()
                .fixedSize()
                .onGeometryChange(for: CGSize.self, of: \.size) { size in
                    selection.offerFrame = AbovePoint.frame(size: size, point: offer.point, gap: Theme.Chat.selectionOffset)
                }
            }
        }
    }
}

/// Tek çocuğunu bir noktanın üstüne, sol kenardan taşırmadan koyar.
struct AbovePoint: Layout {
    let point: CGPoint
    let gap: CGFloat

    static func frame(size: CGSize, point: CGPoint, gap: CGFloat) -> CGRect {
        CGRect(origin: CGPoint(x: max(0, point.x - size.width / 2), y: max(0, point.y - gap - size.height)), size: size)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) {
        guard let child = subviews.first else { return }
        let frame = Self.frame(size: child.sizeThatFits(.unspecified), point: point, gap: gap)
        child.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(frame.size))
    }
}

extension View {
    /// Sohbetin üstünde yüzen küçük yüzey (seçim menüsü, arama çubuğu, ray önizlemesi).
    func chatFloatingSurface(radius: CGFloat = Theme.Chat.menuRadius, showsBorder: Bool = true) -> some View {
        background(Theme.Chat.popover, in: RoundedRectangle(cornerRadius: radius))
            .overlay {
                if showsBorder {
                    RoundedRectangle(cornerRadius: radius)
                        .strokeBorder(Theme.Chat.composerBorder, lineWidth: Theme.Stroke.hairline)
                        .allowsHitTesting(false)
                }
            }
            .shadow(
                color: .black.opacity(Theme.Chat.floatingShadowOpacity), radius: Theme.Spacing.xl, y: Theme.Spacing.md
            )
    }
}
