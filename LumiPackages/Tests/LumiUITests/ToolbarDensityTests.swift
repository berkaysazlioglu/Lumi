import Foundation
import SwiftUI
import XCTest
@testable import LumiUI

/// Dar pencerede top bar'ın orta bölgesinin kademeli sıkışması
/// (`ToolbarDensity`) ve bar ölçülerinin arayüz zoom'unu (karar 61) izlemesi.
@MainActor
final class ToolbarDensityTests: XCTestCase {
    private var fixture: ShellContextFixture!

    override func setUp() async throws {
        fixture = await ShellContextFixture.make()
    }

    override func tearDown() async throws {
        fixture?.stop()
        fixture = nil
        Theme.uiScale = 1
    }

    private func registry() -> ToolbarRegistry {
        var registry = ToolbarRegistry()
        registry.register(contentsOf: [
            ToolbarItemDescriptor(
                id: ToolbarItemID("route.title"), region: .center, order: -30,
                dropsWhenNarrow: true, makeView: { AnyView(EmptyView()) }
            ),
            ToolbarItemDescriptor(id: .arrangeTerminals, region: .center, order: -5, makeView: { AnyView(EmptyView()) }),
            ToolbarItemDescriptor(id: .newTerminal, region: .center, order: 10, makeView: { AnyView(EmptyView()) }),
        ])
        return registry
    }

    private func ids(_ density: ToolbarDensity) -> [ToolbarItemID] {
        registry().items(in: .center, context: fixture.context, density: density).map(\.id)
    }

    // MARK: - Kademeler

    func testTiersAreOrderedFromRoomiestToTightest() {
        XCTAssertEqual(ToolbarDensity.allCases, [.regular, .compact, .minimal])
        XCTAssertTrue(ToolbarDensity.regular.showsLabels)
        XCTAssertFalse(ToolbarDensity.compact.showsLabels)
        XCTAssertFalse(ToolbarDensity.minimal.showsLabels)
    }

    func testOnlyTheMinimalTierDropsOptionalItems() {
        let all: [ToolbarItemID] = [ToolbarItemID("route.title"), .arrangeTerminals, .newTerminal]
        XCTAssertEqual(ids(.regular), all)
        XCTAssertEqual(ids(.compact), all, "compact yalnız metinleri düşürür, öğeleri değil")
        XCTAssertEqual(ids(.minimal), [.arrangeTerminals, .newTerminal], "kontroller hiçbir kademede düşmez")
    }

    func testDescriptorsAreEssentialByDefault() {
        let descriptor = ToolbarItemDescriptor(id: .logo, region: .leading, order: 0, makeView: { AnyView(EmptyView()) })
        XCTAssertFalse(descriptor.dropsWhenNarrow)
    }

    func testDensityDefaultsToRegularOutsideTheBar() {
        XCTAssertEqual(EnvironmentValues().toolbarDensity, .regular)
    }

    // MARK: - Arayüz ölçeği (karar 61)

    func testRegionSpacingFollowsTheInterfaceScale() {
        let atActualSize = ToolbarRegion.allCases.map(\.spacing)
        XCTAssertEqual(atActualSize, [8, 6, 4, 8, 12], "design/03 §7.4 değerleri %100'de aynen kalır")

        Theme.uiScale = 1.5

        XCTAssertEqual(ToolbarRegion.allCases.map(\.spacing), atActualSize.map { $0 * 1.5 })
    }

    func testHeaderHeightFollowsTheInterfaceScale() {
        XCTAssertEqual(HeaderBarView.height, TopBarMetrics.height)

        Theme.uiScale = 1.25

        XCTAssertEqual(HeaderBarView.height, TopBarMetrics.height, "zoom sonrası bar traffic light'larla hizalı kalır")
        XCTAssertEqual(HeaderBarView.height, 45)
    }
}
