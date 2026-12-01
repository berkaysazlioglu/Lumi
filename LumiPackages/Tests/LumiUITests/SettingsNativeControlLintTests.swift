import Foundation
import XCTest
@testable import LumiUI

/// Settings (bütün sekmeler + gösterdiği Accounts / Remote bölmeleri) ve
/// onboarding native sistem kontrolü taşımaz: `Stepper`, `DatePicker`,
/// `Picker`, `Toggle`, `.bordered` / `.borderedProminent` butonlar sistem
/// mavisi vurgusu ve sistem kabuğuyla Lumi'nin koyu mono formunda yabancı
/// duruyordu. Yerlerine `LumiStepper`, `LumiTimePicker`, `LumiDropdown`,
/// `LumiSegmented`, `SettingsToggleField` ve `LumiActionButton` kullanılır.
final class SettingsNativeControlLintTests: XCTestCase {
    private static let nativeControl = try! NSRegularExpression(
        pattern: [
            #"\b(?:Stepper|DatePicker|Picker|Toggle|Slider|Menu)\s*\("#,
            #"\.buttonStyle\(\s*\.bordered"#,
            #"\.pickerStyle\("#,
            #"\.toggleStyle\("#,
        ].joined(separator: "|")
    )

    /// Settings'in çizdiği her yüzey (dizinler özyinelemeli taranır).
    private static let scannedPaths = [
        "Settings",
        "Accounts",
        "Update/AboutUpdateStatus.swift",
        "Remote/RemoteMobilePane.swift",
        "Remote/RemoteServerSection.swift",
        "Remote/RegenerateMobileTokenDialog.swift",
        "Shell/OnboardingView.swift",
    ]

    func testSettingsSurfacesUseLumiControlsOnly() throws {
        var offenders: [String] = []
        for url in try Self.files() {
            let text = try String(contentsOf: url, encoding: .utf8)
            for (index, line) in Self.codeLines(text).enumerated() {
                let range = NSRange(line.startIndex..., in: line)
                if Self.nativeControl.firstMatch(in: line, range: range) != nil {
                    offenders.append("\(url.lastPathComponent):\(index + 1)")
                }
            }
        }
        XCTAssertEqual(offenders, [], "Native kontrol — LumiUI/Form karşılığını kullan")
    }

    // MARK: - Yardımcı

    /// Yorumlar ve `#if DEBUG` preview blokları boş satıra çevrilir.
    private static func codeLines(_ text: String) -> [String] {
        var inDebug = false
        return text.split(separator: "\n", omittingEmptySubsequences: false).map { raw in
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("#if DEBUG") { inDebug = true }
            defer { if trimmed.hasPrefix("#endif") { inDebug = false } }
            return inDebug || trimmed.hasPrefix("//") || trimmed.hasPrefix("///") ? "" : String(raw)
        }
    }

    private static func files() throws -> [URL] {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources/LumiUI")
        var files: [URL] = []
        for path in scannedPaths {
            let url = root.appendingPathComponent(path)
            if url.pathExtension == "swift" {
                XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), "\(path) yok — yol değişti mi?")
                files.append(url)
                continue
            }
            let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil)
            let found = (enumerator?.compactMap { $0 as? URL } ?? []).filter { $0.pathExtension == "swift" }
            XCTAssertFalse(found.isEmpty, "\(path) boş — yol değişti mi?")
            files += found
        }
        return files
    }
}
