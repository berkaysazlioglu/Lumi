import Foundation
import XCTest

/// Karar 169: sistemin kalın ("legacy") scrollbar'ı Lumi'de çizilmez.
///
/// Kural barındırma köklerinde bir kez uygulanır (`lumiScrollIndicators()`);
/// bir alt görünümün `.scrollIndicators(.automatic/.visible)` yazması onu
/// ezer ve fare bağlıyken o liste yeniden kalın scrollbar gösterir.
final class ScrollIndicatorLintTests: XCTestCase {
    private static let helperFile = "LumiScrollIndicators.swift"

    func testOnlyTheHelperSetsScrollIndicators() throws {
        var offenders: [String] = []
        for (name, text) in try Self.lumiUISources() where name != Self.helperFile {
            if text.contains(".scrollIndicators(") { offenders.append(name) }
        }
        XCTAssertTrue(offenders.isEmpty, "Kök kuralını ezen .scrollIndicators: \(offenders)")
    }

    func testHostingRootsApplyTheRule() throws {
        let sources = Dictionary(try Self.lumiUISources(), uniquingKeysWith: { first, _ in first })
        for root in ["RootView.swift", "DropdownPanel.swift"] {
            XCTAssertTrue(sources[root]?.contains(".lumiScrollIndicators()") == true, "\(root) kuralı uygulamıyor")
        }
    }

    /// AppKit kaydırma görünümleri ya `LumiScrollView`'dur ya da stili
    /// kendisi uygular — çıplak `NSScrollView()` kalın scrollbar çizer.
    func testAppKitScrollViewsUseTheLumiStyle() throws {
        var offenders: [String] = []
        for (name, text) in try Self.lumiUISources() where name != Self.helperFile {
            let bare = text.contains("NSScrollView()") || text.contains(": NSScrollView {")
            let styled = text.contains("applyLumiScrollerStyle()")
            if bare || (text.contains("scrollableTextView()") && !styled) { offenders.append(name) }
        }
        XCTAssertTrue(offenders.isEmpty, "Lumi stili almayan NSScrollView: \(offenders)")
    }

    private static func lumiUISources() throws -> [(String, String)] {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/LumiUI")
        let enumerator = try XCTUnwrap(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil))
        var result: [(String, String)] = []
        for case let url as URL in enumerator where url.pathExtension == "swift" {
            result.append((url.lastPathComponent, try String(contentsOf: url, encoding: .utf8)))
        }
        return result
    }
}
