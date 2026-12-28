import Foundation
import LumiKit
import LumiTestSupport
import XCTest
@testable import LumiState

/// Arka planda açılan terminal (telefon, hub controller'ı, Lumi araçları) seçili
/// terminalin yerini almaz; kullanıcının açtığı ve seçili terminal yokken açılan
/// bugünkü gibi seçilir.
@MainActor
final class TerminalBackgroundSpawnTests: XCTestCase {
    private var service: FakeTerminalService!
    private var terminals: TerminalListStore!

    override func setUp() async throws {
        service = FakeTerminalService()
        terminals = TerminalListStore(service: service, toasts: ToastStore(autoDismissAfter: 60))
    }

    /// Servisin `.spawned` olayı store'a bir sonraki turda işlenir; testte elle.
    @discardableResult
    private func open(inBackground: Bool, joining view: CustomViewID? = nil) throws -> TerminalMeta {
        let meta = try XCTUnwrap(terminals.spawn(in: "/repo", joining: view, inBackground: inBackground))
        terminals.apply(.spawned(meta))
        return meta
    }

    func testBackgroundSpawnLeavesTheSelectedTerminalSelected() throws {
        let active = try open(inBackground: false)
        let focusesBefore = service.focusCalls.count

        let background = try open(inBackground: true)

        XCTAssertEqual(terminals.activeTerminalID, active.id)
        XCTAssertEqual(service.focusCalls.count, focusesBefore, "klavye de yerinde kalır")
        XCTAssertNotNil(terminals.meta(for: background.id), "terminal listeye girer")
    }

    func testBackgroundSpawnIsSelectedWhenNoTerminalIs() throws {
        let background = try open(inBackground: true)

        XCTAssertEqual(terminals.activeTerminalID, background.id)
        XCTAssertEqual(service.focusCalls.last, background.id)
    }

    func testATerminalTheUserOpensStillTakesTheSelection() throws {
        try open(inBackground: false)

        let second = try open(inBackground: false)

        XCTAssertEqual(terminals.activeTerminalID, second.id)
    }

    /// Remote yolu servisten açar ve kimliği aynı turda bildirir.
    func testANotedSpawnFromTheServiceIsTreatedAsBackground() throws {
        let active = try open(inBackground: false)
        let remote = try service.spawn(repoPath: "/repo", task: nil, command: "claude")

        terminals.noteBackgroundSpawn(remote.id)
        terminals.apply(.spawned(remote))

        XCTAssertEqual(terminals.activeTerminalID, active.id)
    }

    /// İşaret tek kullanımlıktır ve bilinen terminal için yazılmaz.
    func testTheMarkDoesNotOutliveTheSpawn() throws {
        let active = try open(inBackground: false)
        let background = try open(inBackground: true)
        XCTAssertTrue(terminals.backgroundSpawnIDs.isEmpty)

        terminals.noteBackgroundSpawn(active.id)
        XCTAssertTrue(terminals.backgroundSpawnIDs.isEmpty, "listeye girmiş terminal için işaret tutulmaz")

        terminals.focus(background.id)
        XCTAssertEqual(terminals.activeTerminalID, background.id, "sonradan seçilebilir")
    }

    /// Karar 180: arka planda açılan terminal view'a yine katılır.
    func testBackgroundSpawnStillJoinsItsCustomView() throws {
        let active = try open(inBackground: false)
        let view = try XCTUnwrap(terminals.createCustomView(with: active.id))

        let background = try open(inBackground: true, joining: view)

        XCTAssertEqual(terminals.terminals(in: .custom(view)).map(\.id), [active.id, background.id])
        XCTAssertEqual(terminals.activeTerminalID, active.id)
    }

    /// Kapanan seçili terminalden sonra seçim boşsa arka plan terminali alır.
    func testAStaleSelectionDoesNotBlockABackgroundSpawn() throws {
        let only = try open(inBackground: false)
        terminals.apply(.exited(only.id, code: 0))
        XCTAssertNil(terminals.activeTerminalID)

        let background = try open(inBackground: true)

        XCTAssertEqual(terminals.activeTerminalID, background.id)
    }
}
