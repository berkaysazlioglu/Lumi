import AppKit
import SwiftUI

/// SwiftUI içeriği gerçekten ekranda mı (karar 207): penceresi görünür (örtülü /
/// küçültülmüş / başka Space'te değil) ve bir parçası kırpılmadan görünüyor
/// (kaydırma alanının dışına düşmedi). `onAppear` / `onDisappear` bunları
/// bilmez: görünüm ağaçta durdukça "görünür" sayılır.
///
/// Terminal host'unun karar 200'deki ölçüsünün SwiftUI içeriği için karşılığı.
struct OnscreenReader: NSViewRepresentable {
    let onChange: (Bool) -> Void

    func makeNSView(context: Context) -> ProbeView {
        let view = ProbeView()
        view.onChange = onChange
        return view
    }

    func updateNSView(_ view: ProbeView, context: Context) {
        view.onChange = onChange
    }

    static func dismantleNSView(_ view: ProbeView, coordinator: ()) {
        view.stopObserving()
    }

    final class ProbeView: NSView {
        var onChange: (Bool) -> Void = { _ in }
        /// Son bildirilen durum — yalnız değişim iletilir.
        private(set) var reported: Bool?
        private var observers: [NSObjectProtocol] = []

        /// Görünmez ve tıklanamaz: yalnız ölçer.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        var isOnscreen: Bool {
            guard let window else { return false }
            return window.occlusionState.contains(.visible) && !visibleRect.isEmpty
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stopObserving()
            reported = nil
            guard let window else { return }
            let center = NotificationCenter.default
            let report: @Sendable (Notification) -> Void = { [weak self] _ in
                MainActor.assumeIsolated { self?.report() }
            }
            observers.append(center.addObserver(
                forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main, using: report
            ))
            if let clipView = enclosingScrollView?.contentView {
                clipView.postsBoundsChangedNotifications = true
                observers.append(center.addObserver(
                    forName: NSView.boundsDidChangeNotification, object: clipView, queue: .main, using: report
                ))
            }
            self.report()
        }

        override func layout() {
            super.layout()
            report()
        }

        func stopObserving() {
            observers.forEach(NotificationCenter.default.removeObserver)
            observers = []
        }

        /// Ölçüm layout sırasında da gelir; SwiftUI durumuna bir tur sonra
        /// yazılır (görünüm güncellenirken durum değiştirilmez).
        func report() {
            guard window != nil else { return }
            let onscreen = isOnscreen
            guard reported != onscreen else { return }
            reported = onscreen
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.reported == onscreen else { return }
                    self.onChange(onscreen)
                }
            }
        }
    }
}

extension View {
    /// İçerik ekrana girip çıktıkça çağrılır (pencere örtülmesi ve kaydırma dahil).
    func onOnscreenChange(_ action: @escaping (Bool) -> Void) -> some View {
        background(OnscreenReader(onChange: action))
    }
}
