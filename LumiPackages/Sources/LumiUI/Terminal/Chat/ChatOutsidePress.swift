import AppKit
import SwiftUI

/// Yüzen bir panelin dışına basılınca haber verir (arka plan hapı). Panel düz
/// bir `.overlay`'dir: dışarısını saran bir SwiftUI yakalayıcısı yoktur ve öyle
/// bir yakalayıcı tıkı yutardı. Burada tık yutulmaz — basılan şey de tepki verir;
/// "içerisi" sayılan bölgeler AppKit'ten ölçülür.
///
/// Olay izleyicisi yalnız panel açıkken VE bölgelerden biri penceredeyken
/// kuruludur. Kaldırılması görünümün `onDisappear`'ına bırakılmaz: görünüm o
/// çağrıyı almadan düşerse (içerik view'ı baştan kurulur, pencere kapanır)
/// izleyici uygulama boyunca kayıtlı kalır ve her basışta koşardı.
@MainActor
final class ChatOutsidePress {
    private let regions = NSHashTable<NSView>.weakObjects()
    private var monitor: Any?
    /// Panel açıkken dışarı basışta çağrılır; `stop()` ile düşer.
    private var onOutside: (@MainActor () -> Void)?

    /// Olay izleyicisi kurulu mu.
    var isWatching: Bool { monitor != nil }

    func add(_ view: ChatOutsidePressRegion.RegionView) {
        view.watcher = self
        regions.add(view)
        refresh()
    }

    /// Panel açıldı: bölgelerin dışındaki basışta `onOutside` çağrılır.
    func watch(_ onOutside: @escaping @MainActor () -> Void) {
        self.onOutside = onOutside
        refresh()
    }

    func stop() {
        onOutside = nil
        refresh()
    }

    /// Bölge pencereye girdi / çıktı; `removing` sökülen bölgedir.
    fileprivate func regionChanged(removing view: NSView? = nil) {
        if let view { regions.remove(view) }
        refresh()
    }

    /// Bölge pencereden bir an çıkıp dönebilir (SwiftUI görünümü taşır): istek
    /// (`onOutside`) durur, izleyici bölge dönünce yeniden kurulur.
    private func refresh() {
        let isNeeded = onOutside != nil && regions.allObjects.contains { $0.window != nil }
        if isNeeded, monitor == nil {
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
                // Yerel izleyici ana thread'de çağrılır; değilse dokunulmaz
                // (`assumeIsolated` süreci düşürürdü).
                guard Thread.isMainThread else { return event }
                MainActor.assumeIsolated { self?.pressed(event) }
                return event
            }
        } else if !isNeeded, let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
    }

    private func pressed(_ event: NSEvent) {
        guard let onOutside, !isInside(event) else { return }
        onOutside()
    }

    private func isInside(_ event: NSEvent) -> Bool {
        regions.allObjects.contains { view in
            view.window === event.window && view.bounds.contains(view.convert(event.locationInWindow, from: nil))
        }
    }
}

/// Panelin "içerisi" sayılan bölge; `background` olarak konur.
struct ChatOutsidePressRegion: NSViewRepresentable {
    let watcher: ChatOutsidePress

    func makeNSView(context: Context) -> RegionView {
        let view = RegionView()
        watcher.add(view)
        return view
    }

    func updateNSView(_ view: RegionView, context: Context) {}

    static func dismantleNSView(_ view: RegionView, coordinator: ()) {
        view.watcher?.regionChanged(removing: view)
    }

    /// Yalnız yer tutar: tıkları almaz.
    final class RegionView: NSView {
        fileprivate(set) weak var watcher: ChatOutsidePress?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            watcher?.regionChanged()
        }
    }
}
