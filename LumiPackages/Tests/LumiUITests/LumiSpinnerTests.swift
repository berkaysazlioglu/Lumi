import AppKit
@testable import LumiUI
import XCTest

/// Uygulamanın tek yükleme göstergesi (karar 174–175): dönüş tempo hesabı bir
/// tam turun içinde kalır, dönüş Core Animation'dadır ve "reduce motion"da durur;
/// sistem `ProgressView`'u LumiUI'a geri gelmez.
@MainActor
final class LumiSpinnerTests: XCTestCase {
    func testOneTurnPerPeriod() {
        let period = LumiSpinner.period
        XCTAssertEqual(LumiSpinner.angle(at: 0), 0, accuracy: 1e-9)
        XCTAssertEqual(LumiSpinner.angle(at: period / 4), 90, accuracy: 1e-9)
        XCTAssertEqual(LumiSpinner.angle(at: period / 2), 180, accuracy: 1e-9)
        XCTAssertEqual(LumiSpinner.angle(at: period), 0, accuracy: 1e-9, "tur sarar")
    }

    func testAngleStaysWithinOneTurn() {
        for step in -50...50 {
            let angle = LumiSpinner.angle(at: LumiSpinner.period * Double(step) / 7)
            XCTAssertGreaterThanOrEqual(angle, 0)
            XCTAssertLessThan(angle, 360)
        }
    }

    /// Yay tam halka değildir (dönüş görünsün) ve arka halka yaydan sönüktür.
    func testArcIsPartialAndTrackIsDimmer() {
        XCTAssertGreaterThan(LumiSpinner.arcFraction, 0)
        XCTAssertLessThan(LumiSpinner.arcFraction, 1)
        XCTAssertLessThan(LumiSpinner.trackOpacity, 1)
    }

    /// Dönüş Core Animation'dadır: pencerede çalışır, "reduce motion"da
    /// (isAnimating == false) katmandan kalkar.
    func testRotationRunsInCoreAnimationAndStopsForReduceMotion() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 40, height: 40), styleMask: [], backing: .buffered, defer: true)
        let spinner = SpinnerNSView(frame: NSRect(x: 0, y: 0, width: 16, height: 16))
        spinner.configure(color: .white, isAnimating: true)
        XCTAssertFalse(spinner.isRotating, "pencere yokken animasyon takılmaz")

        window.contentView?.addSubview(spinner)
        XCTAssertTrue(spinner.isRotating, "pencereye girince döner")

        spinner.configure(color: .white, isAnimating: false)
        XCTAssertFalse(spinner.isRotating, "reduce motion: sabit")
    }

    /// Gösterge tıklamaları yutmaz (buton etiketinde de durur).
    func testSpinnerDoesNotInterceptClicks() {
        let spinner = SpinnerNSView(frame: NSRect(x: 0, y: 0, width: 16, height: 16))
        XCTAssertNil(spinner.hitTest(NSPoint(x: 8, y: 8)))
    }

    /// Karar 175: LumiUI'da sistem spinner'ı yok — tek gösterge `LumiSpinner`.
    func testNoSystemProgressViewInLumiUI() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/LumiUI")
        let enumerator = try XCTUnwrap(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil))
        var offenders: [String] = []
        for case let url as URL in enumerator where url.pathExtension == "swift" {
            let code = try String(contentsOf: url, encoding: .utf8)
                .components(separatedBy: "\n")
                .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
                .joined(separator: "\n")
            if code.contains("ProgressView(") || code.contains("NSProgressIndicator") {
                offenders.append(url.lastPathComponent)
            }
        }
        XCTAssertTrue(offenders.isEmpty, "Sistem spinner'ı: \(offenders)")
    }
}
