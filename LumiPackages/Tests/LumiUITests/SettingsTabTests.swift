import Foundation
import XCTest
@testable import LumiUI

/// Settings sekmelerinin kaydı (Faz 7.3): "yeni sekme = 1 dosya + 1 case".
@MainActor
final class SettingsTabTests: XCTestCase {
    func testEveryTabHasStableIdentityIconAndTitle() {
        for tab in SettingsTab.allCases {
            XCTAssertEqual(tab.id, tab.rawValue)
            XCTAssertFalse(tab.icon.isEmpty, "\(tab) ikonsuz")
            XCTAssertFalse(tab.title.isEmpty, "\(tab) başlıksız")
        }
    }

    func testIdentifiersAreUnique() {
        let ids = SettingsTab.allCases.map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count)
    }

    func testIconsAreUnique() {
        // Navigasyonda ikon tek ayırt edici işaret; tekrarı kullanıcıyı yanıltır.
        let icons = SettingsTab.allCases.map(\.icon)
        XCTAssertEqual(Set(icons).count, icons.count)
    }

    /// Karar 187: kayıt sırası navigasyon sırasıdır (gruplar art arda).
    func testTabOrderIsTheDeclaredOne() {
        XCTAssertEqual(
            SettingsTab.allCases,
            [.general, .accounts, .remote, .agent, .session, .usage, .terminal, .chat, .appearance, .notifications, .shortcuts, .about]
        )
    }

    // MARK: - Navigasyon grupları (karar 187)

    func testGroupsListTheirTabsInNavigationOrder() {
        XCTAssertEqual(SettingsTabGroup.setUp.tabs, [.general, .accounts, .remote])
        XCTAssertEqual(SettingsTabGroup.agents.tabs, [.agent, .session, .usage])
        XCTAssertEqual(SettingsTabGroup.interface.tabs, [.terminal, .chat, .appearance, .notifications, .shortcuts])
        XCTAssertEqual(SettingsTabGroup.footer.tabs, [.about])
    }

    /// Gruplar art arda okununca kayıt sırası çıkar: her sekme tam bir
    /// grupta ve gruplar kayıtta karışmaz.
    func testGroupsCoverEveryTabExactlyOnceInOrder() {
        let flattened = SettingsTabGroup.allCases.flatMap(\.tabs)
        XCTAssertEqual(flattened, SettingsTab.allCases)
    }

    /// Başlıklı gruplar üstte, başlıksız `footer` (About) en sonda ve dipte.
    func testOnlyTheFooterIsUntitledAndItComesLast() {
        XCTAssertEqual(SettingsTabGroup.allCases.last, .footer)
        XCTAssertNil(SettingsTabGroup.footer.title)
        for group in SettingsTabGroup.allCases where group != .footer {
            XCTAssertFalse(group.title?.isEmpty ?? true, "\(group) başlıksız")
        }
        XCTAssertEqual(SettingsTab.allCases.last, .about)
    }

    /// Her sekmenin gövdesi kendi `SettingsTabContent` birimidir ve hangi
    /// sekmeye ait olduğunu bilir — kayıt ile gövde ayrışmaz.
    func testEachTabContentDeclaresItsOwnTab() {
        for tab in SettingsTab.allCases {
            XCTAssertEqual(tab.descriptor.contentType.tab, tab, "\(tab) başka bir sekmenin gövdesini kuruyor")
        }
    }

    /// Kayıt tektir: iki sekme aynı gövdeyi kuramaz.
    func testEachTabHasItsOwnContentType() {
        let types = SettingsTab.allCases.map { ObjectIdentifier($0.descriptor.contentType) }
        XCTAssertEqual(Set(types).count, types.count)
    }

    /// Her sekme dosyası ayrıdır ve makul boyutta kalır (820 satırlık
    /// `SettingsView`'a geri dönülmesin diye).
    func testEachTabLivesInItsOwnFileUnder200Lines() throws {
        let directory = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources/LumiUI/Settings/Tabs")
        let files = try FileManager.default
            .contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "swift" }
        XCTAssertEqual(files.count, SettingsTab.allCases.count)
        for file in files {
            let lines = try String(contentsOf: file, encoding: .utf8)
                .split(separator: "\n", omittingEmptySubsequences: false).count
            XCTAssertLessThanOrEqual(lines, 200, "\(file.lastPathComponent) çok büyüdü")
        }
    }

    /// Kabuk yalnız kompozisyondur.
    func testSettingsShellStaysSmall() throws {
        let shell = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources/LumiUI/Settings/SettingsShell.swift")
        let lines = try String(contentsOf: shell, encoding: .utf8)
            .split(separator: "\n", omittingEmptySubsequences: false).count
        XCTAssertLessThanOrEqual(lines, 120)
    }
}
