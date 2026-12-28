import AppKit
import LumiKit
@testable import LumiState
@testable import LumiUI
import LumiWire
import SwiftUI
import XCTest

/// Karar 214: sohbetin altındaki yüzeylerin gerçek pencerede yerleşimi — kart
/// sırası, dar kart, yüzen menüye tık. `LUMI_CHAT_SHOTS=<dizin>` verilirse her
/// durum PNG olarak da yazılır (görsel inceleme; dosyalar depoya girmez).
@MainActor
final class TerminalChatDockLayoutTests: XCTestCase {
    private var fixture: ShellContextFixture!
    private var meta: TerminalMeta!

    override func setUp() async throws {
        _ = NSApplication.shared
        fixture = await ShellContextFixture.make()
        meta = TerminalMeta(
            id: TerminalID(), name: "t", repoPath: "/repo", createdAt: Date(), claudeSessionID: "sid",
            launchedClaudeDirectly: true, provider: .claude
        )
        terminals.apply(.spawned(meta))
        terminals.onEvent = { [weak store] in store?.terminalChanged($0) }
        store.sessions[meta.id] = TerminalChatStore.Session()
        store.sessions[meta.id]?.isOpen = true
        store.sessions[meta.id]?.modelName = "Opus 5.6"
        store.sessions[meta.id]?.effort = .high
        store.sessions[meta.id]?.contextTokens = 122_000
        composer.contextWindow = 200_000
        composer.permissionMode = .manual
    }

    override func tearDown() async throws {
        fixture?.stop()
        fixture = nil
    }

    private var store: TerminalChatStore { fixture.context.terminalChat }
    private var terminals: TerminalListStore { fixture.context.terminals }
    private var composer: TerminalChatComposer { store.composer(for: meta.id) }
    private var revealed: [String] = []

    // MARK: - Düzenek

    private struct Host: View {
        let id: TerminalID
        let shell: ShellContext
        let height: CGFloat
        var onReveal: (TerminalChatBackgroundTask) -> Void = { _ in }

        var body: some View {
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                if let meta = shell.terminals.meta(for: id) {
                    TerminalChatDock(meta: meta, store: shell.terminalChat, onSend: {}, onReveal: onReveal)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.Chat.background)
            .environment(\.chatCardHeight, height)
            .environment(\.popoverMenuStyle, .chat)
            .environment(\.shell, shell)
        }
    }

    private func stage(width: CGFloat = 820, height: CGFloat = 640) -> NSWindow {
        let size = NSSize(width: width, height: height)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(
            rootView: Host(id: meta.id, shell: fixture.context, height: height, onReveal: { [unowned self] in revealed.append($0.id) }).frame(width: width, height: height)
        )
        window.orderFrontRegardless()
        addTeardownBlock { @MainActor in window.close() }
        settle()
        return window
    }

    private func settle(_ interval: TimeInterval = 0.25) {
        RunLoop.main.run(until: Date().addingTimeInterval(interval))
    }

    private func image(_ window: NSWindow) throws -> NSBitmapImageRep {
        let view = try XCTUnwrap(window.contentView)
        let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep
    }

    /// Üstten ilk boyalı satır: dock'un tepesi (nokta, üstten).
    private func dockTop(_ window: NSWindow) throws -> CGFloat {
        let rep = try image(window)
        let scale = CGFloat(rep.pixelsHigh) / window.contentLayoutRect.height
        let background = try XCTUnwrap(rep.colorAt(x: 2, y: 2)?.usingColorSpace(.sRGB))
        for y in 0..<rep.pixelsHigh {
            for x in stride(from: 0, to: rep.pixelsWide, by: 6) {
                guard let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                if abs(color.redComponent - background.redComponent) > 0.03 { return CGFloat(y) / scale }
            }
        }
        return window.contentLayoutRect.height
    }

    private func shoot(_ name: String, _ window: NSWindow) throws {
        guard let directory = ProcessInfo.processInfo.environment["LUMI_CHAT_SHOTS"] else { return }
        let data = try XCTUnwrap(image(window).representation(using: .png, properties: [:]))
        try data.write(to: URL(fileURLWithPath: directory).appendingPathComponent(name + ".png"))
    }

    private func enqueue(_ texts: [String]) async {
        terminals.apply(.statusChanged(meta.id, .working))
        for text in texts {
            composer.setDraft(text)
            await store.send(meta.id)
        }
    }

    // MARK: - Durumlar

    func testIdleComposerIsCompact() throws {
        let window = stage()
        try shoot("01-idle", window)
        let height = try window.contentLayoutRect.height - dockTop(window)
        XCTAssertEqual(height, 118, accuracy: 26, "kart ≈ 96pt + alt boşluk")
        composer.draft = "Refactor the parser so the decoder never blocks the main thread.\nKeep the public API."
        composer.permissionMode = .plan
        settle()
        try shoot("02-draft-plan", window)
        composer.draft = (1...40).map { "satır \($0)" }.joined(separator: "\n")
        settle()
        try shoot("03-long-draft", window)
        XCTAssertLessThan(try window.contentLayoutRect.height - dockTop(window), 640 * 0.62, "kartın yarısı kadar büyür, sonra kayar")
    }

    func testTheQueueSitsAboveTheComposer() async throws {
        let window = stage()
        await enqueue([
            "Also update the changelog", "Then run the whole test suite and fix whatever breaks along the way, one failure at a time",
            "/compact",
        ])
        settle()
        try shoot("04-queue", window)
        let queued = try dockTop(window)
        composer.setDraft("and one more")
        store.noteStopRequested(meta.id)
        settle()
        try shoot("05-queue-paused", window)
        store.beginEditingQueued(composer.queue.messages[1].id, in: meta.id)
        settle()
        try shoot("06-queue-editing", window)
        store.clearQueue(meta.id)
        settle()
        XCTAssertGreaterThan(try dockTop(window), queued + 80, "kartlar tepsiden yer alır")
    }

    /// Tutamak sürüklenince kart bırakıldığı aralığa girer; tıklanınca klavyeyi
    /// alır ve ok tuşları bir sıra taşır.
    func testTheGripReordersByDragAndByArrowKeys() async throws {
        await enqueue(["bir", "iki", "üç"])
        let window = stage()
        let cardLeft = max(Theme.Spacing.xl, (window.contentLayoutRect.width - Theme.Chat.columnWidth) / 2)
        let grip = try NSPoint(x: cardLeft + 28, y: window.contentLayoutRect.height - dockTop(window) - 32 - 16)
        mouse(.leftMouseDown, grip, in: window)
        for step in stride(from: CGFloat(4), through: 56, by: 4) {
            mouse(.leftMouseDragged, NSPoint(x: grip.x, y: grip.y - step), in: window)
        }
        settle()
        try shoot("20-queue-drag", window)
        mouse(.leftMouseUp, NSPoint(x: grip.x, y: grip.y - 56), in: window)
        settle()
        XCTAssertEqual(composer.queue.messages.map(\.text), ["iki", "bir", "üç"])

        click(grip, in: window)
        try press(String(UnicodeScalar(NSDownArrowFunctionKey)!), code: 125, in: window)
        XCTAssertEqual(composer.queue.messages.map(\.text), ["bir", "iki", "üç"])
    }

    func testBackgroundPillOpensItsListAndRevealsTheTask() throws {
        store.sessions[meta.id]?.backgroundTasks = [.init(id: "b", kind: .shell, title: "npm run dev", entryID: "f")]
        let window = stage()
        let pill = try window.contentLayoutRect.height - dockTop(window) - 12
        click(NSPoint(x: 410, y: pill), in: window)
        settle()
        try shoot("21-background-panel", window)
        // Komut satırı ayrıntısını yerinde açar; sohbete `Show in chat` götürür.
        click(NSPoint(x: 410, y: pill + 12 + 8 + 20), in: window)
        settle(0.5)
        try shoot("21-background-detail", window)
        XCTAssertEqual(revealed, [], "satıra tık yalnız ayrıntıyı açar")
        func regions(_ view: NSView) -> [NSView] {
            (view is ChatOutsidePressRegion.RegionView ? [view] : []) + view.subviews.flatMap(regions)
        }
        let panel = try XCTUnwrap(regions(try XCTUnwrap(window.contentView)).map { $0.convert($0.bounds, to: nil) }.max { $0.height < $1.height })
        click(NSPoint(
            x: panel.maxX - Theme.Chat.Dock.popoverPadding - Theme.Spacing.md - 30,
            y: panel.minY + Theme.Chat.Dock.popoverPadding + Theme.Spacing.md + Theme.Chat.Dock.chipHeight / 2
        ), in: window)
        settle()
        XCTAssertEqual(revealed, ["b"])
    }

    func testTasksLimitAndBackgroundPill() throws {
        store.sessions[meta.id]?.taskList = TerminalChatTaskList(items: [
            .init(id: "1", text: "Read the decoder", status: .completed),
            .init(id: "2", text: "Write the queue", activeText: "Writing the queue", status: .inProgress),
            .init(id: "3", text: "Run the tests", status: .pending),
        ])
        store.sessions[meta.id]?.backgroundTasks = [
            .init(id: "a", kind: .agent, title: "Explore the repo", entryID: "e"),
            .init(id: "b", kind: .shell, title: "npm run dev", entryID: "f"),
        ]
        store.sessions[meta.id]?.usageLimit = TerminalChatUsageLimit(name: "session", resetsAt: Date().addingTimeInterval(3_600))
        composer.notice = "The message wasn't sent — finish it in the terminal."
        store.sessions[meta.id]?.rawEntries = [TerminalChatEntry(id: "a1", author: .assistant, text: "Shall I also **rename** the module?", timestamp: nil)]
        store.reply(to: "a1", in: meta.id)
        let window = stage()
        try shoot("07-tasks-limit-notice-reply", window)
        XCTAssertLessThan(try dockTop(window), 460)
    }

    private func awaitDecision(_ decision: TerminalChatDecision?, menu: TerminalScreenMenu?) {
        terminals.apply(.statusChanged(meta.id, .working))
        terminals.apply(.awaitingDecisionChanged(meta.id, true))
        composer.decision = decision
        composer.decisionMenu = menu
    }

    func testApprovalCardReplacesTheComposerAndFolds() async throws {
        await enqueue(["Next: write the docs"])
        awaitDecision(
            TerminalChatDecision(id: "b", content: .approval(.init(
                toolName: "Bash", detail: "rm -rf build && make all\ncd Packages\nswift build -c release\nswift test\nopen ."
            ))),
            menu: TerminalScreenMenu(title: "Do you want to proceed?", options: [
                .init(number: 1, label: "Yes"),
                .init(number: 2, label: "Yes, and don't ask again for make commands in /Users/me/project"),
                .init(number: 3, label: "No"),
            ])
        )
        let window = stage()
        try shoot("08-approval", window)
        let open = try dockTop(window)
        composer.prompt.isCollapsed = true
        composer.setDraft("while that waits, look at the logs")
        settle()
        try shoot("09-approval-folded", window)
        XCTAssertGreaterThan(try dockTop(window), open)
    }

    func testPlanCard() throws {
        awaitDecision(
            TerminalChatDecision(id: "p", content: .approval(.init(
                toolName: "Plan", detail: "", plan: "## Plan\n\n1. Move the parser\n2. Add tests\n\n- keep `Decoder` public"
            ))),
            menu: TerminalScreenMenu(title: "Would you like to proceed?", options: [
                .init(number: 1, label: "Yes, and auto-accept edits"),
                .init(number: 2, label: "Yes, and manually approve edits"),
                .init(number: 3, label: "Tell Claude what to change"),
            ])
        )
        let window = stage()
        try shoot("10-plan", window)
        XCTAssertLessThan(try dockTop(window), 520)
    }

    func testQuestionCardStepsThroughItsQuestions() throws {
        let questions = [
            question("Which library should we use for the timeline?", ["SwiftUI (Recommended)", "AppKit", "Metal"]),
            question("Which platforms?", ["macOS", "iOS"], multiple: true),
        ]
        awaitDecision(TerminalChatDecision(id: "q", content: .questions(questions)), menu: nil)
        let window = stage()
        try shoot("11-question-step-1", window)
        composer.pickOption(0, question: 1, multiSelect: true)
        composer.typeAnswer("visionOS later", question: 1, multiSelect: true)
        composer.prompt.step = 1
        settle()
        try shoot("12-question-step-2", window)
        awaitDecision(TerminalChatDecision(id: "q1", content: .questions([questions[0]])), menu: nil)
        composer.pickOption(1, question: 0, multiSelect: false)
        settle()
        try shoot("13-question-single", window)
        XCTAssertLessThan(try dockTop(window), 520)
    }

    private func question(_ text: String, _ options: [String], multiple: Bool = false) -> ChatPromptQuestion {
        ChatPromptQuestion(
            id: text, question: text, header: nil, multiSelect: multiple, allowOther: true,
            options: options.enumerated().map {
                ChatPromptOption(id: "opt-\($0.offset)", label: $0.element, description: "What choosing \($0.element) means for the project")
            }
        )
    }

    /// Menü kartın DIŞINDA, üstünde yüzer: yine de tıklanabilir.
    func testSlashMenuFloatsAboveTheCardAndTakesClicks() async throws {
        store.sessions[meta.id]?.skills = [
            .init(name: "frontend-design", summary: "Guidance for distinctive visual design"),
            .init(name: "compare", summary: "Compare two branches"),
        ]
        let window = stage()
        composer.setDraft("/com")
        settle()
        try shoot("14-slash-menu", window)
        let menu = try XCTUnwrap(store.slashMenu(for: meta.id))
        XCTAssertEqual(menu.commands.map(\.name).prefix(1), ["compact"])
        XCTAssertEqual(menu.commands.last?.name, "compare", "skill'ler ikinci grupta")
        let top = try dockTop(window)
        // Son satır (`/compare`) kutunun hemen üstündedir.
        click(NSPoint(x: 200, y: window.contentLayoutRect.height - top - 70), in: window)
        for _ in 0..<40 where fixture.terminalService.writtenTexts.isEmpty { try await Task.sleep(for: .milliseconds(25)) }
        XCTAssertFalse(fixture.terminalService.writtenTexts.isEmpty, "tık komutu çalıştırdı")
    }

    func testNarrowCardKeepsSendAndModelReachable() async throws {
        await enqueue(["Bir"])
        let window = stage(width: 300, height: 260)
        try shoot("15-narrow", window)
        composer.permissionMode = .plan
        composer.setDraft("kısa")
        settle()
        try shoot("16-narrow-draft", window)
        XCTAssertGreaterThan(try dockTop(window), 60, "sohbete yer kalır")
        let tiny = stage(width: 240, height: 220)
        try shoot("17-tiny", tiny)
    }

    func testPopovers() throws {
        let state = try XCTUnwrap(store.modelState(for: meta.id))
        let model = TerminalChatModelPanel(
            state: state, pickedModelID: nil, pickedEffortID: nil, onPickModel: { _ in }, onPickEffort: { _ in }, onToggleFast: {}
        )
        let permissions = TerminalChatPermissionList(state: try XCTUnwrap(store.permissionState(for: meta.id)), onPick: { _ in })
            .frame(width: Theme.Chat.Dock.permissionWidth).background(Theme.Chat.popover)
        let context = TerminalChatContextCard(
            tokens: 122_000, window: 200_000, isIdle: true,
            commands: [.init(title: "Compact conversation", icon: "rectangle.compress.vertical", text: "/compact")], onCommand: { _ in }
        ).frame(width: Theme.Chat.Dock.contextCardWidth).background(Theme.Chat.popover)
        let view = HStack(alignment: .top, spacing: 16) { model; permissions; context }
            .padding(16).background(Color.gray).environment(\.shell, fixture.context)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 340), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: view)
        window.orderFrontRegardless()
        addTeardownBlock { @MainActor in window.close() }
        settle()
        try shoot("18-popovers", window)
        XCTAssertGreaterThan(window.contentView?.fittingSize.height ?? 0, 150)
    }

    // MARK: - Klavye

    private func press(_ characters: String, code: UInt16 = 0, flags: NSEvent.ModifierFlags = [], isRepeat: Bool = false, in window: NSWindow) throws {
        let event = try key(characters, code: code, flags: flags, isRepeat: isRepeat, in: window)
        if flags.contains(.command), window.performKeyEquivalent(with: event) { return }
        window.firstResponder?.keyDown(with: event)
    }

    private func key(_ characters: String, code: UInt16, flags: NSEvent.ModifierFlags = [], isRepeat: Bool = false, in window: NSWindow) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, characters: characters, charactersIgnoringModifiers: characters,
            isARepeat: isRepeat, keyCode: code
        ))
    }

    private var written: [String] { fixture.terminalService.writtenTexts.map(\.1) }

    private func showQuestion() {
        let decision = TerminalChatDecision(id: "q", content: .questions([question("Hangisi?", ["A", "B"])]))
        awaitDecision(decision, menu: nil)
        composer.pendingDecisions = [decision]
    }

    /// Kart composer'ın bıraktığı odağı alır; gösterilen rakam cevaplar.
    func testDigitsAnswerTheCardThatHasTheKeyboard() throws {
        showQuestion()
        let window = stage()
        XCTAssertTrue(window.firstResponder is TerminalChatPromptKeys.KeyView)
        try press("2", isRepeat: true, in: window)
        settle(0.4)
        XCTAssertEqual(written, [], "basılı tutulan tuş basmaz")
        try press("2", in: window)
        settle(0.5)
        XCTAssertEqual(written, ["2"])
    }

    func testDigitsAreIgnoredRightAfterTyping() throws {
        composer.type("sürüm 1")
        showQuestion()
        let window = stage()
        try press("2", in: window)
        settle(0.4)
        XCTAssertEqual(written, [])
        // Yazarken basılan ok imleç gezdirmedir: uykuyu kaldırmaz.
        try press(String(UnicodeScalar(NSDownArrowFunctionKey)!), in: window)
        try press("2", in: window)
        settle(0.4)
        XCTAssertEqual(written, [], "son yazı tuşundan 3 sn geçmeden ok tuşu kapıyı açmaz")
        // Karta tık kullanıcının karta döndüğünü söyler.
        (window.firstResponder as? TerminalChatPromptKeys.KeyView)?.onEngage?()
        try press("2", in: window)
        settle(0.5)
        XCTAssertEqual(written, ["2"])
    }

    func testEscapeFoldsTheCardWithoutTouchingTheTerminal() throws {
        showQuestion()
        let window = stage()
        try press("\u{1B}", in: window)
        settle()
        XCTAssertTrue(composer.prompt.isCollapsed)
        XCTAssertEqual(written, [])
        XCTAssertTrue(window.firstResponder is ComposerNSTextView, "yazmaya devam edilir")
    }

    func testTheCardDoesNotStealFocusFromAnotherField() throws {
        let window = stage()
        let field = NSTextView(frame: NSRect(x: 0, y: 0, width: 50, height: 20))
        window.contentView?.addSubview(field)
        window.makeFirstResponder(field)
        showQuestion()
        settle()
        XCTAssertIdentical(window.firstResponder, field)
    }

    /// Kart açıkken mesaj metnine tık: klavye salt okunur metinden sohbete
    /// devredilir (`TerminalViewRegistry`), composer yoktur — kart alır.
    func testKeyboardHandedToTheChatReachesTheOpenCard() throws {
        try XCTSkipIf(ProcessInfo.processInfo.environment["CI"] != nil, "ekransız CI runner'ında gerçek pencere odağı güvenilir değil")
        showQuestion()
        let window = stage()
        let text = NSTextView(frame: NSRect(x: 0, y: 0, width: 50, height: 20))
        text.isEditable = false
        window.contentView?.addSubview(text)
        XCTAssertTrue(window.makeFirstResponder(text))

        window.makeFirstResponder(nil)
        store.takeKeyboard(meta.id)
        settle()

        XCTAssertTrue(window.firstResponder is TerminalChatPromptKeys.KeyView, "rakamlar karta tıklanana dek çalışmıyor")
        try press("2", in: window)
        settle(0.5)
        XCTAssertEqual(written, ["2"])
    }

    func testReturnQueuesAndCommandReturnSteers() throws {
        terminals.apply(.statusChanged(meta.id, .working))
        let window = stage()
        XCTAssertTrue(window.firstResponder is ComposerNSTextView)
        composer.setDraft("sırada")
        settle()
        try press("\r", code: 36, flags: .shift, in: window)
        XCTAssertEqual(composer.draft, "sırada\n", "⇧↩ yeni satır")
        try press("\r", code: 36, in: window)
        settle()
        XCTAssertEqual(composer.queue.messages.map(\.text), ["sırada\n"])
        composer.setDraft("şimdi")
        settle()
        try press("\r", code: 36, flags: .command, in: window)
        settle(0.8)
        XCTAssertEqual(written, [PromptInjection.encodePaste("şimdi"), "\r"])
        // Boş kutuda ⌘↩ ilk kartı yollar.
        try press("\r", code: 36, flags: .command, in: window)
        settle(0.8)
        XCTAssertTrue(composer.queue.isEmpty)
        XCTAssertEqual(written.count, 4)
    }

    func testShiftArrowsStepTheEffort() throws {
        let window = stage()
        window.firstResponder?.doCommand(by: #selector(NSResponder.moveUpAndModifySelection(_:)))
        XCTAssertEqual(composer.pickedEffortID, "xhigh")
        XCTAssertEqual(store.shownEffortID(for: meta.id), "xhigh")
    }

    func testChatSettingsTab() throws {
        let view = ChatSettingsTab().padding(24).frame(width: 760).background(Theme.bgSurface).environment(\.shell, fixture.context)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 1180), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: view)
        window.orderFrontRegardless()
        addTeardownBlock { @MainActor in window.close() }
        settle()
        try shoot("19-settings", window)
        XCTAssertGreaterThan(window.contentView?.fittingSize.height ?? 0, 600)
    }

    private func click(_ point: NSPoint, in window: NSWindow) {
        mouse(.leftMouseDown, point, in: window)
        mouse(.leftMouseUp, point, in: window)
    }

    private func mouse(_ type: NSEvent.EventType, _ point: NSPoint, in window: NSWindow) {
        guard let event = NSEvent.mouseEvent(
            with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        ) else { return }
        window.sendEvent(event)
    }
}
