import AppKit
@testable import LumiUI
import XCTest

/// Panelin dışına basışı izleyen olay izleyicisinin ömrü: yalnız panel açıkken
/// ve bölgelerden biri penceredeyken kuruludur — görünüm `onDisappear` almadan
/// düşse de kayıtlı kalmaz.
@MainActor
final class ChatOutsidePressTests: XCTestCase {
    private var window: NSWindow!
    private var watcher: ChatOutsidePress!
    private var region: ChatOutsidePressRegion.RegionView!
    private var presses = 0

    override func setUp() async throws {
        _ = NSApplication.shared
        window = NSWindow(
            contentRect: NSRect(x: 80, y: 80, width: 300, height: 200), styleMask: [.titled], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 200))
        window.orderFrontRegardless()
        watcher = ChatOutsidePress()
        region = ChatOutsidePressRegion.RegionView(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
        watcher.add(region)
        window.contentView?.addSubview(region)
        presses = 0
    }

    override func tearDown() async throws {
        watcher.stop()
        window.close()
        window = nil
    }

    /// Basış doğrudan `NSApp.sendEvent`'e verilir: yerel izleyiciler orada çalışır.
    ///
    /// Kuyruktan (`postEvent` + `nextEvent`) GEÇİRİLMEZ: `nextEvent` uygulamanın
    /// olay kuyruğunu pompalar ve pencere sunucusunun bekleyen AppKit olayını
    /// işletir — test sürecinde pencereler o andan sonra "görünür" sayılmaya
    /// başlar. Bu süreç geneli bir izdir: kuyruğu hiç pompalanmamış süreçte
    /// pencerenin görünür olmamasına yaslanan sonraki süitleri
    /// (`OnscreenReaderTests`) bozuyordu.
    private func press(_ point: NSPoint) throws {
        NSApp.sendEvent(try XCTUnwrap(NSEvent.mouseEvent(
            with: .leftMouseDown, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        )))
    }

    private let inside = NSPoint(x: 50, y: 50)
    private let outside = NSPoint(x: 200, y: 150)

    func testReportsPressesOutsideTheRegionsOnlyWhileWatching() throws {
        XCTAssertFalse(watcher.isWatching, "panel kapalıyken izleyici kurulmaz")
        try press(outside)
        XCTAssertEqual(presses, 0)

        watcher.watch { self.presses += 1 }
        XCTAssertTrue(watcher.isWatching)
        try press(inside)
        XCTAssertEqual(presses, 0, "bölgenin içi dışarı sayılmaz")
        try press(outside)
        XCTAssertEqual(presses, 1)

        watcher.stop()
        XCTAssertFalse(watcher.isWatching)
        try press(outside)
        XCTAssertEqual(presses, 1)
    }

    /// Görünüm `onDisappear` almadan düştü: bölge pencereden çıkınca izleyici kalkar.
    func testMonitorIsRemovedWhenTheRegionsLeaveTheWindow() throws {
        watcher.watch { self.presses += 1 }
        region.removeFromSuperview()
        XCTAssertFalse(watcher.isWatching, "penceresiz bölgenin izleyicisi kayıtlı kalmaz")
        try press(outside)
        XCTAssertEqual(presses, 0)
    }

    /// SwiftUI görünümü taşırken bölge bir an pencereden çıkar: panel hâlâ
    /// açıktır, bölge dönünce izleme sürer.
    func testWatchingResumesWhenTheRegionComesBack() throws {
        watcher.watch { self.presses += 1 }
        region.removeFromSuperview()
        window.contentView?.addSubview(region)
        XCTAssertTrue(watcher.isWatching)
        try press(outside)
        XCTAssertEqual(presses, 1)

        // Panel kapandıktan sonra dönen bölge izleyiciyi geri getirmez.
        watcher.stop()
        region.removeFromSuperview()
        window.contentView?.addSubview(region)
        XCTAssertFalse(watcher.isWatching)
    }

    func testOneRegionOnScreenKeepsTheMonitor() {
        let panel = ChatOutsidePressRegion.RegionView(frame: NSRect(x: 0, y: 100, width: 100, height: 100))
        watcher.add(panel)
        window.contentView?.addSubview(panel)
        watcher.watch { self.presses += 1 }

        panel.removeFromSuperview()
        XCTAssertTrue(watcher.isWatching, "hap ekranda: panelin kapanması izleyiciyi kaldırmaz")
        region.removeFromSuperview()
        XCTAssertFalse(watcher.isWatching)
    }
}
