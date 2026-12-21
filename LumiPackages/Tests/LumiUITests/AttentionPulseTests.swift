import AppKit
import SwiftUI
@testable import LumiUI
import XCTest

/// Karar 77 eki: dikkat vurgusu hiç sönmeden nefes alır. Karar 206: nefes Core
/// Animation'dadır — kare başına SwiftUI güncellemesi yoktur.
@MainActor
final class AttentionPulseTests: XCTestCase {
    func testPulseStartsFullDimsToFloorAndNeverGoesOut() {
        let period = AttentionPulse.period
        XCTAssertEqual(AttentionPulse.opacity(at: 0), 1, accuracy: 1e-9)
        XCTAssertEqual(AttentionPulse.opacity(at: period / 2), AttentionPulse.floor, accuracy: 1e-9)
        XCTAssertEqual(AttentionPulse.opacity(at: period), 1, accuracy: 1e-9)
        XCTAssertGreaterThan(AttentionPulse.floor, 0, "tamamen sönmez")
        for step in 0...100 {
            let value = AttentionPulse.opacity(at: period * Double(step) / 37)
            XCTAssertGreaterThanOrEqual(value, AttentionPulse.floor - 1e-9)
            XCTAssertLessThanOrEqual(value, 1 + 1e-9)
        }
    }

    // MARK: - Core Animation

    func testAnimationFollowsTheSameCurveOverOnePeriod() throws {
        let animation = AttentionPulse.makeAnimation(now: 1234.5)
        let values = try XCTUnwrap(animation.values as? [Double])

        XCTAssertEqual(animation.keyPath, "opacity")
        XCTAssertEqual(animation.duration, AttentionPulse.period)
        XCTAssertEqual(animation.repeatCount, .infinity)
        XCTAssertFalse(animation.isRemovedOnCompletion)
        XCTAssertEqual(values.first ?? 0, 1, accuracy: 1e-9)
        XCTAssertEqual(values.last ?? 0, 1, accuracy: 1e-9, "döngü kesintisiz sarar")
        XCTAssertEqual(values.min() ?? 0, AttentionPulse.floor, accuracy: 1e-9)
        for (index, value) in values.enumerated() {
            let time = AttentionPulse.period * Double(index) / Double(values.count - 1)
            XCTAssertEqual(value, AttentionPulse.opacity(at: time), accuracy: 1e-9)
        }
    }

    /// Ne zaman eklenirse eklensin her katman aynı fazdadır: başlangıç hep bir
    /// periyot sınırıdır.
    func testLayersAddedAtDifferentTimesShareOnePhase() {
        let period = AttentionPulse.period
        for now in [0.3, 17.0, 17.9, 4321.75, 99_999.01] {
            let begin = AttentionPulse.makeAnimation(now: now).beginTime
            XCTAssertNotEqual(begin, 0, "0 Core Animation'da 'şimdi' demektir")
            XCTAssertLessThanOrEqual(begin, now)
            let cycles = begin / period
            XCTAssertEqual(cycles, cycles.rounded(), accuracy: 1e-6, "başlangıç periyot sınırında (now=\(now))")
        }
    }

    func testPulseRunsOnlyWhileInAWindowAndIgnoresClicks() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 80, height: 40), styleMask: [], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let view = AttentionPulseNSView(frame: NSRect(x: 0, y: 0, width: 40, height: 20))
        XCTAssertFalse(view.isPulsing, "pencere yokken animasyon takılmaz")

        window.contentView?.addSubview(view)
        XCTAssertTrue(view.isPulsing, "pencereye girince nefes alır")
        XCTAssertNil(view.hitTest(NSPoint(x: 10, y: 10)), "tıklamaları yutmaz")

        view.removeFromSuperview()
        XCTAssertFalse(view.isPulsing)
        window.contentView?.addSubview(view)
        XCTAssertTrue(view.isPulsing, "geri gelince yeniden takılır")
    }

    // MARK: - SwiftUI yerleşimi

    private func host<V: View>(_ view: V, size: CGSize = CGSize(width: 300, height: 100)) -> (NSWindow, NSHostingView<V>) {
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let hosting = NSHostingView(rootView: view)
        hosting.frame = NSRect(origin: .zero, size: size)
        window.contentView = hosting
        hosting.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        return (window, hosting)
    }

    private func pulseViews(in view: NSView) -> [AttentionPulseNSView] {
        view.subviews.flatMap { ($0 as? AttentionPulseNSView).map { [$0] } ?? pulseViews(in: $0) }
    }

    /// Temsil edilen NSView yavaş CI runner'ında 50 ms'de doğmayabiliyor:
    /// en fazla 5 sn yoklanır.
    private func waitForPulse(in view: NSView) -> AttentionPulseNSView? {
        let deadline = Date().addingTimeInterval(5)
        while pulseViews(in: view).isEmpty, Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        return pulseViews(in: view).first
    }

    /// Reduce Motion açıksa modifier bilerek düz çizer (katman yok); GitHub'ın
    /// macOS runner'ı bu durumda olabiliyor — katmanı bekleyen testler atlanır.
    private func skipIfReduceMotion() throws {
        try XCTSkipIf(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, "Reduce Motion açık: nabız katmanı bilerek çizilmez")
    }

    private func label(_ text: String) -> some View {
        Text(text).font(Theme.Typography.captionMono).lineLimit(1)
    }

    func testOffDrawsTheContentPlainlyWithoutALayer() {
        let (_, hosting) = host(label("needs input").attentionPulse(false))
        XCTAssertTrue(pulseViews(in: hosting).isEmpty)
    }

    func testOnHostsTheContentInAPulsingLayerOfTheSameSize() throws {
        let plain = host(label("needs input").fixedSize())
        let expected = plain.1.fittingSize

        try skipIfReduceMotion()
        let (_, hosting) = host(label("needs input").attentionPulse(true).fixedSize())
        let pulse = try XCTUnwrap(waitForPulse(in: hosting))

        XCTAssertTrue(pulse.isPulsing)
        XCTAssertEqual(pulse.frame.width, expected.width, accuracy: 1, "yerleşimi özgün içerik belirler")
        XCTAssertEqual(pulse.frame.height, expected.height, accuracy: 1)
        XCTAssertEqual(pulse.subviews.count, 1, "içerik katmanın içinde çizilir")
        XCTAssertEqual(pulse.subviews.first?.frame.size ?? .zero, pulse.bounds.size)
    }

    /// Hale çerçevenin dışına taşar: katman `bleed` kadar geniş tutulur.
    func testBleedGrowsTheLayerAroundTheContent() throws {
        try skipIfReduceMotion()
        let content = Rectangle().frame(width: 60, height: 20)
        let (_, hosting) = host(content.attentionPulse(true, bleed: 16))
        let pulse = try XCTUnwrap(waitForPulse(in: hosting))

        XCTAssertEqual(pulse.frame.width, 60 + 32, accuracy: 0.5)
        XCTAssertEqual(pulse.frame.height, 20 + 32, accuracy: 0.5)
    }

    /// İç hosting view içeriği gerçekten çizer (ortam aktarımı dahil).
    func testHostedContentIsRendered() throws {
        let swatch = Rectangle().fill(Color(red: 1, green: 0, blue: 0)).frame(width: 40, height: 20)
        try skipIfReduceMotion()
        let (_, hosting) = host(swatch.attentionPulse(true), size: CGSize(width: 80, height: 40))
        let pulse = try XCTUnwrap(waitForPulse(in: hosting))
        let inner = try XCTUnwrap(pulse.subviews.first)
        inner.layoutSubtreeIfNeeded()

        let rep = try XCTUnwrap(inner.bitmapImageRepForCachingDisplay(in: inner.bounds))
        inner.cacheDisplay(in: inner.bounds, to: rep)
        let color = try XCTUnwrap(rep.colorAt(x: rep.pixelsWide / 2, y: rep.pixelsHigh / 2)?.usingColorSpace(.sRGB))
        XCTAssertGreaterThan(color.redComponent, 0.8)
        XCTAssertLessThan(color.greenComponent, 0.3)
    }

    /// Nefes alırken dış SwiftUI ağacı layout'a girmez (eski `TimelineView`
    /// yarım saniyede ~15 layout geçişi doğururdu).
    func testPulsingDoesNotDriveLayoutPasses() throws {
        try skipIfReduceMotion()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 100), styleMask: [], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let hosting = LayoutCountingHostingView(rootView: label("needs input").attentionPulse(true))
        hosting.frame = NSRect(x: 0, y: 0, width: 300, height: 100)
        window.contentView = hosting
        window.orderFrontRegardless()
        XCTAssertNotNil(waitForPulse(in: hosting))
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))

        let before = hosting.layoutCount
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        XCTAssertLessThanOrEqual(hosting.layoutCount - before, 1)
        window.close()
    }

    /// Karar 206: süregiden nabız `TimelineView` kullanmaz (kısa `NewViewHighlight` hariç).
    func testPulseSourceHasNoTimelineView() throws {
        let file = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/LumiUI/Components/AttentionPulse.swift")
        let source = try String(contentsOf: file, encoding: .utf8)
        XCTAssertFalse(source.contains("TimelineView("))
    }
}

private final class LayoutCountingHostingView<Content: View>: NSHostingView<Content> {
    private(set) var layoutCount = 0

    override func layout() {
        layoutCount += 1
        super.layout()
    }
}
