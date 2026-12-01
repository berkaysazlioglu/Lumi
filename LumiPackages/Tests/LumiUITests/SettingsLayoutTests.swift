import Foundation
import XCTest
import LumiKit
@testable import LumiUI

/// Settings sekmelerinin ortak düzeni ve sunum metinleri.
@MainActor
final class SettingsLayoutTests: XCTestCase {
    // MARK: - Ortak iskelet

    /// Her sekme (kimlik bloğuyla açılan About hariç) kökünü `SettingsPage`
    /// ile kurar: başlık sekmenin adıdır, dikey ritim tek yerdedir. Sekme
    /// dosyası `LumiSectionTitle`'ı doğrudan çağırırsa başlık navigasyondan
    /// ayrışır ve ritim yeniden sekmeye özel olur.
    func testEveryTabBuildsItsRootWithSettingsPage() throws {
        for (name, source) in try tabSources() where name != "AboutSettingsTab.swift" {
            XCTAssertTrue(source.contains("SettingsPage("), "\(name) SettingsPage kullanmıyor")
            XCTAssertFalse(source.contains("LumiSectionTitle("), "\(name) başlığı kendisi çiziyor")
        }
    }

    /// Bool ayar ipucunun altında anahtar olarak çizilmez — tek kalıp
    /// `SettingsToggleField` (anahtar sağda). Orchestrator satırları ayrı bir
    /// işle kaldırılacağı için bilinçli olarak sayılmaz.
    func testBooleanSettingsUseTheSharedToggleField() throws {
        for (name, source) in try tabSources() {
            let switches = source.components(separatedBy: "LumiToggleSwitch(").count - 1
            let orchestratorSwitches = source.components(separatedBy: "label: \"Orchestrator").count - 1
            XCTAssertEqual(switches, orchestratorSwitches, "\(name) anahtarı elle yerleştiriyor")
        }
    }

    // MARK: - Font ailesi seçenekleri

    func testFontOptionsStartWithBundledDefault() {
        let options = TerminalFontFamilyOptions.make(installed: ["Menlo", "SF Mono"], current: "")
        XCTAssertEqual(options.map(\.value), ["", "Menlo", "SF Mono"])
        XCTAssertEqual(options.first?.label, TerminalFontFamilyOptions.defaultLabel)
    }

    func testUninstalledCurrentFamilyStaysVisibleAndMarked() {
        let options = TerminalFontFamilyOptions.make(installed: ["Menlo"], current: "Fira Code")
        XCTAssertEqual(options.map(\.value), ["", "Fira Code", "Menlo"])
        XCTAssertEqual(options[1].label, "Fira Code (not installed)")
    }

    func testInstalledCurrentFamilyIsNotDuplicated() {
        let options = TerminalFontFamilyOptions.make(installed: ["Menlo"], current: "Menlo")
        XCTAssertEqual(options.map(\.value), ["", "Menlo"])
    }

    /// `LumiDropdown` seçenek kimliği etikettir; aynı etiket iki kez çıkmamalı.
    func testFontOptionLabelsAreUnique() {
        let options = TerminalFontFamilyOptions.make(
            installed: ["JetBrains Mono", "Menlo"],
            current: "Gone Mono"
        )
        let labels = options.map(\.label)
        XCTAssertEqual(Set(labels).count, labels.count)
    }

    // MARK: - Kısayol ekseni etiketi (karar 62 + 65)

    func testIndexShortcutLabelsNameProjectsNotRepoTabs() {
        XCTAssertEqual(IndexShortcutStyle.repoOnControl.displayLabel, "⌃ Project · ⌘ Terminal")
        XCTAssertEqual(IndexShortcutStyle.repoOnCommand.displayLabel, "⌘ Project · ⌃ Terminal")
    }

    // MARK: - Yardımcılar

    private func tabSources() throws -> [(String, String)] {
        let directory = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources/LumiUI/Settings/Tabs")
        return try FileManager.default
            .contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "swift" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .map { ($0.lastPathComponent, try String(contentsOf: $0, encoding: .utf8)) }
    }
}
