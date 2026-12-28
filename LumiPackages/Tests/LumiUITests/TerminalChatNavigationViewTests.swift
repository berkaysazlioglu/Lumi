import AppKit
import LumiKit
import LumiTestSupport
@testable import LumiState
@testable import LumiUI
import SwiftUI
import XCTest

/// Karar 214: sohbette gezinmenin gerçek pencerede davranışı — ray, sağ tık,
/// metin seçimi, alt ajan görünümü — ve kabuk eylemleri (dallanma, ayar menüsü).
@MainActor
final class TerminalChatNavigationViewTests: XCTestCase {
    private static let size = NSSize(width: 960, height: 700)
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

    /// Kimliği olmayan Codex: transkript izlenmez, satırlar testindir.
    private func openChat(_ entries: [TerminalChatEntry], provider: AgentProvider = .codex) -> TerminalMeta {
        let meta = TerminalMeta(id: TerminalID(), name: "t", repoPath: "/repo", createdAt: Date(), provider: provider)
        shell.terminals.apply(.spawned(meta))
        var session = TerminalChatStore.Session()
        session.isOpen = true
        session.isLoaded = true
        session.rawEntries = entries
        session.entries = entries
        session.window = TerminalChatStore.tailWindow(entries)
        store.sessions[meta.id] = session
        return meta
    }

    private func conversation(_ turns: Int) -> [TerminalChatEntry] {
        let sentence = String(repeating: "the quick brown fox jumps over the lazy dog ", count: 12)
        return (0..<turns).flatMap { turn in
            [
                TerminalChatEntry(id: "u\(turn)", author: .user, text: "question \(turn)", timestamp: nil, turnID: "u\(turn)"),
                TerminalChatEntry(
                    id: "a\(turn)", author: .assistant,
                    text: (0..<4).map { "Paragraph \($0): \(sentence)" }.joined(separator: "\n\n"), timestamp: nil, turnID: "u\(turn)"
                ),
            ]
        }
    }

    private struct Stage {
        let window: NSWindow
        let host: NSView
    }

    private func stage(_ meta: TerminalMeta) -> Stage {
        let window = NSWindow(
            contentRect: NSRect(origin: NSPoint(x: 60, y: 60), size: Self.size), styleMask: [.titled], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: TerminalChatView(meta: meta, store: store).environment(\.shell, shell))
        window.contentView = host
        window.orderFrontRegardless()
        addTeardownBlock { @MainActor in window.close() }
        settle(0.3)
        return Stage(window: window, host: host)
    }

    private func settle(_ interval: TimeInterval = 0.1) {
        RunLoop.main.run(until: Date().addingTimeInterval(interval))
    }

    private func waitUntil(_ condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(5)
        while !condition(), Date() < deadline { settle(0.02) }
    }

    private func views<View: NSView>(_ type: View.Type, in view: NSView) -> [View] {
        (view as? View).map { [$0] } ?? view.subviews.flatMap { views(type, in: $0) }
    }

    private func pin(_ stage: Stage) throws -> ChatScrollPin.PinView {
        try XCTUnwrap(views(ChatScrollPin.PinView.self, in: stage.host).first)
    }

    private func event(_ type: NSEvent.EventType, _ point: NSPoint, in window: NSWindow) throws -> NSEvent {
        try XCTUnwrap(NSEvent.mouseEvent(
            with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        ))
    }

    /// Olay uygulamanın kuyruğundan geçer: sağ tık yakalayıcısı `NSApp.currentEvent`'e bakar.
    private func send(_ event: NSEvent) throws {
        NSApp.postEvent(event, atStart: true)
        NSApp.sendEvent(try XCTUnwrap(NSApp.nextEvent(
            matching: NSEvent.EventTypeMask(rawValue: 1 << event.type.rawValue),
            until: Date().addingTimeInterval(1), inMode: .default, dequeue: true
        )))
    }

    private func click(_ point: NSPoint, in window: NSWindow) throws {
        try send(try event(.leftMouseDown, point, in: window))
        try send(try event(.leftMouseUp, point, in: window))
    }

    /// Satırın sol üst köşesinden `offset` uzaktaki nokta, pencere koordinatında.
    private func point(_ rowID: String, offset: CGPoint, in stage: Stage) throws -> NSPoint {
        let pin = try pin(stage)
        let row = try XCTUnwrap(pin.rows?.snapshot.row(id: rowID))
        let document = try XCTUnwrap(pin.enclosingScrollView?.documentView)
        let column = (document.bounds.width - Theme.Chat.columnWidth) / 2
        return document.convert(NSPoint(x: column + offset.x, y: row.minY + pin.rowsTop + offset.y), to: nil)
    }

    // MARK: - Ray

    /// Tık, çizilen aralığın dışındaki mesaja da gider: pencere taşınır, mesaj
    /// görünen alanın üstüne oturur ve balonu parlar.
    func testRailJumpsToAPromptOutsideTheWindow() throws {
        let meta = openChat(conversation(60))
        let stage = stage(meta)
        XCTAssertGreaterThan(store.session(for: meta.id)?.hiddenCount ?? 0, 40)

        // Ray listenin ortasındadır; ilk çentik ilk mesajdır.
        let clip = try XCTUnwrap(try pin(stage).enclosingScrollView?.contentView)
        let center = clip.convert(NSPoint(x: clip.bounds.midX, y: clip.bounds.midY), to: nil).y
        let ticks = CGFloat(TerminalChatRail.maximumTicks)
        try click(NSPoint(
            x: Self.size.width - Theme.Chat.railInset - Theme.Chat.railTickWidth / 2,
            y: center + (ticks - 1) / 2 * Theme.Chat.railPitch
        ), in: stage.window)

        let expected = Theme.Chat.gutter
        waitUntil {
            guard let pin = try? self.pin(stage), let row = pin.rows?.snapshot.row(id: "u0"),
                  let clip = pin.enclosingScrollView?.contentView else { return false }
            return row.minY + pin.rowsTop - clip.bounds.minY >= expected - 1
        }
        let pin = try pin(stage)
        let row = try XCTUnwrap(pin.rows?.snapshot.row(id: "u0"), "mesaj çizilmedi")
        // İlk mesajın üstünde yer yok: liste en başta durur.
        XCTAssertEqual(pin.enclosingScrollView?.contentView.bounds.minY ?? -1, max(0, row.minY + pin.rowsTop - expected), accuracy: 1)
        XCTAssertFalse(pin.isPinned)
    }

    // MARK: - Tur açma

    /// Dipteyken bir turu açmak tıklanan çubuğu yerinde bırakır — açılma animasyonu
    /// sürerken de. Akan bir satır gelseydi liste izlerdi (son adım).
    func testOpeningATurnAtTheBottomKeepsTheClickedRowInPlace() throws {
        let meta = openChat(conversation(6))
        let stage = stage(meta)
        let pin = try pin(stage)
        let clip = try XCTUnwrap(pin.enclosingScrollView?.contentView)
        func y(_ id: String) -> CGFloat? { pin.rows?.snapshot.row(id: id).map { $0.minY - clip.bounds.minY } }
        XCTAssertTrue(pin.isPinned)
        let before = try XCTUnwrap(y("u5"))

        pin.holdReader()
        withAnimation(.easeOut(duration: 0.3)) {
            setEntries(insertingWork(after: "u5", in: conversation(6)), for: meta)
        }
        for _ in 0..<20 {
            settle(0.025)
            XCTAssertEqual(try XCTUnwrap(y("u5")), before, accuracy: 1, "tıklanan satır oynadı")
        }
        XCTAssertFalse(pin.isPinned)

        // Kapatınca liste yeniden dibe oturur.
        withAnimation(.easeOut(duration: 0.3)) { setEntries(conversation(6), for: meta) }
        settle(0.5)
        XCTAssertEqual(try XCTUnwrap(y("u5")), before, accuracy: 1)
        XCTAssertTrue(pin.isPinned)

        setEntries(conversation(7), for: meta)
        settle(0.2)
        XCTAssertEqual(clip.bounds.maxY, clip.documentView?.frame.height ?? 0, accuracy: 1, "yeni mesaj izlenir")
    }

    private func insertingWork(after id: String, in entries: [TerminalChatEntry]) -> [TerminalChatEntry] {
        let work = (0..<12).map { TerminalChatEntry(id: "w\($0)", author: .assistant, text: "work \($0)", timestamp: nil) }
        let index = entries.firstIndex { $0.id == id }! + 1
        return Array(entries[..<index]) + work + Array(entries[index...])
    }

    private func setEntries(_ entries: [TerminalChatEntry], for meta: TerminalMeta) {
        guard var session = store.sessions[meta.id] else { return }
        session.window = TerminalChatStore.window(
            session.window, from: session.entries, to: entries, isPinnedToBottom: store.pinnedToBottom[meta.id] ?? true
        )
        session.rawEntries = entries
        session.entries = entries
        store.sessions[meta.id] = session
    }

    // MARK: - Sağ tık katmanı

    /// Liste başına tek sağ tık yakalayıcı satırların düğmelerini örtmez.
    func testRowsStayClickableUnderTheContextMenuLayer() throws {
        let tools = TerminalChatEntry(id: "t", author: .assistant, text: "", timestamp: nil, kind: .tools, tools: [
            TerminalChatToolCall(id: "1", name: "Bash", label: "ls"), TerminalChatToolCall(id: "2", name: "Read", label: "a.swift"),
        ])
        let stage = stage(openChat(conversation(1) + [tools]))
        let before = try XCTUnwrap(try pin(stage).rows?.snapshot.row(id: "t"))

        try click(try point("t", offset: CGPoint(x: 20, y: (before.maxY - before.minY) / 2), in: stage), in: stage.window)
        waitUntil { ((try? self.pin(stage).rows?.snapshot.row(id: "t"))?.map { $0.maxY - $0.minY } ?? 0) > before.maxY - before.minY }

        let after = try XCTUnwrap(try pin(stage).rows?.snapshot.row(id: "t"))
        XCTAssertGreaterThan(after.maxY - after.minY, before.maxY - before.minY, "satır açılmadı")
    }

    func testRightClickOpensTheMessageMenu() throws {
        let stage = stage(openChat(conversation(1)))
        try send(try event(.rightMouseDown, try point("a0", offset: CGPoint(x: 30, y: 10), in: stage), in: stage.window))
        waitUntil { stage.window.childWindows?.isEmpty == false }
        XCTAssertEqual(stage.window.childWindows?.count, 1)
    }

    // MARK: - Metin seçimi

    /// SwiftUI metin seçimini AppKit'in alan editörü taşır: sürükleyip bırakınca
    /// "Add to Chat" doğar, başka yere basınca gider.
    func testSelectingTextOffersAddToChat() throws {
        try XCTSkipIf(ProcessInfo.processInfo.environment["CI"] != nil, "ekransız CI runner'ında gerçek pencere seçimi güvenilir değil")
        let stage = stage(openChat(conversation(1)))
        let selection = try XCTUnwrap(views(TerminalChatSelectionTracker.TrackerView.self, in: stage.host).first?.selection)
        let start = try point("a0", offset: CGPoint(x: 2, y: 9), in: stage)
        let end = NSPoint(x: start.x + 160, y: start.y)

        // Seçim kendi olay döngüsünde izlenir: devamı önceden kuyruğa konur.
        NSApp.postEvent(try event(.leftMouseDragged, NSPoint(x: start.x + 80, y: start.y), in: stage.window), atStart: false)
        NSApp.postEvent(try event(.leftMouseDragged, end, in: stage.window), atStart: false)
        NSApp.postEvent(try event(.leftMouseUp, end, in: stage.window), atStart: false)
        try send(try event(.leftMouseDown, start, in: stage.window))
        waitUntil { selection.offer != nil && selection.offer?.text == selection.text }

        let offer = try XCTUnwrap(selection.offer, "seçim görülmedi")
        XCTAssertTrue(offer.text.hasPrefix("Paragraph 0:"), offer.text)

        try click(NSPoint(x: 5, y: 400), in: stage.window)
        XCTAssertNil(selection.offer)
    }

    // MARK: - Alt ajan

    /// Esc alt ajan görünümünü kapatır; ana sohbet kaydırıldığı yerdedir.
    func testEscapeReturnsToTheConversationWhereItWas() throws {
        let agent = TerminalChatEntry(
            id: "card", author: .assistant, text: "", timestamp: nil, kind: .agent,
            agent: TerminalChatAgentRun(toolUseID: "tool", description: "Review", prompt: "look")
        )
        let meta = openChat(conversation(6) + [agent])
        let stage = stage(meta)
        let clip = try XCTUnwrap(try pin(stage).enclosingScrollView?.contentView)
        clip.scroll(to: NSPoint(x: 0, y: 300))
        settle()

        store.openSubagent("tool", in: meta.id)
        settle(0.4)
        XCTAssertEqual(views(ChatScrollPin.PinView.self, in: stage.host).count, 1, "ana liste altta durur")

        let escape = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: stage.window.windowNumber, context: nil, characters: "\u{1B}", charactersIgnoringModifiers: "\u{1B}",
            isARepeat: false, keyCode: 53
        ))
        stage.window.makeKey()
        stage.window.sendEvent(escape)
        waitUntil { self.store.reader(for: meta.id).subagentPath.isEmpty }

        XCTAssertTrue(store.reader(for: meta.id).subagentPath.isEmpty)
        XCTAssertEqual(clip.bounds.minY, 300, accuracy: 1)
        XCTAssertTrue(fixture.terminalService.writtenTexts.isEmpty, "Esc ajana gitmez")
    }

    // MARK: - Dallanma

    func testForkOpensANewTerminalInChatAndLeavesTheSourceAlone() async throws {
        let source = TerminalMeta(
            id: TerminalID(), name: "t", repoPath: "/repo", createdAt: Date(), codexSessionID: "thread-1", codexHome: "/homes/a",
            provider: .codex
        )
        shell.terminals.apply(.spawned(source))

        shell.forkChat(source)

        let call = try XCTUnwrap(fixture.terminalService.spawnCalls.first)
        XCTAssertEqual(call.command, "codex fork thread-1")
        XCTAssertEqual(call.repoPath, "/repo")
        XCTAssertEqual(call.environment, ["CODEX_HOME": "/homes/a"])
        let forked = try XCTUnwrap(fixture.terminalService.spawnedMetas.first)
        XCTAssertTrue(store.isOpen(forked.id))
        XCTAssertFalse(store.isOpen(source.id))
        XCTAssertTrue(fixture.terminalService.writtenTexts.isEmpty)
        XCTAssertTrue(fixture.terminalService.killedIDs.isEmpty)
    }

    func testForkWithoutAConversationSaysSo() {
        let meta = openChat([])
        shell.forkChat(meta)
        XCTAssertEqual(fixture.terminalService.spawnAttempts, 0)
        XCTAssertEqual(shell.toasts.toasts.last?.title, "Can't fork this chat")
    }

    // MARK: - Ayar menüsü

    func testGearMenuChangesOneSettingAtATime() {
        var preferences = TerminalChatPreferences()
        preferences.textSize = TerminalChatPreferences.textSizeRange.upperBound
        preferences.marksNewMessages = false
        var applied: [TerminalChatPreferences] = []
        let items = TerminalChatGearMenu.items(preferences) { change in
            var changed = preferences
            change(&changed)
            applied.append(changed)
        }

        for item in items {
            switch item {
            case .action(let title, _, _, let isEnabled, let action):
                XCTAssertEqual(isEnabled, title != "Increase font size", title)
                if isEnabled { action() }
            case .toggle("Wide", let isOn, _, _, let action):
                XCTAssertFalse(isOn)
                action()
            default:
                break
            }
        }

        XCTAssertEqual(applied.map(\.textSize), [27, 13, 28])
        XCTAssertEqual(applied.last?.width, .wide)
        XCTAssertTrue(applied.allSatisfy { !$0.marksNewMessages }, "diğer ayarlar korunur")
    }
}
