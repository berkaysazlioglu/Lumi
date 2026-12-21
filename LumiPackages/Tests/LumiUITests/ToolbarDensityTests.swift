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

    // MARK: - Kademe seçimi (karar 199)

    func testFittingPicksTheRoomiestTierThatFits() {
        XCTAssertEqual(ToolbarDensity.fitting(available: 400, regularWidth: 380, compactWidth: 200), .regular)
        XCTAssertEqual(ToolbarDensity.fitting(available: 380, regularWidth: 380, compactWidth: 200), .regular)
        XCTAssertEqual(ToolbarDensity.fitting(available: 379, regularWidth: 380, compactWidth: 200), .compact)
        XCTAssertEqual(ToolbarDensity.fitting(available: 199, regularWidth: 380, compactWidth: 200), .minimal)
    }

    func testUnmeasuredTierIsAssumedToFit() {
        XCTAssertEqual(ToolbarDensity.fitting(available: 10, regularWidth: nil, compactWidth: nil), .regular)
        XCTAssertEqual(ToolbarDensity.fitting(available: 10, regularWidth: 380, compactWidth: nil), .compact)
    }

    /// Görünen kopyanın kademesini kaydeder; ölçüm kopyaları sayılmaz.
    private final class DensityLog {
        var visible: [ToolbarDensity] = []
        var probed: Set<ToolbarDensity> = []
    }

    private struct DensityRecorder: View {
        let density: ToolbarDensity
        let log: DensityLog
        @Environment(\.isToolbarDensityProbe) private var isProbe
        @Environment(\.toolbarDensity) private var environmentDensity

        static let widths: [ToolbarDensity: CGFloat] = [.regular: 300, .compact: 120, .minimal: 40]

        var body: some View {
            if isProbe { log.probed.insert(density) } else { log.visible.append(environmentDensity) }
            return Color.clear.frame(width: Self.widths[density], height: 10)
        }
    }

    /// Kabı gerçek bir pencere ağacında yerleştirir; yan parçalar HStack'te
    /// top bar'daki gibi sabit genişliktedir.
    private func settledDensity(windowWidth: CGFloat, sideWidth: CGFloat = 50, inset: CGFloat = 10) -> (ToolbarDensity?, DensityLog) {
        let log = DensityLog()
        let root = HStack(spacing: 0) {
            Color.clear.frame(width: sideWidth, height: 10)
            ToolbarDensityFitter(horizontalInset: inset) { density in
                DensityRecorder(density: density, log: log)
            }
            Color.clear.frame(width: sideWidth, height: 10)
        }
        let host = NSHostingView(rootView: root)
        host.sizingOptions = []
        host.frame = NSRect(x: 0, y: 0, width: windowWidth, height: 40)
        for _ in 0..<4 {
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        return (log.visible.last, log)
    }

    func testFitterRendersTheTierThatFitsTheSpaceLeftBySiblings() {
        // Kullanılabilir = pencere − 2×yan (100) − 2×dolgu (20).
        XCTAssertEqual(settledDensity(windowWidth: 420).0, .regular, "300 sığar (kullanılabilir 300)")
        XCTAssertEqual(settledDensity(windowWidth: 419).0, .compact, "300 sığmaz, 120 sığar")
        XCTAssertEqual(settledDensity(windowWidth: 240).0, .compact, "120 tam sığar")
        XCTAssertEqual(settledDensity(windowWidth: 239).0, .minimal, "hiçbiri sığmaz: son çare")
    }

    func testFitterMeasuresRegularAndCompactWithHiddenProbes() {
        let (_, log) = settledDensity(windowWidth: 420)
        XCTAssertEqual(log.probed, [.regular, .compact], "minimal ölçülmez — son çaredir")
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
