import Testing
import Foundation
@testable import LumiState
import LumiKit
import LumiTestSupport

// Remote route'unun seçim mantığı (docs/design/08, Faz 3).

@MainActor
struct RemoteControllerStoreTests {
    @Test func startedSessionBecomesTheSelection() async {
        let fake = FakeRemoteControllerService()
        let store = RemoteControllerStore(service: fake)
        await store.startSession(hubId: "build", checkoutPath: "/p", kind: .shell)
        #expect(store.selectedSession == RemoteSessionRef(hubId: "build", sessionId: "new-session"))
        #expect(store.page == .terminal)
    }

    /// Projects panelinden (oturum açık değilken) başarısız olan eylem de görünür: tek
    /// kanal toast, başlığı hub'ın adı.
    @Test func failedStartIsReportedAsAToastWithoutASelection() async {
        let fake = FakeRemoteControllerService(hubs: [RemoteHubInfo(id: "build", name: "Build Mac", isOnline: true)])
        fake.startError = RemoteControllerError.failed("unknown_repo")
        let toasts = ToastStore(autoDismissAfter: 60)
        let store = RemoteControllerStore(service: fake, toasts: toasts)

        let started = await store.startSession(hubId: "build", checkoutPath: "/p", kind: .shell)

        #expect(started == nil)
        #expect(store.lastError == "The hub refused: unknown_repo")
        #expect(store.selectedSession == nil)
        #expect(store.page == .thisMac)
        #expect(toasts.toasts.map(\.kind) == [.error])
        #expect(toasts.toasts.map(\.title) == ["Build Mac"])
        #expect(toasts.toasts.map(\.message) == ["The hub refused: unknown_repo"])

        await store.startSession(hubId: "build", checkoutPath: "/p", kind: .shell)
        #expect(toasts.toasts.count == 1, "ekrandaki toast'ın aynısı eklenmez")
    }

    /// Aynı (zaten seçili) terminale yeniden tıklamak da başka sayfadan ona döner.
    @Test func selectingAlwaysOpensTheTerminalPage() {
        let store = RemoteControllerStore(service: FakeRemoteControllerService())
        let ref = RemoteSessionRef(hubId: "build", sessionId: "s1")
        #expect(store.page == .thisMac)
        store.select(ref)
        #expect(store.page == .terminal)
        store.page = .thisMac
        #expect(store.selectedSession == ref, "sayfa değişimi seçimi düşürmez")
        store.select(ref)
        #expect(store.page == .terminal)
    }

    /// Akordeon yok: birine bağlanmak ya da ondan terminal seçmek ötekini etkilemez.
    @Test func hubsStayConnectedSideBySide() async {
        let fake = FakeRemoteControllerService()
        let store = RemoteControllerStore(service: fake)
        store.start()
        func snapshot(_ id: String) -> RemoteHubSnapshot {
            RemoteHubSnapshot(sessions: [RemoteSessionInfo(id: id, repoName: "lumi", status: "idle")])
        }
        fake.emitConnected("build", snapshot("b1"))
        fake.emitConnected("office", snapshot("o1"))
        await waitUntil { store.snapshots.count == 2 }

        store.select(RemoteSessionRef(hubId: "build", sessionId: "b1"))
        await store.connect(hubId: "office", password: nil, remember: true)
        #expect(store.selectedSession == RemoteSessionRef(hubId: "build", sessionId: "b1"))
        store.select(RemoteSessionRef(hubId: "office", sessionId: "o1"))
        #expect(store.linkState("build").isConnected && store.linkState("office").isConnected)
        #expect(store.snapshots["build"] == snapshot("b1"))
        #expect(store.snapshots["office"] == snapshot("o1"))

        store.disconnect(hubId: "build")
        #expect(store.selectedSession == RemoteSessionRef(hubId: "office", sessionId: "o1"))
        #expect(fake.disconnects == ["build"])
    }

    @Test func selectionClearsWhenTheTerminalDisappearsFromTheHub() async throws {
        let fake = FakeRemoteControllerService()
        let store = RemoteControllerStore(service: fake)
        store.start()
        store.select(RemoteSessionRef(hubId: "build", sessionId: "s1"))
        fake.emit(.linkChanged(hubId: "build", .connected))
        fake.emit(.snapshotChanged(hubId: "build", RemoteHubSnapshot(sessions: [
            RemoteSessionInfo(id: "s1", repoName: "lumi", status: "idle"),
        ])))
        await waitUntil { store.snapshots["build"] != nil }
        #expect(store.selectedSession != nil)
        fake.emit(.snapshotChanged(hubId: "build", RemoteHubSnapshot(sessions: [])))
        await waitUntil { store.selectedSession == nil }
        #expect(store.selectedSession == nil)
        #expect(store.page == .terminal, "sayfa boş durumla açık kalır")
    }

    /// ⌘T: seçili uzak terminalin checkout'unda yeni Claude; serbest terminalde/seçimsiz no-op.
    @Test func commandTOpensClaudeBesideTheSelectedTerminal() async throws {
        let fake = FakeRemoteControllerService()
        let store = RemoteControllerStore(service: fake)
        store.start()
        #expect(!store.startSessionBesideSelection())
        fake.emit(.linkChanged(hubId: "build", .connected))
        fake.emit(.snapshotChanged(hubId: "build", RemoteHubSnapshot(
            sessions: [RemoteSessionInfo(id: "s1", repoName: "lumi", status: "idle"),
                       RemoteSessionInfo(id: "loose", repoName: "", status: "idle")],
            projects: [RemoteProjectNode(path: "/p", name: "lumi", checkouts: [
                RemoteCheckoutNode(path: "/p/wt", title: "wt", kind: "worktree", agentIds: ["s1"]),
            ])])))
        await waitUntil { store.snapshots["build"] != nil }
        store.select(RemoteSessionRef(hubId: "build", sessionId: "loose"))
        #expect(!store.startSessionBesideSelection())
        store.select(RemoteSessionRef(hubId: "build", sessionId: "s1"))
        #expect(store.startSessionBesideSelection())
        await waitUntil { store.selectedSession?.sessionId == "new-session" }
        #expect(fake.starts.map(\.checkoutPath) == ["/p/wt"])
        #expect(fake.starts.first?.kind == .claude(model: nil))
        #expect(store.selectedSession == RemoteSessionRef(hubId: "build", sessionId: "new-session"))
    }

    /// Kullanıcı kararı 2026-11-09: Claude terminali chat'te açılır; diğerleri ham aynada.
    /// Başlıktan seçilen görünüm terminal başına kalır.
    @Test func claudeTerminalsOpenInChatOthersInTheMirror() async throws {
        let fake = FakeRemoteControllerService()
        let store = RemoteControllerStore(service: fake)
        store.start()
        fake.emit(.linkChanged(hubId: "build", .connected))
        fake.emit(.snapshotChanged(hubId: "build", RemoteHubSnapshot(sessions: [
            RemoteSessionInfo(id: "claude", repoName: "lumi", status: "idle", provider: .claude),
            RemoteSessionInfo(id: "shell", repoName: "lumi", status: "idle"),
        ])))
        await waitUntil { store.snapshots["build"] != nil }
        let claude = RemoteSessionRef(hubId: "build", sessionId: "claude")
        #expect(store.viewMode(claude) == .chat)
        #expect(store.viewMode(RemoteSessionRef(hubId: "build", sessionId: "shell")) == .terminal)
        store.setViewMode(.terminal, for: claude)
        #expect(store.viewMode(claude) == .terminal)
    }

    /// ⌘W Remote route'unda seçili HUB terminalini kapatır; seçim yoksa hiçbir şey yapmaz.
    @Test func closeSelectedSessionClosesTheHubTerminal() async throws {
        let fake = FakeRemoteControllerService()
        let store = RemoteControllerStore(service: fake)
        store.start()
        store.closeSelectedSession()
        fake.emit(.linkChanged(hubId: "build", .connected))
        fake.emit(.snapshotChanged(hubId: "build", RemoteHubSnapshot(sessions: [
            RemoteSessionInfo(id: "s1", repoName: "lumi", status: "idle"),
        ])))
        await waitUntil { store.snapshots["build"] != nil }
        #expect(fake.closes.isEmpty)
        store.select(RemoteSessionRef(hubId: "build", sessionId: "s1"))
        store.closeSelectedSession()
        await waitUntil { !fake.closes.isEmpty && store.selectedSession == nil }
        #expect(fake.closes.map(\.sessionId) == ["s1"])
        #expect(store.selectedSession == nil)
    }

    /// Taslak oturumda durur: başka terminale geçip dönünce (görünüm yeniden kurulur) kalır.
    @Test func composerDraftSurvivesSwitchingTerminals() {
        let store = RemoteControllerStore(service: FakeRemoteControllerService())
        store.chatSession(chatRef).composerDraft = "half-written"
        _ = store.chatSession(RemoteSessionRef(hubId: "build", sessionId: "other"))
        #expect(store.chatSession(chatRef).composerDraft == "half-written")
    }

    @Test func rejectionReasonsReadAsSentences() {
        #expect(RemoteControllerStore.describeRejection("wrong_password") == "Wrong password.")
        #expect(RemoteControllerStore.describeRejection("weird").contains("weird"))
    }
}

/// Koşul sağlanana dek bekler (üst sınır 5 sn). Store olayları `AsyncStream`
/// üzerinden işlediği için sabit bekleme yavaş CI runner'ında yetişmiyordu.
@MainActor
private func waitUntil(_ condition: () -> Bool) async {
    let deadline = ContinuousClock.now + .seconds(5)
    while !condition(), ContinuousClock.now < deadline {
        try? await Task.sleep(for: .milliseconds(10))
    }
}

// MARK: - Claude chat görünümü (karar 143 ek)

private let chatRef = RemoteSessionRef(hubId: "build", sessionId: "s1")

private func message(_ id: String, _ role: ChatRole, _ text: String) -> ChatMessage {
    ChatMessage(id: id, role: role, blocks: [.text(text, presentation: nil)], timestampMs: nil, turnId: nil)
}

private func approval(_ itemId: String, state: ChatPromptState = .pending) -> ChatPrompt {
    ChatPrompt(itemId: itemId, revision: 1, kind: .approval, title: "Bash(make)", detail: nil,
               options: [ChatPromptOption(id: "yes", label: "Yes", description: nil)],
               state: state, selectedOptionId: nil)
}

@MainActor
struct RemoteChatSessionTests {
    @Test func snapshotAnchorsAppendsAndUnanchoredAppendsAreDropped() async throws {
        let fake = FakeRemoteControllerService()
        let chat = RemoteChatSession(ref: chatRef, service: fake)
        chat.start()
        #expect(chat.isSyncing)
        chat.apply(.append([message("x", .assistant, "çapasız")], afterId: nil))
        #expect(chat.messages.isEmpty)

        chat.apply(.snapshot([message("u1", .user, "build et"), message("a1", .assistant, "Başlıyorum")], hasEarlier: true))
        #expect(!chat.isSyncing)
        #expect(chat.hasEarlier)
        chat.apply(.append([message("a1", .assistant, "Başlıyorum…"), message("a2", .assistant, "Bitti")], afterId: nil))
        #expect(chat.messages.map(\.id) == ["u1", "a1", "a2"])
        #expect(chat.messages[1] == message("a1", .assistant, "Başlıyorum…"))
    }

    @Test func sentMessageShowsUntilTheTranscriptEchoesIt() {
        let fake = FakeRemoteControllerService()
        let chat = RemoteChatSession(ref: chatRef, service: fake)
        chat.start()
        chat.apply(.snapshot([message("a0", .assistant, "Merhaba")], hasEarlier: false))
        chat.send("  testleri koş \n")
        #expect(fake.chatSent == ["testleri koş"])
        #expect(chat.turns.map(\.message.role) == [.assistant, .user])

        chat.apply(.append([message("u1", .user, "testleri koş")], afterId: nil))
        #expect(chat.turns.map(\.id) == ["a0", "u1"], "iyimser kopya transcript'e düşünce kalkar")
    }

    @Test func reopeningAsksOnlyForWhatIsMissing() {
        let fake = FakeRemoteControllerService()
        let chat = RemoteChatSession(ref: chatRef, service: fake)
        chat.start()
        chat.apply(.snapshot([message("m1", .user, "a"), message("m2", .assistant, "b")], hasEarlier: false))
        chat.stop()
        chat.start()
        #expect(fake.chatSubscriptions == [nil, "m2"])
        chat.apply(.append([message("m3", .assistant, "c")], afterId: "m2"))
        #expect(chat.messages.map(\.id) == ["m1", "m2", "m3"])
        #expect(!chat.isSyncing)
        // Başka imleçli cevap (listede olmayan çapa) yok sayılır.
        chat.apply(.append([message("zz", .assistant, "?")], afterId: "yok"))
        #expect(chat.messages.map(\.id) == ["m1", "m2", "m3"])
    }

    @Test func promptsComeAndGoWithTheHubsBroadcast() {
        let fake = FakeRemoteControllerService()
        let chat = RemoteChatSession(ref: chatRef, service: fake)
        chat.apply(.prompt(approval("p1")))
        #expect(chat.activePrompt?.itemId == "p1")
        chat.respond(to: approval("p1"), with: .option("yes"))
        #expect(fake.answers.first?.answer == .option("yes"))
        #expect(chat.activePrompt != nil, "kart iyimser kapanmaz")
        chat.apply(.prompt(approval("p1", state: .resolved)))
        #expect(chat.activePrompt == nil)
    }

    @Test func stopSendsEscOnceAndClearsWhenTheTurnEnds() {
        let fake = FakeRemoteControllerService()
        let chat = RemoteChatSession(ref: chatRef, service: fake)
        chat.interrupt()
        #expect(fake.inputs.isEmpty, "boştaki Claude'a Esc gitmez")
        chat.apply(.status(ChatTurnStatus(working: true, startedAtMs: 100, tool: "Bash")))
        chat.interrupt()
        chat.interrupt()
        #expect(fake.inputs == [Data([0x1B])])
        #expect(chat.isStopping)
        chat.apply(.status(.idle))
        #expect(!chat.isStopping)
    }

    @Test func storeKeepsOneChatPerTerminalAndDropsItWhenTheTerminalCloses() async throws {
        let fake = FakeRemoteControllerService()
        let store = RemoteControllerStore(service: fake)
        store.start()
        #expect(store.chatSession(chatRef) === store.chatSession(chatRef))
        let first = store.chatSession(chatRef)
        fake.emit(.linkChanged(hubId: "build", .connected))
        fake.emit(.snapshotChanged(hubId: "build", RemoteHubSnapshot(sessions: [])))
        await waitUntil { store.snapshots["build"] != nil }
        #expect(store.chatSession(chatRef) !== first)
    }
}
