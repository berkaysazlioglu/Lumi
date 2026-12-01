import Foundation
import XCTest
@testable import LumiUI

/// Ortak bileşen kütüphanesinin (`Components/`, `Form/`) ve token
/// tanımlarının (`Theme/`) ölçek kapısı (karar 61).
///
/// `DesignTokenLintTests` modül genelinde punto / köşe / boşluk / frame
/// literallerini yakalar ama kaçış yolları açık kalmıştı ve hepsi de ortak
/// katmanda yaşanmıştı: `IconButton.side = 20` (90'dan fazla çağrı yeri
/// %200'de kırpılıyordu), `static var maxListHeight: CGFloat { 260 }`, gölge
/// `radius:`/`y:` değerleri ve `Theme/`'nin hiç taranmaması yüzünden `static
/// let` kalan commit graph ölçüleri. Ortak katman tek yerden her ekrana
/// indiği için kapı burada sıkıdır. Pasif opaklık da tek değerdir
/// (`Theme.Interaction.disabledOpacity`).
final class ComponentTokenLintTests: XCTestCase {
    private static let componentRules: [Rule] = [
        Rule("ölçeklenmeyen CGFloat varsayılanı", #"var\s+\w+\s*:\s*CGFloat\??\s*=\s*[1-9]"#),
        Rule("literal döndüren CGFloat token'ı", #"CGFloat\s*\{\s*[1-9]"#),
        Rule("literal gölge yarıçapı/ofseti", #"\b(?:radius|y):\s*[1-9]"#),
        Rule("literal tracking", #"\.tracking\(\s*[0-9]"#),
        Rule("literal pasif opaklık", #"isEnabled\s*\?\s*1\s*:\s*[0-9]"#),
        Rule(
            "token'dan türeyen `static let` (ilk ölçekte donar)",
            #"static\s+let\s+\w+\s*(?::\s*CGFloat\s*)?=\s*Theme\.(?:scaled|Spacing|Radius|Row|Stroke)"#
        ),
    ]

    /// Token tanımları literal taşır (`Theme.scaled(11)`), ama ölçü token'ı
    /// `static let` olamaz: ilk erişimdeki ölçekte donar.
    private static let themeRules: [Rule] = [
        Rule("`static let` ölçü token'ı (ölçeği atlar)", #"static\s+let\s+\w+\s*:\s*\[?CGFloat\]?\s*="#),
    ]

    func testSharedComponentsUseScaledTokens() throws {
        let offenders = try Self.scan("Components", rules: Self.componentRules)
            + Self.scan("Form", rules: Self.componentRules)
        XCTAssertEqual(offenders, [], "Theme.scaled / Theme.Interaction / Theme.Typography token'ı kullan")
    }

    func testThemeMetricTokensFollowTheScale() throws {
        XCTAssertEqual(
            try Self.scan("Theme", rules: Self.themeRules), [],
            "Ölçü token'ı `static var … { Theme.scaled(…) }` olmalı (karar 61)"
        )
    }

    // MARK: - Yardımcı

    private struct Rule {
        let name: String
        let regex: NSRegularExpression

        init(_ name: String, _ pattern: String) {
            self.name = name
            // Kalıplar sabittir; derlenemezse test zaten anlamsızdır.
            self.regex = try! NSRegularExpression(pattern: pattern)
        }
    }

    /// Dizindeki ihlaller: `dosya:satır kural`.
    private static func scan(_ directory: String, rules: [Rule]) throws -> [String] {
        var offenders: [String] = []
        for url in try swiftFiles(in: directory) {
            let text = try String(contentsOf: url, encoding: .utf8)
            for (index, line) in nonPreviewLines(text).enumerated() {
                let range = NSRange(line.startIndex..., in: line)
                for rule in rules where rule.regex.firstMatch(in: line, range: range) != nil {
                    offenders.append("\(url.lastPathComponent):\(index + 1) \(rule.name)")
                }
            }
        }
        return offenders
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

    private static func swiftFiles(in directory: String) throws -> [URL] {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources/LumiUI/\(directory)")
        let files = try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "swift" }
        XCTAssertFalse(files.isEmpty, "\(directory) boş — yol değişti mi?")
        return files
    }
}
