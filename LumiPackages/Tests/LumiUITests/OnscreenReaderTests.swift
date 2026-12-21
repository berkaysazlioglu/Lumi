import AppKit
import SwiftUI
import XCTest
@testable import LumiUI

/// Karar 207: SwiftUI içeriğinin gerçekten ekranda olup olmadığı — kaydırma
/// alanının dışına düşen kart "ekranda değil"dir.
@MainActor
final class OnscreenReaderTests: XCTestCase {
    private final class Flipped: NSView {
        override var isFlipped: Bool { true }
    }

    private func drain() {
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    }

    func testProbeInsideAScrollViewFollowsScrolling() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 300, height: 200))
        let document = Flipped(frame: NSRect(x: 0, y: 0, width: 300, height: 2000))
        scroll.documentView = document
        window.contentView = scroll
        window.orderFrontRegardless()
        defer { window.close() }

        let probe = OnscreenReader.ProbeView(frame: NSRect(x: 0, y: 0, width: 300, height: 150))
        var changes: [Bool] = []
        probe.onChange = { changes.append($0) }
        document.addSubview(probe)
        drain()
        guard window.occlusionState.contains(.visible) else {
            // Başsız ortamda pencere görünür sayılmaz: kaydırma ölçülemez.
            XCTAssertFalse(probe.isOnscreen)
            return
        }
        XCTAssertEqual(changes, [true])

        scroll.contentView.scroll(to: NSPoint(x: 0, y: 1000))
        scroll.reflectScrolledClipView(scroll.contentView)
        drain()
        XCTAssertEqual(changes, [true, false], "kaydırma alanının dışında")

        scroll.contentView.scroll(to: NSPoint(x: 0, y: 0))
        scroll.reflectScrolledClipView(scroll.contentView)
        drain()
        XCTAssertEqual(changes, [true, false, true])
    }

    func testProbeWithoutAWindowIsNotOnscreenAndIgnoresClicks() {
        let probe = OnscreenReader.ProbeView(frame: NSRect(x: 0, y: 0, width: 10, height: 10))
        XCTAssertFalse(probe.isOnscreen)
        XCTAssertNil(probe.hitTest(NSPoint(x: 5, y: 5)))
        probe.report()
        XCTAssertNil(probe.reported, "penceresiz ölçüm bildirilmez")
    }

    // MARK: - Kod vurgusu önbelleği

    func testHighlightCacheReturnsWhatWasStoredForTheSameCodeLanguageAndSize() {
        let cache = MarkdownHighlightCache.shared
        cache.removeAll()
        let key = MarkdownHighlightCache.Key(code: "let a = 1", fileName: "x.swift", fontSize: 12)
        XCTAssertNil(cache.text(for: key))

        cache.store(AttributedString("let a = 1"), for: key)

        XCTAssertEqual(cache.text(for: key), AttributedString("let a = 1"))
        XCTAssertNil(cache.text(for: .init(code: "let a = 2", fileName: "x.swift", fontSize: 12)))
        XCTAssertNil(cache.text(for: .init(code: "let a = 1", fileName: "x.py", fontSize: 12)))
        XCTAssertNil(cache.text(for: .init(code: "let a = 1", fileName: "x.swift", fontSize: 14)), "zoom ayrı girdidir")
        cache.removeAll()
        XCTAssertNil(cache.text(for: key))
    }
}
