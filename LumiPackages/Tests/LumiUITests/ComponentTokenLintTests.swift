import Foundation
import XCTest
@testable import LumiUI

/// Ortak bileşen kütüphanesinin (`Components/`, `Form/`) token kapısı.
///
/// `DesignTokenLintTests` modül genelinde punto / köşe / boşluk / frame
/// literallerini yakalar ama üç kaçış yolu açık kalmıştı ve üçü de ortak
/// bileşenlerde yaşanmıştı: `IconButton.side = 20` (90'dan fazla çağrı yeri
/// %200'de kırpılıyordu), `static var maxListHeight: CGFloat { 260 }` ve
/// gölge `radius:`/`y:` değerleri. Ortak bileşen tek yerden her ekrana
/// indiği için kapı burada sıkıdır. Pasif opaklık da tek değerdir
/// (`Theme.Interaction.disabledOpacity`).
final class ComponentTokenLintTests: XCTestCase {
    private static let directories = ["Components", "Form"]

    private static let rules: [(name: String, regex: NSRegularExpression)] = [
        ("ölçeklenmeyen CGFloat varsayılanı", regex(#"var\s+\w+\s*:\s*CGFloat\??\s*=\s*[1-9]"#)),
        ("literal döndüren CGFloat token'ı", regex(#"CGFloat\s*\{\s*[1-9]"#)),
        ("literal gölge yarıçapı/ofseti", regex(#"\b(?:radius|y):\s*[1-9]"#)),
        ("literal tracking", regex(#"\.tracking\(\s*[0-9]"#)),
        ("literal pasif opaklık", regex(#"isEnabled\s*\?\s*1\s*:\s*[0-9]"#)),
    ]

    func testSharedComponentsUseScaledTokens() throws {
        var offenders: [String] = []
        for url in try Self.swiftFiles() {
            let text = try String(contentsOf: url, encoding: .utf8)
            for (index, line) in Self.nonPreviewLines(text).enumerated() {
                for rule in Self.rules where rule.regex.firstMatch(
                    in: line, range: NSRange(line.startIndex..., in: line)
                ) != nil {
                    offenders.append("\(url.lastPathComponent):\(index + 1) \(rule.name)")
                }
            }
        }
        XCTAssertEqual(offenders, [], "Theme.scaled / Theme.Interaction / Theme.Typography token'ı kullan")
    }

    // MARK: - Yardımcı

    private static func regex(_ pattern: String) -> NSRegularExpression {
        // Kalıplar sabittir; derlenemezse test zaten anlamsızdır.
        try! NSRegularExpression(pattern: pattern)
    }

    /// `#if DEBUG` preview blokları ve yorum satırları boş satıra çevrilir
    /// (satır numaraları korunur).
    private static func nonPreviewLines(_ text: String) -> [String] {
        var inDebug = false
        return text.split(separator: "\n", omittingEmptySubsequences: false).map { raw in
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("#if DEBUG") { inDebug = true }
            defer { if trimmed.hasPrefix("#endif") { inDebug = false } }
            return inDebug || trimmed.hasPrefix("//") ? "" : String(raw)
        }
    }

    private static func swiftFiles() throws -> [URL] {
        let sources = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources/LumiUI")
        return try directories.flatMap { directory -> [URL] in
            let url = sources.appendingPathComponent(directory)
            let files = try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)
            XCTAssertFalse(files.isEmpty, "\(directory) boş — yol değişti mi?")
            return files.filter { $0.pathExtension == "swift" }
        }
    }
}
