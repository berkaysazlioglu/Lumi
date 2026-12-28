import AppKit
import LumiKit
@testable import LumiState
import LumiTerminal
import LumiTestSupport
import XCTest

/// Kullanıcının tek katı şartı (karar 214): chat görünümüne geçip dönmek
/// terminale DOKUNMAZ. Gerçek PTY, gerçek emülatör, gerçek store; ajanın yerinde
/// kendisine gelen baytları sayan bir betik var (`ChatAgentStub`).
@MainActor
final class TerminalChatLivePTYTests: XCTestCase {
    private var manager: TerminalSessionManager!
    private var terminals: TerminalListStore!
    private var chat: TerminalChatStore!
    private var window: NSWindow!
    private var stub: ChatAgentStub!
    private var id: TerminalID!

    private static let startup: Duration = .seconds(20)

    override func tearDown() async throws {
        stub?.remove()
        manager?.killAll()
        manager?.shutdown()
        window = nil
    }

    /// Terminali gerçek boyutlu bir pencerede açar ve ajan hazır olana kadar bekler.
    private func start(_ provider: AgentProvider, _ mode: ChatAgentStub.Mode) async throws {
        stub = try ChatAgentStub(provider: provider, mode: mode)
        manager = TerminalSessionManager(eventMonitor: nil)
        terminals = TerminalListStore(service: manager, toasts: ToastStore(autoDismissAfter: 60))
        chat = TerminalChatStore(
            source: FakeTerminalChatSource(events: []), terminals: terminals, images: FakeTerminalChatImages(),
            screens: manager.viewRegistry
        )
        let spawned = try manager.spawn(repoPath: stub.directory.path, task: nil, command: stub.command)
        id = spawned.id
        terminals.apply(.spawned(TerminalMeta(
            id: id, name: "t", repoPath: stub.directory.path, createdAt: Date(),
            claudeSessionID: provider == .claude ? "sid" : nil, codexSessionID: provider == .codex ? "tid" : nil, provider: provider
        )))
        attach()
        let stub = self.stub!
        await waitUntil(timeout: Self.startup, "ajan başlamadı") { stub.pid != nil }
        guard mode == .composer else { return }
        let chat = self.chat!, id = self.id!
        await waitUntil(timeout: Self.startup, "mesaj kutusu çizilmedi") { chat.promptLine(id) == .empty }
    }

    private func attach() {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 600), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 900, height: 600))
        window.contentView?.addSubview(container)
        manager.viewRegistry.attachView(for: id, into: container)
        // Host'un yaptığı: frame oturunca PTY emülatörün ızgarasını alır.
        terminalView?.setFrameSize(container.bounds.size)
    }

    private var terminalView: NSView? { window.contentView?.subviews.first?.subviews.first }
    private var screenText: String { manager.viewRegistry.screenLines(id).joined(separator: "\n") }

    // MARK: - Geçiş

    func testTogglingDuringOutputNeverTouchesTheTerminal() async throws {
        for provider in AgentProvider.allCases {
            try await start(provider, .stream)
            let pid = try XCTUnwrap(stub.pid)
            let output = collectOutput()
            await waitUntil(timeout: .seconds(5), "çıktı akmıyor") { output.text.contains("line ") }
            let (resizes, shell) = (stub.resizeCount, manager.processID(for: id))

            for _ in 0..<50 {
                chat.toggle(id)
                try await Task.sleep(for: .milliseconds(10))
            }

            await waitUntil(timeout: .seconds(30), "çıktı tamamlanmadı") { output.text.contains(ChatAgentStub.streamEnd) }
            XCTAssertEqual(stub.pid, pid)
            XCTAssertEqual(kill(pid, 0), 0, "\(provider): süreç yaşıyor")
            XCTAssertEqual(manager.processID(for: id), shell)
            XCTAssertEqual(stub.input, Data(), "\(provider): geçiş terminale bayt yazdı")
            XCTAssertEqual(stub.resizeCount, resizes, "\(provider): geçiş terminali boyutlandırdı")
            let numbers = output.lineNumbers
            XCTAssertEqual(numbers.last, ChatAgentStub.streamLines)
            XCTAssertEqual(numbers, Array((numbers.first ?? 0) ... ChatAgentStub.streamLines), "\(provider): çıktı kaybı")
            let end = ChatAgentStub.streamEnd
            await waitUntil(timeout: .seconds(5), "emülatör geride kaldı") { screenText.contains(end) }
            try await tearDown()
        }
    }

    func testClosingTheChatReturnsTheKeyboardToTheTerminal() async throws {
        try await start(.codex, .composer)
        chat.toggle(id)
        let field = NSTextView(frame: NSRect(x: 0, y: 0, width: 100, height: 20))
        window.contentView?.addSubview(field)
        XCTAssertTrue(window.makeFirstResponder(field), "composer odakta")
        chat.toggle(id)
        XCTAssertTrue(window.firstResponder === terminalView)
        XCTAssertEqual(stub.input, Data())
    }

    // MARK: - Gönderim

    func testClosingTheChatAtAnyMomentStillSendsTheMessageOnce() async throws {
        for provider in AgentProvider.allCases {
            try await start(provider, .composer)
            for (index, delay) in [0, 100, 400, 600].enumerated() {
                let message = "message \(index) for \(provider.rawValue)"
                chat.toggle(id)
                chat.composer(for: id).draft = message
                let (chat, id) = (self.chat!, self.id!)
                let sending = Task { await chat.send(id) }
                try await Task.sleep(for: .milliseconds(delay))
                chat.toggle(id)
                await sending.value
                let stub = self.stub!
                await waitUntil(timeout: .seconds(5), "\(message) ulaşmadı") { stub.submitted.count == index + 1 }
                XCTAssertEqual(stub.submitted.last, message)
            }
            XCTAssertEqual(stub.input.filter { $0 == 0x0D }.count, 4, "\(provider): mesaj başına bir Enter")
            try await tearDown()
        }
    }

    func testMultilineMessageArrivesInOnePiece() async throws {
        try await start(.codex, .composer)
        chat.toggle(id)
        chat.composer(for: id).draft = "one\ntwo\n\nfour"
        await chat.send(id)
        let stub = self.stub!
        await waitUntil(timeout: .seconds(5)) { !stub.submitted.isEmpty }
        XCTAssertEqual(stub.submitted, [#"one\ntwo\n\nfour"#])
    }

    // MARK: - Boşta ve çıkışta sessizlik

    func testStopWritesNothingWhenTheAgentIsIdle() async throws {
        try await start(.claude, .composer)
        chat.toggle(id)
        for _ in 0..<5 { chat.stop(id) }
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(stub.input, Data())
    }

    func testNothingReachesTheShellOnceTheAgentExits() async throws {
        for provider in AgentProvider.allCases {
            try await start(provider, .composer)
            chat.toggle(id)
            stub.quit()
            let (manager, id, stub) = (self.manager!, self.id!, self.stub!)
            let pid = try XCTUnwrap(stub.pid)
            await waitUntil(timeout: .seconds(10), "ajan çıkmadı") { kill(pid, 0) != 0 }
            let isGone = await manager.isAgentInForeground(id, provider: provider)
            XCTAssertEqual(isGone, false)

            chat.composer(for: id).draft = "echo leaked-into-shell"
            await chat.send(id)

            try await Task.sleep(for: .milliseconds(300))
            XCTAssertEqual(stub.input, Data())
            XCTAssertFalse(screenText.contains("leaked-into-shell"), "\(provider): mesaj shell'e yazıldı")
            XCTAssertEqual(chat.composer(for: id).draft, "echo leaked-into-shell")
            XCTAssertNotNil(chat.composer(for: id).notice)
            try await tearDown()
        }
    }

    // MARK: - Çıktı

    /// Terminalin teslim ettiği bütün baytlar.
    private func collectOutput() -> OutputLog {
        let log = OutputLog()
        let stream = manager.subscribeOutput(id)
        Task { for await data in stream { log.data.append(data) } }
        return log
    }

    @MainActor
    private final class OutputLog {
        var data = Data()
        var text: String { String(decoding: data, as: UTF8.self) }
        var lineNumbers: [Int] {
            text.components(separatedBy: "\r\n").compactMap { line in
                line.hasPrefix("line ") && line.hasSuffix(".") ? Int(line.dropFirst(5).dropLast()) : nil
            }
        }
    }
}
