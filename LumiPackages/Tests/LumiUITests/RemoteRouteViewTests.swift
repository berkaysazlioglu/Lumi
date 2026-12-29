import AppKit
import LumiKit
import LumiTestSupport
import SwiftUI
import XCTest
@testable import LumiState
@testable import LumiUI

/// Remote route'u: sayfa anahtarı ve hub yokken adresle ekleme, gerçek pencerede.
@MainActor
final class RemoteRouteViewTests: XCTestCase {
    private var fixture: ShellContextFixture!
    private var stage: RemoteSidebarStage!
    private var controller: RemoteControllerStore { fixture.context.remoteController }
    private var fake: FakeRemoteControllerService { fixture.remoteController }

    private static let size = NSSize(width: 600, height: 400)
    private static let barY = Theme.Spacing.xl

    override func setUp() async throws {
        fixture = await ShellContextFixture.make()
    }

    override func tearDown() async throws {
        stage?.close()
        stage = nil
        fixture?.stop()
        fixture = nil
    }

    private func show(_ page: RemotePage) async {
        controller.page = page
        stage = RemoteSidebarStage(shell: fixture.context, size: Self.size) {
            RemoteRouteView(remote: fixture.context.remote, controller: controller, mirrors: StubRemoteMirrors())
        }
        await stage.settle(.milliseconds(300))
    }

    func testThePageSwitchFollowsAndDrivesTheStore() async throws {
        await show(.thisMac)
        let thisMac = try Self.pixels(of: stage.host)

        // Anahtar 260pt; bölmeler eşit genişliktedir.
        for (x, page) in [(CGFloat(60), RemotePage.terminal), (232, .mobile), (146, .thisMac)] {
            try stage.click(x: x, y: Self.barY)
            await stage.settle()
            XCTAssertEqual(controller.page, page)
        }
        controller.page = .mobile
        await stage.settle(.milliseconds(300))
        XCTAssertNotEqual(try Self.pixels(of: stage.host), thisMac, "sayfa store'u izlemedi")
    }

    /// Hub yokken Projects'te `Remote` bölümü çizilmez: ilk hub buradan eklenir.
    func testAHubCanBeAddedByAddressWhileThereIsNone() async throws {
        fixture.context.layout.toggleSidebarRemoteCollapsed()
        await show(.terminal)
        try await openAddForm()

        try stage.enter("not an address!")
        await stage.settle(.milliseconds(300))
        XCTAssertEqual(fake.addedHubs, [])
        XCTAssertFalse(stage.popoverFields.isEmpty, "hata formda gösterilir")

        try stage.enter("10.0.0.5, 10.0.0.6:5000")
        await stage.waitUntil("form kapanmadı") { self.stage.popover == nil }
        XCTAssertEqual(Set(fake.addedHubs.map(\.address.description)), ["10.0.0.5:47600", "10.0.0.6:5000"])
        XCTAssertFalse(fixture.context.layout.isSidebarRemoteCollapsed, "eklenen hub görünür")
    }

    func testTheEmptyTerminalPageOffersAddingOnlyWithoutHubs() async throws {
        fake.emit(.hubsChanged([RemoteSample.build]))
        await stage?.settle()
        let store = controller
        await show(.terminal)
        await stage.waitUntil { !store.hubs.isEmpty }
        await stage.settle(.milliseconds(300))

        try await stage.sweep(x: Self.size.width / 2)

        XCTAssertNil(stage.popover)
    }

    /// Boş durumun düğmesi yazının altında, ortadadır.
    private func openAddForm() async throws {
        for y in stride(from: Self.size.height / 2, to: Self.size.height, by: 8) where stage.popover == nil {
            try stage.click(x: Self.size.width / 2, y: y)
            await stage.settle(.milliseconds(60))
        }
        await stage.waitUntil("adres formu açılmadı") { !self.stage.popoverFields.isEmpty }
    }

    private static func pixels(of view: NSView) throws -> Data {
        try XCTUnwrap(try RemoteSidebarStage.bitmap(of: view).tiffRepresentation)
    }
}
