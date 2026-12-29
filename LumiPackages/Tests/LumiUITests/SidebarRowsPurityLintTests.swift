import Foundation
import XCTest

/// `Sidebar/Rows` ortak sunum katmanıdır: yerel projeler ve uzak hub ağacı aynı
/// satırları çizer. Uzak ağacın verisi kabuktan gelmez — buraya bir store ya da
/// `ShellContext` okuması sızarsa satır uzakta yerel terminale bağlanır.
final class SidebarRowsPurityLintTests: XCTestCase {
    private static let forbidden = ["@Shell", "ShellContext", "\\.shell", "import LumiState"]

    func testSharedRowsDoNotReadTheShellOrStores() throws {
        let directory = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/LumiUI/Sidebar/Rows")
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "swift" }
        XCTAssertFalse(files.isEmpty, "Sidebar/Rows boş — yol değişti mi?")
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            for token in Self.forbidden {
                XCTAssertFalse(text.contains(token), "\(file.lastPathComponent): \(token)")
            }
        }
    }
}
