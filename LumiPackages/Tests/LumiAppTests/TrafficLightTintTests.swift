import AppKit
import CoreImage
import XCTest
@testable import LumiAppCore

/// Traffic light'lar hover dışında tek renktir (karar 186).
@MainActor
final class TrafficLightTintTests: XCTestCase {
    private func makeWindow() -> NSWindow {
        NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1400, height: 900),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
    }

    private func buttons(of window: NSWindow) -> [NSButton] {
        TrafficLightLayout.buttonTypes.compactMap { window.standardWindowButton($0) }
    }

    private func sensor(of window: NSWindow) -> TrafficLightHoverView? {
        window.standardWindowButton(.closeButton)?.superview
            .flatMap(TrafficLightHoverView.existing(in:))
    }

    func testButtonsStartMonochrome() {
        let window = makeWindow()

        TrafficLightLayout.apply(to: window)

        for button in buttons(of: window) {
            XCTAssertFalse(button.contentFilters.isEmpty, "hover yokken tek renk filtresi takılı olmalı")
        }
    }

    func testHoverRestoresNativeColorsAndLeavingMonochromesAgain() throws {
        let window = makeWindow()
        TrafficLightLayout.apply(to: window)
        let sensor = try XCTUnwrap(sensor(of: window))

        sensor.setPointerInside(true)
        for button in buttons(of: window) {
            XCTAssertTrue(button.contentFilters.isEmpty, "hover'da AppKit'in renkleri")
        }

        sensor.setPointerInside(false)
        for button in buttons(of: window) {
            XCTAssertFalse(button.contentFilters.isEmpty)
        }
    }

    /// Resize başına yeniden uygulanır: tek sensör kalır, butonların birleşik
    /// çerçevesini kaplar ve tıklama yutmaz.
    func testSensorIsInstalledOnceOverTheButtons() throws {
        let window = makeWindow()

        TrafficLightLayout.apply(to: window)
        TrafficLightLayout.apply(to: window)

        let titlebarView = try XCTUnwrap(window.standardWindowButton(.closeButton)?.superview)
        let sensors = titlebarView.subviews.filter { $0 is TrafficLightHoverView }
        XCTAssertEqual(sensors.count, 1)
        let union = buttons(of: window).map(\.frame).reduce(NSRect.null) { $0.union($1) }
        XCTAssertEqual(sensors.first?.frame, union)
        XCTAssertNil(sensors.first?.hitTest(NSPoint(x: union.midX, y: union.midY)))
    }

    /// Hover'dayken tekrar uygulamak (resize) rengi bozmaz.
    func testReapplyingWhileHoveredKeepsNativeColors() throws {
        let window = makeWindow()
        TrafficLightLayout.apply(to: window)
        try XCTUnwrap(sensor(of: window)).setPointerInside(true)

        TrafficLightLayout.apply(to: window)

        for button in buttons(of: window) {
            XCTAssertTrue(button.contentFilters.isEmpty)
        }
    }

    /// Focus mode butonlarla birlikte sensörü de gizler; dönüş tek renktir.
    func testHidingResetsToMonochrome() throws {
        let window = makeWindow()
        TrafficLightLayout.apply(to: window)
        let sensor = try XCTUnwrap(sensor(of: window))
        sensor.setPointerInside(true)

        TrafficLightLayout.setHidden(true, in: window)
        XCTAssertTrue(sensor.isHidden)
        XCTAssertFalse(sensor.isPointerInside)

        TrafficLightLayout.setHidden(false, in: window)
        XCTAssertFalse(sensor.isHidden)
        for button in buttons(of: window) {
            XCTAssertFalse(button.contentFilters.isEmpty)
        }
    }

    /// Filtre her rengi aynı tona eşler (kırmızı ve yeşil aynı çıkar) ve
    /// alfayı korur (butonun dışı şeffaf kalır).
    func testIdleFilterMapsEveryColorToOneToneAndKeepsAlpha() throws {
        let red = try render(CIColor(red: 1, green: 0.37, blue: 0.34))
        let green = try render(CIColor(red: 0.16, green: 0.78, blue: 0.25))
        let clear = try render(CIColor(red: 0, green: 0, blue: 0, alpha: 0))

        XCTAssertEqual(red, green, "üç buton tek renk")
        XCTAssertEqual(red.last, 255, "opak piksel opak kalır")
        XCTAssertEqual(clear.last, 0, "şeffaf piksel şeffaf kalır")
    }

    private func render(_ color: CIColor) throws -> [UInt8] {
        let filter = try XCTUnwrap(TrafficLightTint.idleFilters.first)
        filter.setValue(
            CIImage(color: color).cropped(to: CGRect(x: 0, y: 0, width: 1, height: 1)),
            forKey: kCIInputImageKey
        )
        let output = try XCTUnwrap(filter.outputImage)
        var pixel = [UInt8](repeating: 0, count: 4)
        CIContext().render(
            output,
            toBitmap: &pixel,
            rowBytes: 4,
            bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
            format: .RGBA8,
            colorSpace: CGColorSpace(name: CGColorSpace.sRGB)
        )
        return pixel
    }
}
