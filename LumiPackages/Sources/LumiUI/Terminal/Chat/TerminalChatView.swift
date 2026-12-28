import AppKit
import LumiKit
import LumiState
import SwiftUI
import UniformTypeIdentifiers

/// Kart içeriğinin üstüne binen chat görünümü (karar 154). Terminal view'ı
/// altta yerinde kalır ve PTY akmaya devam eder; düğmeyle dönüş anlıktır.
struct TerminalChatOverlay: View {
    let meta: TerminalMeta

    @Shell private var shell

    var body: some View {
        if shell.terminalChat.isOpen(meta.id) {
            TerminalChatView(meta: meta, store: shell.terminalChat)
                // Maximize'da aynı kart yuvası terminal değiştirir: görünüm kimliğiyle
                // yeniden kurulmazsa `@State`, takip görevleri ve ilk-değer
                // gözlemleri önceki terminalden kalırdı. Grid'de kart zaten
                // terminal başınadır.
                .id(meta.id)
        }
    }
}

/// Ajanın sohbeti (karar 192, 214): nötr koyu zemin, ortalı okuma sütunu, sağda
/// kullanıcı balonları, solda ajanın markdown'ı ve soluk iş satırları; altta aynı
/// sütunda composer — mesaj ajanın prompt'una PTY'den yazılır. Görünüm yalnız bir
/// örtüdür: açılıp kapanması terminale dokunmaz.
struct TerminalChatView: View {
    let meta: TerminalMeta
    let store: TerminalChatStore

    @Shell private var shell
    @State private var scrollToBottomRequest = 0
    /// Kart gerçekten ekranda mı (karar 207): örtülü pencerede ya da kaydırma
    /// alanının dışındaki kartta transkript yoklanmaz.
    @State private var isOnscreen = true
    /// Arka plan görev çipinden seçilen satır (liste ona kayar).
    @State private var revealRequest: TerminalChatRevealRequest?
    /// Transkript kaynağı hiçbir şey vermeden bitti; yeniden denenir.
    @State private var sourceEnded = false
    @State private var navigator = TerminalChatNavigator()

    private var session: TerminalChatStore.Session {
        store.session(for: meta.id) ?? TerminalChatStore.Session()
    }

    /// Takip edilen transkript; `/clear` yeni kimlik getirince görev yenilenir.
    /// Kart ekrandan çıkınca görev durur, dönünce kalınan yerden sürer.
    private struct FollowKey: Hashable {
        let transcript: TerminalChatTranscriptReference?
        let isOnscreen: Bool
    }

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                column
                if let thread = store.reader(for: meta.id).subagentPath.last {
                    TerminalChatSubagentView(meta: meta, store: store, thread: thread, isOnscreen: isOnscreen)
                        .id(thread.id)
                        .transition(.opacity)
                }
            }
            .animation(Theme.Motion.quickEase, value: store.reader(for: meta.id).subagentPath.isEmpty)
            .environment(\.chatCardHeight, geometry.size.height)
        }
        // Sohbetin neresine basılırsa basılsın kart seçilir (alt ajan görünümü
        // dahil). SwiftUI jesti yetmez: mesaj kutusu, seçilebilir metin, alanlar
        // ve tutamaçlar fareyi kendi AppKit görünümlerinde tüketir. Sensör en
        // üstte durur ve olaylara kördür; basışı `TerminalEventMonitor` okur.
        .overlay { TerminalChatPressSensor(terminalID: meta.id).accessibilityHidden(true) }
        // Ortam sohbeti okuyan bloğun DIŞINDA kurulur: `OpenURLAction` eşitlenemez,
        // içeride her yeni satırda bütün metinler yeniden çözülürdü.
        .chatAppearance(store.preferences)
        .environment(\.popoverMenuStyle, .chat)
        .environment(\.chatAgentName, meta.chatAgentName)
        .environment(\.openURL, OpenURLAction { url in
            shell.openChatLink(url, workingDirectory: meta.repoPath)
            return .handled
        })
    }

    private var column: some View {
        VStack(spacing: 0) {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: .bottomTrailing) {
                    let thread = store.composer(for: meta.id).sideThread
                    if thread.isOpen {
                        TerminalChatSideThreadView(meta: meta, store: store, thread: thread)
                            .padding(Theme.Spacing.lg)
                    }
                }
            TerminalChatDock(meta: meta, store: store, onSend: messageSent, onReveal: reveal)
        }
        // Yalnız listeye değil yan soru paneline ve alttaki kutulara da iner:
        // açılır parçalar (kod bloğunda satır kaydırma, görev listesi) durumlarını
        // bu kimlikle saklar, kimlik yokken hiç değişmezler.
        .environment(\.chatTerminalID, meta.id)
        .background(Theme.Chat.background)
        .overlay(alignment: .topTrailing) {
            if session.search.isOpen {
                TerminalChatSearchBar(terminalID: meta.id, search: session.search, store: store)
            }
        }
        .onDrop(of: [.fileURL], isTargeted: nil, perform: dropFiles)
        .onAppear(perform: reclaimKeyboardIfActive)
        .onOnscreenChange { isOnscreen = $0 }
        .background { newMarkerWatch }
        .onChange(of: TranscriptTail(session.rawEntries)) { store.transcriptChanged(meta.id) }
        .task(id: DecisionKey(isAwaiting: store.followsDecision(meta.id), isOnscreen: isOnscreen)) {
            await followDecision()
        }
        // Onay bekleyen tur sürüyordur: erken bitmiş sayılmasın.
        .onChange(of: meta.status == .working || shell.terminals.isAwaitingDecision(meta.id), initial: true) { _, isWorking in
            store.setWorking(isWorking, for: meta.id)
        }
        .task(id: meta.status) {
            // Durum hook'la değişir, alt satır az sonra çizilir.
            try? await Task.sleep(for: Self.screenSettle)
            store.refreshPermissionMode(meta.id)
        }
        .task(id: FollowKey(transcript: store.transcript(for: meta), isOnscreen: isOnscreen)) {
            await followTranscript()
        }
    }

    /// Transkriptin sonunun ucuz izi: yeni satır ya da büyüyen son satır.
    private struct TranscriptTail: Equatable {
        let count: Int
        let lastID: String?
        let size: Int

        init(_ entries: [TerminalChatEntry]) {
            count = entries.count
            lastID = entries.last?.id
            size = (entries.last?.text.utf8.count ?? 0) + (entries.last?.steps.count ?? 0)
        }
    }

    private struct DecisionKey: Hashable {
        let isAwaiting: Bool
        let isOnscreen: Bool
    }

    private static let screenSettle: Duration = .milliseconds(400)
    private static let followRetry: Duration = .seconds(2)

    /// Kaynak kendiliğinden biterse (dosya henüz yok) aralıklarla yeniden denenir.
    private func followTranscript() async {
        sourceEnded = false
        guard isOnscreen, let transcript = store.transcript(for: meta) else { return }
        while !Task.isCancelled {
            await store.follow(meta.id, transcript)
            guard !Task.isCancelled else { return }
            sourceEnded = true
            try? await Task.sleep(for: Self.followRetry)
        }
    }

    /// Karar beklenirken kart ekrandaki menüyle eşitlenir (karar 211): menü
    /// hook'tan sonra çizilir ve ardışık izinler sinyali değiştirmez.
    private func followDecision() async {
        repeat {
            store.refreshDecision(meta.id)
            guard isOnscreen, store.followsDecision(meta.id) else { return }
            try? await Task.sleep(for: Self.screenSettle)
        } while !Task.isCancelled
    }

    private var stage: TerminalChatStage {
        TerminalChatStage.resolve(
            supportsChat: meta.supportsChat,
            hasTranscript: meta.chatTranscript != nil,
            isLoaded: session.isLoaded,
            hasRows: !session.entries.isEmpty || !session.pending.isEmpty || session.isCompacting
                || (session.isLoaded && meta.status == .working),
            sourceEnded: sourceEnded
        )
    }

    @ViewBuilder
    private var content: some View {
        if stage == .conversation {
            TerminalChatMessageList(
                meta: meta,
                session: session,
                store: store,
                documents: store.documents(for: meta.id),
                scrollToBottomRequest: scrollToBottomRequest,
                revealRequest: revealRequest,
                navigator: navigator
            )
        } else {
            TerminalChatEmptyState(
                stage: stage, agentName: meta.chatAgentName, isFork: store.reader(for: meta.id).isFork
            )
        }
    }

    /// Okur var mı ve "NEW" çizgisi ne zaman kalkar; ikisi de listeyi çizdirmez.
    @ViewBuilder
    private var newMarkerWatch: some View {
        TerminalChatPresence(isOnscreen: isOnscreen) { isWatching, watcher in
            store.setWatching(isWatching, by: watcher, in: meta.id)
        }
        if store.newMarkerRow(meta.id) != nil {
            TerminalChatDraftWatch(composer: store.composer(for: meta.id)) { store.dismissNewMarker(meta.id) }
                .onAppear { AccessibilityNotification.Announcement("New messages arrived while you were away").post() }
        }
    }

    private func messageSent() {
        store.dismissNewMarker(meta.id)
        guard store.preferences.scrollsToLatestOnSend else { return }
        store.showLatest(meta.id)
        scrollToBottomRequest += 1
    }

    /// Görevin satırı sayfalanmış kısımdaysa önce açılır, sonra liste ona kayar.
    private func reveal(_ task: TerminalChatBackgroundTask) {
        store.reveal(entryID: task.entryID, in: meta.id)
        revealRequest = TerminalChatRevealRequest(entryID: task.entryID, serial: (revealRequest?.serial ?? 0) + 1)
    }

    // MARK: - Klavye

    /// Görünüm belirdiğinde klavye yalnız kart aktifse alınır (karar 195):
    /// arka planda doğan bir Claude terminalinin chat'i, yazılmakta olan
    /// terminalden odağı çalmaz.
    private func reclaimKeyboardIfActive() {
        guard shell.terminals.activeTerminalID == meta.id else { return }
        reclaimKeyboard()
    }

    /// Yazılan tuşlar görünmeyen terminale (ajanın prompt'una) düşmesin: odak
    /// composer'da, ajan yoksa pencerede. Karar beklenirken de composer istenir —
    /// kart katlıysa taslak yazılabilir, kart açıksa composer yoktur ve boştaki
    /// klavyeyi kart alır. Bir tur sonra: kart seçimi odağı aynı turda ister.
    /// Basışla seçilen kartın klavyesini `TerminalViewRegistry` verir (örtülü
    /// terminale istenen odak sohbete döner); burası yalnız görünümün belirişidir.
    private func reclaimKeyboard() {
        DispatchQueue.main.async {
            guard let window = NSApp.keyWindow, !(window.firstResponder is NSText) else { return }
            let availability = store.composerAvailability(meta.id)
            if !availability.acceptsInput { window.makeFirstResponder(nil) }
            if availability != .agentNotRunning { store.takeKeyboard(meta.id) }
        }
    }

    // MARK: - Sürükle-bırak

    /// Bırakılan dosyalar composer'a eklenir (yalnız yazılabilirken).
    private func dropFiles(_ providers: [NSItemProvider]) -> Bool {
        guard store.composerAvailability(meta.id).acceptsInput else { return false }
        let fileProviders = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !fileProviders.isEmpty else { return false }
        let id = meta.id
        for provider in fileProviders {
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                let path = url.path
                Task { @MainActor in store.addAttachments(paths: [path], to: id) }
            }
        }
        return true
    }
}

/// Listeyi bir satıra kaydırma isteği; aynı satır yeniden istenebilsin diye numaralı.
struct TerminalChatRevealRequest: Equatable {
    let entryID: String
    let serial: Int
}
