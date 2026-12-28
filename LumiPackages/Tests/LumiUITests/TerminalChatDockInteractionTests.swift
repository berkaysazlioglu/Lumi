import AppKit
import LumiKit
import LumiTestSupport
@testable import LumiState
@testable import LumiUI
import SwiftUI
import XCTest

/// Chat'in altındaki etkileşimler gerçek pencerede: arka plan hapının paneli
/// (aç / kapa, satır içi ayrıntı, dışarı tık, `Show in chat`), popover düğmesine
/// ikinci tık ve tek komutluk satırın tek başlığı.
@MainActor
final class TerminalChatDockInteractionTests: XCTestCase {
    private typealias Region = ChatOutsidePressRegion.RegionView

    private var fixture: ShellContextFixture!
    private var shell: ShellContext { fixture.context }
    private var store: TerminalChatStore { fixture.context.terminalChat }

    override func setUp() async throws {
        _ = NSApplication.shared
        fixture = await ShellContextFixture.make()
    }

    override func tearDown() async throws {
        fixture?.stop()
        fixture = nil
    }

    // MARK: - Düzenek

    private static let command = "make serve \\\n  --port 8080 \\\n  --watch Sources"

    private var backgroundCall: TerminalChatToolCall {
        TerminalChatToolCall(
            id: "c1", name: "Bash", label: "make serve", detail: Self.command,
            output: "Command running in background with ID: bash_1", shell: TerminalChatShellRun(taskID: "bash_1"),
            category: .command, summary: "Start the dev server", isFinished: true
        )
    }

    private func tools(_ calls: [TerminalChatToolCall]) -> TerminalChatEntry {
        TerminalChatEntry(id: "t", author: .assistant, text: "", timestamp: nil, kind: .tools, tools: calls, turnID: "u0")
    }

    /// Komutun satırı sohbetin başında, liste dipte: satır ekranın dışındadır.
    private func stageWithBackgroundCommand(size: NSSize = TerminalChatStage.size) -> (TerminalChatStage, TerminalMeta) {
        let first = TerminalChatEntry(id: "u0", author: .user, text: "start it", timestamp: nil, turnID: "u0")
        let later = TerminalChatStage.conversation(8).map { entry in
            TerminalChatEntry(id: "x" + entry.id, author: entry.author, text: entry.text, timestamp: nil, turnID: "x" + (entry.turnID ?? ""))
        }
        let meta = TerminalChatStage.openChat([first, tools([backgroundCall])] + later, in: shell)
        store.sessions[meta.id]?.backgroundTasks = [
            TerminalChatBackgroundTask(id: "c1", kind: .shell, title: "make serve", entryID: "t"),
        ]
        let stage = TerminalChatStage(meta, shell: shell, size: size)
        addTeardownBlock { @MainActor in stage.close() }
        return (stage, meta)
    }

    private func frame(_ region: Region) -> NSRect { region.convert(region.bounds, to: nil) }

    /// Hapa tıklar; panelin bölgesini döndürür.
    private func openPanel(_ stage: TerminalChatStage, _ meta: TerminalMeta) throws -> Region {
        let pill = try XCTUnwrap(stage.views(Region.self).first, "hap çizilmedi")
        try stage.click(NSPoint(x: frame(pill).midX, y: frame(pill).midY))
        XCTAssertTrue(stage.waitUntil(timeout: 2) { stage.views(Region.self).count == 2 }, "panel açılmadı")
        XCTAssertTrue(store.composer(for: meta.id).isBackgroundPanelOpen)
        return try XCTUnwrap(stage.views(Region.self).first { $0 !== pill })
    }

    /// Paneldeki ilk satırın ortası.
    private func firstRow(of panel: Region) -> NSPoint {
        let rect = frame(panel)
        return NSPoint(x: rect.midX, y: rect.maxY - Theme.Chat.Dock.popoverPadding - Theme.Chat.Dock.chipHeight / 2)
    }

    // MARK: - Arka plan hapı

    func testCommandRowOpensItsDetailInPlaceAndClosesOnTheSecondClick() throws {
        let (stage, meta) = stageWithBackgroundCommand()
        let panel = try openPanel(stage, meta)
        let collapsed = frame(panel).height
        let row = firstRow(of: panel)

        try stage.click(row)
        XCTAssertTrue(stage.waitUntil(timeout: 2) { self.frame(panel).height > collapsed + 40 }, "ayrıntı satırın içinde açılmadı")
        XCTAssertTrue(store.composer(for: meta.id).isBackgroundPanelOpen, "satıra tık paneli kapatmaz")

        // Panel yukarı doğru büyür (animasyonu bitsin): aynı satıra ikinci tık.
        stage.settle(0.4)
        try stage.click(firstRow(of: panel))
        XCTAssertTrue(stage.waitUntil(timeout: 2) { abs(self.frame(panel).height - collapsed) < 2 }, "ikinci tık ayrıntıyı kapatmadı")
    }

    func testPressOutsideClosesThePanelAndThePillTogglesIt() throws {
        let (stage, meta) = stageWithBackgroundCommand()
        let composer = store.composer(for: meta.id)
        _ = try openPanel(stage, meta)

        // Listenin sol üstü: panelin ve hapın dışı.
        try stage.click(NSPoint(x: 24, y: TerminalChatStage.size.height - 60))
        XCTAssertTrue(stage.waitUntil(timeout: 2) { !composer.isBackgroundPanelOpen }, "dışarı tık paneli kapatmadı")
        XCTAssertTrue(stage.waitUntil(timeout: 2) { stage.views(Region.self).count == 1 })

        // Hap: aç, aynı düğmeyle kapat (dışarı tık sayılıp yeniden açılmaz).
        let pill = try XCTUnwrap(stage.views(Region.self).first)
        _ = try openPanel(stage, meta)
        try stage.click(NSPoint(x: frame(pill).midX, y: frame(pill).midY))
        stage.settle(0.3)
        XCTAssertFalse(composer.isBackgroundPanelOpen, "hapa ikinci tık paneli kapatır")
    }

    func testShowInChatGoesToTheCommandAndOpensIt() throws {
        let (stage, meta) = stageWithBackgroundCommand()
        let pin = try stage.pin()
        let clip = try XCTUnwrap(pin.enclosingScrollView?.contentView)
        func isOnscreen() -> Bool {
            guard let row = pin.rows?.snapshot.row(id: "t") else { return false }
            return row.maxY + pin.rowsTop > clip.bounds.minY && row.minY + pin.rowsTop < clip.bounds.maxY
        }
        XCTAssertFalse(isOnscreen(), "düzenek: komutun satırı ekranın dışında başlamalı")
        let closed = try XCTUnwrap(stage.height(of: "t"))

        let panel = try openPanel(stage, meta)
        try stage.click(firstRow(of: panel))
        XCTAssertTrue(stage.waitUntil(timeout: 2) { self.frame(panel).height > 120 })
        stage.settle(0.4)
        let rect = frame(panel)
        // `Show in chat`: ayrıntının sağ alt köşesindeki düğme.
        try stage.click(NSPoint(
            x: rect.maxX - Theme.Chat.Dock.popoverPadding - Theme.Spacing.md - 30,
            y: rect.minY + Theme.Chat.Dock.popoverPadding + Theme.Spacing.md + Theme.Chat.Dock.chipHeight / 2
        ))

        XCTAssertTrue(stage.waitUntil(timeout: 3) { isOnscreen() }, "liste komutun satırına kaymadı")
        XCTAssertFalse(store.composer(for: meta.id).isBackgroundPanelOpen, "panel kapanır")
        let entry = try XCTUnwrap(store.session(for: meta.id)?.rawEntries.first { $0.id == "t" })
        XCTAssertTrue(store.disclosures(for: meta.id).isOpen(TerminalChatRowKey.make(entry)), "araç satırı açık gelir")
        XCTAssertTrue(stage.waitUntil(timeout: 2) { (stage.height(of: "t") ?? 0) > closed + 20 }, "komutun ayrıntısı görünür")
    }

    func testPanelFitsANarrowCard() throws {
        let size = NSSize(width: 360, height: 560)
        let (stage, meta) = stageWithBackgroundCommand(size: size)
        let panel = try openPanel(stage, meta)
        try stage.click(firstRow(of: panel))
        stage.settle(0.4)
        let rect = frame(panel)
        XCTAssertGreaterThanOrEqual(rect.minX, 0, "panel kartın solundan taşıyor")
        XCTAssertLessThanOrEqual(rect.maxX, size.width, "panel kartın sağından taşıyor")
        XCTAssertLessThanOrEqual(rect.maxY, size.height, "panel kartın üstünden taşıyor")
    }

    /// `/` menüsü yukarı açılır ve hapın üstünde durur: hapın yerine basılan tık
    /// menünündür, paneli açmaz.
    func testComposerMenuCoversThePill() throws {
        let (stage, meta) = stageWithBackgroundCommand()
        let pill = try XCTUnwrap(stage.views(Region.self).first)
        let spot = NSPoint(x: frame(pill).midX, y: frame(pill).midY)
        let composer = store.composer(for: meta.id)
        composer.type("/")
        XCTAssertTrue(stage.waitUntil(timeout: 2) { self.store.slashMenu(for: meta.id) != nil }, "düzenek: `/` menüsü açılmalı")
        stage.settle(0.3)

        try stage.click(spot)
        stage.settle(0.3)
        XCTAssertFalse(composer.isBackgroundPanelOpen, "tık menünün altındaki hapa gitti")
    }

    // MARK: - Tek komutluk satır

    /// Başlığın altında ikinci bir aç/kapa satırı yoktur: eskiden komutu yineleyen
    /// üye satırı kendi kutusunu açıp kapatıyor, grubu kapatmıyordu.
    func testLoneCommandHasOneToggle() throws {
        let call = TerminalChatToolCall(
            id: "c1", name: "Bash", label: "make test", detail: "make test",
            output: (0..<12).map { "line \($0)" }.joined(separator: "\n"),
            category: .command, summary: "Run the tests", isFinished: true
        )
        let entries = TerminalChatStage.conversation(1) + [tools([call])]
        let meta = TerminalChatStage.openChat(entries, in: shell)
        let stage = TerminalChatStage(meta, shell: shell)
        addTeardownBlock { @MainActor in stage.close() }
        let closed = try XCTUnwrap(stage.height(of: "t"))
        let header = try stage.point("t", offset: CGPoint(x: 40, y: closed / 2))

        try stage.click(header)
        XCTAssertTrue(stage.waitUntil(timeout: 2) { (stage.height(of: "t") ?? 0) > closed + 60 }, "tek tık komutu ve çıktıyı açmalı")
        stage.settle(ChatScrollPin.holdDuration + 0.2)
        let opened = try XCTUnwrap(stage.height(of: "t"))

        // Eski üye satırının yeri: başlığın hemen altı.
        try stage.click(try stage.point("t", offset: CGPoint(x: 60, y: closed + Theme.Chat.lineRowHeight / 2)))
        stage.settle(0.4)
        XCTAssertEqual(try XCTUnwrap(stage.height(of: "t")), opened, accuracy: 1, "başlığın altında aç/kapa satırı olmamalı")
        let member = TerminalChatRowKey.make(entries[2], "call:c1")
        XCTAssertTrue(store.disclosures(for: meta.id).isOpen(member, default: true), "üyenin ayrı durumu yazılmamalı")

        try stage.click(try stage.point("t", offset: CGPoint(x: 40, y: closed / 2)))
        XCTAssertTrue(stage.waitUntil(timeout: 2) { abs((stage.height(of: "t") ?? 0) - closed) < 1 }, "başlık her şeyi kapatır")
    }

    // MARK: - Popover düğmesi

    /// İkinci tık popover'ı kapatır ve kapalı bırakır (dışarı-tık kapanışı ile
    /// düğme eylemi yarışıp yeniden açmaz).
    func testSecondClickOnAPopoverButtonClosesIt() throws {
        let meta = TerminalMeta(
            id: TerminalID(), name: "t", repoPath: "/repo", createdAt: Date(), claudeSessionID: "sid",
            launchedClaudeDirectly: true, provider: .claude
        )
        shell.terminals.apply(.spawned(meta))
        store.composer(for: meta.id).permissionMode = .manual
        let stage = TerminalChatStage(meta, shell: shell)
        addTeardownBlock { @MainActor in stage.close() }

        typealias Dock = Theme.Chat.Dock
        let cardLeft = max(Theme.Spacing.xl, (TerminalChatStage.size.width - Theme.Chat.columnWidth) / 2)
        let mode = NSPoint(
            x: cardLeft + Dock.cardPadding + Dock.controlSide + Theme.Spacing.xxs + Dock.iconSide / 2,
            y: Theme.Spacing.xl + Dock.cardPadding + Dock.controlSide / 2
        )
        try stage.click(mode)
        XCTAssertTrue(stage.waitUntil(timeout: 2) { stage.window.childWindows?.isEmpty == false }, "izin menüsü açılmadı")
        stage.settle(0.4)

        try stage.click(mode)
        XCTAssertTrue(stage.waitUntil(timeout: 2) { stage.window.childWindows?.isEmpty != false }, "ikinci tık kapatmadı")
        stage.settle(0.6)
        XCTAssertTrue(stage.window.childWindows?.isEmpty != false, "popover yeniden açıldı")
    }

    // MARK: - Dibe sabitleme bildirimi

    /// Yeni görünüm durumunu ilk oturtmada bildirir: store önceki görünümden
    /// "yukarıda" bilgisini taşıyorsa (yukarı kaydır → maximize) düzelir.
    func testFreshListReportsItsPinEvenWhenNothingChanged() throws {
        let meta = TerminalChatStage.openChat(TerminalChatStage.conversation(8), in: shell)
        store.setPinnedToBottom(false, for: meta.id)
        let stage = TerminalChatStage(meta, shell: shell)
        addTeardownBlock { @MainActor in stage.close() }
        XCTAssertTrue(try stage.pin().isPinned)
        XCTAssertTrue(stage.waitUntil(timeout: 2) { self.store.pinnedToBottom[meta.id] == true }, "ilk durum bildirilmedi")
    }
}
