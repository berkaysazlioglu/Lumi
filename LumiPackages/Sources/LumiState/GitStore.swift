import Foundation
import LumiKit
import Observation

/// Sağ sidebar'ın git veri cache'leri + commit akışı.
/// Tüm tazeleme fileTreeChanged event'i (container köprüsü) veya UI etkileşimiyle.
///
/// Yarış kuralı: aynı repo için okumalar birden çok kapıdan aynı anda başlar
/// (hedef checkout değişimi, dosya izleyicisi, ↻, commit sonrası). Her okuma
/// türünün yanıtı yalnız EN SON başlayan istekse yazılır
/// (`LatestRequestTokens`); `evict` uçuştaki yanıtları geçersiz kılar, böylece
/// kapanan tab'ın cache'i geç dönen yanıtla yeniden doğmaz.
@Observable
@MainActor
public final class GitStore {
    /// History graph'ının commit tavanı (karar 40): tek log, sabit pencere.
    public static let historyLimit = 200
    /// PR açılamayan branch'ler — bu branch'lerdeyken "Create PR" görünmez.
    static let defaultBranchNames: Set<String> = ["main", "master"]
    /// Detached HEAD başlığında gösterilen kısa hash uzunluğu.
    static let shortHashLength = 7

    public private(set) var branches: [String: [GitBranch]] = [:]
    /// Karar 40: `HEAD`ten geriye tek topolojik log — graph'ın kaynağı.
    public private(set) var history: [String: [GitCommit]] = [:]
    /// History'nin HEAD commit'i (bağlamdan; yoksa `HEAD -> …` dekorasyonundan).
    public private(set) var headHash: [String: String] = [:]
    /// Upstream karşılaştırma bağlamı — Incoming/Outgoing satırları ve
    /// upstream rengi. Upstream'siz / detached repo'da da bağlam vardır.
    public private(set) var historyContexts: [String: GitHistoryContext] = [:]
    /// Graph satırları — `loadHistory` sonunda BİR kez hesaplanır. View body'si
    /// hover/açılım state'inde her değişimde yeniden koşar; graph'ı (200 commit ×
    /// lane + sınır satırları) orada kurmak her fare geçişinde yeniden hesaptı.
    public private(set) var historyGraphRows: [String: [CommitGraphRow]] = [:]
    /// Tavanın ötesinde commit kaldı mı (log `historyLimit + 1` ister).
    public private(set) var historyHasMore: [String: Bool] = [:]
    /// Satır içi açılan commit'lerin dosya listesi (repo → sha → liste). Commit
    /// içeriği değişmez; cache yalnız `evict` ile boşalır.
    public private(set) var commitFiles: [String: [String: Loadable<[CommitFile]>]] = [:]
    /// `origin` remote URL'i (ham); GitHub eylemlerinin kapısı.
    public private(set) var remoteURLs: [String: String] = [:]
    /// GitHub CLI PATH'te mi? Süreç ömrü boyunca bir kez ölçülür.
    public private(set) var isGitHubCLIAvailable = false
    @ObservationIgnored private var didProbeGitHubCLI = false
    /// Remote adresi sorulmuş repo'lar (karar 84). Remote YAPILANDIRMADIR,
    /// çalışma durumu değil: dal/durum/geçmiş her dosya yazımında değişir, remote
    /// adresi değişmez. Dosya izleyicisi tik'i (`rescanRemote: false`) bu yüzden
    /// yeniden sormaz; `evict` işareti düşürür, manuel yenileme zorlar.
    @ObservationIgnored private var probedRemoteRepos: Set<String> = []
    public private(set) var changes: [String: [GitFileChange]] = [:]
    /// Karar 41: başlıktaki upstream / ahead-behind / satır istatistiği.
    public private(set) var branchSummaries: [String: GitBranchSummary] = [:]
    public private(set) var explorerStatuses: [String: [String: FileChangeStatus]] = [:]
    public private(set) var selectedFiles = KeyedToggleSet<String, String>()
    /// Commit mesajı taslakları (refactor 5.4 kapsülleme borcu kapandı):
    /// yazım YALNIZ `setCommitMessage(_:for:)` intent'inden geçer; view
    /// `commitMessage(for:)` ile okur.
    public private(set) var commitMessages: [String: String] = [:]
    public private(set) var isCommitting = false

    /// Kullanıcı bu repo'da seçimi en az bir kez elle değiştirdi mi? Değiştirdiyse
    /// tazeleme seçimi EZMEZ (bkz. `loadChanges`).
    @ObservationIgnored private var reposWithUserSelection: Set<String> = []

    /// Okuma türü başına "son istek kazanır" jetonları (bkz. tip notu).
    @ObservationIgnored private var branchTokens = LatestRequestTokens<String>()
    @ObservationIgnored private var changeTokens = LatestRequestTokens<String>()
    @ObservationIgnored private var historyTokens = LatestRequestTokens<String>()
    @ObservationIgnored private var remoteTokens = LatestRequestTokens<String>()
    /// `evict` sayacı: çok adımlı yükleme (`loadAll`, history + remote) tab
    /// kapandıktan sonra kalan adımlarını koşup cache'i yeniden doğurmasın.
    @ObservationIgnored private var evictions = EvictionEpochs<String>()

    /// ISP (refactor 3.8): store yalnız sessiz-liste okumaları + commit yazımı
    /// yüzeyine bağlıdır; içerik/diff okumaları `FileViewerStore`'un işidir.
    @ObservationIgnored private let git: any GitReading & GitWriting
    @ObservationIgnored private let toasts: ToastStore

    public init(git: any GitReading & GitWriting, toasts: ToastStore) {
        self.git = git
        self.toasts = toasts
    }

    // MARK: - Yükleme

    /// Panelin bütün git verisi: dal listesi, çalışma ağacı durumu, graph.
    ///
    /// Dal başına `git log` (`GitReading.commits`) artık KOŞMAZ: tüketicisi
    /// olan Commits görünümü karar 39'da kalktı, History tek log'dan beslenir
    /// (karar 40). Her dosya izleyicisi tik'inde dal sayısı kadar süreç
    /// açılıyor, sonucu hiçbir yüzey okumuyordu.
    ///
    /// `rescanRemote: false` yalnız dosya izleyicisi tik'i içindir (bkz.
    /// `loadRemoteURL`); diğer her çağrı remote'u taze sorar.
    public func loadAll(_ repoPath: String, rescanRemote: Bool = true) async {
        let epoch = evictions.current(repoPath)
        await loadBranches(repoPath)
        guard evictions.current(repoPath) == epoch else { return }
        await loadChanges(repoPath)
        guard evictions.current(repoPath) == epoch else { return }
        await loadHistory(repoPath, rescanRemote: rescanRemote)
    }

    private func loadBranches(_ repoPath: String) async {
        let token = branchTokens.begin(repoPath)
        let list = await git.branches(repoPath: repoPath)
        guard branchTokens.isCurrent(repoPath, token) else { return }
        assign(\.branches, list, for: repoPath)
    }

    /// Yalnız GERÇEK değişimi yazar (karar 199). `@Observable` eşit değer
    /// atanınca da gözlemcileri uyandırır; dosya izleyicisi tik'lerinin çoğu
    /// git verisini değiştirmediği hâlde dalı okuyan top bar ve Projects
    /// satırları her tik'te baştan kuruluyordu. `nil` anahtarı siler.
    private func assign<Value: Equatable>(
        _ keyPath: ReferenceWritableKeyPath<GitStore, [String: Value]>,
        _ value: Value?,
        for repoPath: String
    ) {
        guard self[keyPath: keyPath][repoPath] != value else { return }
        self[keyPath: keyPath][repoPath] = value
    }

    /// Graph history + remote bağlamı. `gh` yoklaması yalnız İLK çağrıda
    /// koşar: PATH taraması repo'dan bağımsızdır ve her tazelemede bir
    /// `which gh` süreci açmak gereksiz.
    public func loadHistory(_ repoPath: String, rescanRemote: Bool = true) async {
        let epoch = evictions.current(repoPath)
        let token = historyTokens.begin(repoPath)
        let git = self.git
        async let fetched = git.history(repoPath: repoPath, limit: Self.historyLimit + 1)
        async let fetchedContext = git.historyContext(repoPath: repoPath)
        let (commits, context) = await (fetched, fetchedContext)
        guard evictions.current(repoPath) == epoch else { return }
        if historyTokens.isCurrent(repoPath, token) {
            applyHistory(repoPath, commits: commits, context: context)
        }

        await loadRemoteURL(repoPath, rescan: rescanRemote)

        if !didProbeGitHubCLI {
            didProbeGitHubCLI = true
            isGitHubCLIAvailable = await git.isGitHubCLIAvailable()
        }
    }

    private func applyHistory(_ repoPath: String, commits: [GitCommit], context: GitHistoryContext?) {
        let window = Array(commits.prefix(Self.historyLimit))
        let head = context?.headHash
            ?? commits.first { commit in commit.references.contains { $0.isCurrent || $0.kind == .head } }?.hash
            ?? commits.first?.hash
        // Tazelemelerin çoğu geçmişi değiştirmez: aynı değerleri yeniden
        // yazmak gözlemcileri boşuna uyandırırdı (`assign`).
        assign(\.history, window, for: repoPath)
        assign(\.historyHasMore, commits.count > Self.historyLimit, for: repoPath)
        assign(\.historyContexts, context, for: repoPath)
        assign(\.headHash, head, for: repoPath)
        assign(\.historyGraphRows, Self.graphRows(window, headHash: head, context: context), for: repoPath)
    }

    /// `origin` adresi — repo başına BİR kez sorulur (karar 84).
    ///
    /// `rescan` işareti sıfırlar: manuel yenileme, uyandırma ve commit sonrası
    /// taze sorar, böylece terminalden eklenen bir remote yakalanır. Olumsuz
    /// cevap da saklanır (remote'suz depoda tekrar tekrar sorulmaz).
    private func loadRemoteURL(_ repoPath: String, rescan: Bool) async {
        if !rescan, probedRemoteRepos.contains(repoPath) { return }
        probedRemoteRepos.insert(repoPath)
        let token = remoteTokens.begin(repoPath)
        let remote = await git.remoteURL(repoPath: repoPath)
        guard remoteTokens.isCurrent(repoPath, token) else { return }
        assign(\.remoteURLs, remote, for: repoPath)
    }

    /// Graph satırları: lane'ler + upstream renkleri + sentetik sınır satırları
    /// (`loadHistory`'nin cache'i; okumak hesap yapmaz).
    public func historyRows(_ repoPath: String) -> [CommitGraphRow] {
        historyGraphRows[repoPath] ?? []
    }

    /// History en az bir kez yüklendi mi — "No commits" ile "yükleniyor"u ayırır.
    public func isHistoryLoaded(_ repoPath: String) -> Bool {
        history[repoPath] != nil
    }

    /// Çalışma ağacı durumu en az bir kez okundu mu — "working tree clean" ile
    /// "yükleniyor"u ayırır.
    public func isChangesLoaded(_ repoPath: String) -> Bool {
        changes[repoPath] != nil
    }

    private static func graphRows(
        _ commits: [GitCommit],
        headHash: String?,
        context: GitHistoryContext?
    ) -> [CommitGraphRow] {
        let rows = CommitGraph.build(commits, headHash: headHash, upstream: context?.upstream?.name)
        return CommitGraph.addBoundaryRows(rows, context: context)
    }

    /// Satır içi açılımın dosya listesi — sha başına bir kez okunur; yükleme
    /// sürerken ya da bittikten sonra gelen çağrılar yeni süreç açmaz.
    public func loadCommitFiles(_ repoPath: String, sha: String) async {
        guard commitFiles[repoPath]?[sha] == nil else { return }
        commitFiles[repoPath, default: [:]][sha] = .loading
        let files = await git.commitFiles(repoPath: repoPath, sha: sha)
        // Yükleme sürerken tab kapandıysa (evict) cache yeniden doğmaz.
        guard commitFiles[repoPath]?[sha] != nil else { return }
        commitFiles[repoPath, default: [:]][sha] = .loaded(files)
    }

    // MARK: - Başlık (karar 41)

    /// Başlığın dal satırı. Detached HEAD'de `git branch --list` güncel dal
    /// döndürmez; eskiden bu durum ilk commit'i olmayan repo gibi "No commits
    /// yet" diye görünüyordu.
    public func headState(_ repoPath: String) -> GitHeadState {
        guard let list = branches[repoPath] else { return .loading }
        if let current = list.first(where: { $0.isCurrent }) { return .branch(current.name) }
        if let hash = headHash[repoPath] { return .detached(shortHash: String(hash.prefix(Self.shortHashLength))) }
        return isHistoryLoaded(repoPath) ? .unborn : .loading
    }

    // MARK: - GitHub türevleri (karar 40)

    /// Commit'in GitHub web adresi — remote GitHub değilse nil (eylem gizlenir).
    public func commitURL(_ repoPath: String, sha: String) -> URL? {
        guard let remote = remoteURLs[repoPath] else { return nil }
        return GitRemote.commitURL(from: remote, sha: sha)
    }

    public func isGitHubRepo(_ repoPath: String) -> Bool {
        remoteURLs[repoPath].map(GitRemote.isGitHub) ?? false
    }

    /// "Create PR" kapısı: GitHub remote + `gh` kurulu + default branch DIŞINDA
    /// bir branch checkout edilmiş olmalı.
    public func pullRequestBranch(_ repoPath: String) -> String? {
        guard isGitHubRepo(repoPath) else { return nil }
        guard let current = branches[repoPath]?.first(where: { $0.isCurrent }) else { return nil }
        guard !Self.defaultBranchNames.contains(current.name) else { return nil }
        return current.name
    }

    /// Tazeleme kuralı (Faz 5 bug fix'i): kullanıcı bu repo'da seçime hiç
    /// DOKUNMADIYSA select-all default'u sürer. Bir kez toggle ettiyse seçim
    /// KORUNUR — yalnız artık var olmayan dosyalar düşer, yeni görünen dosyalar
    /// kendiliğinden SEÇİLMEZ. Önceki davranışta her FSEvents tazelemesi
    /// deselect'i geri alıyordu ve commit ekranında istenmeyen dosya stage
    /// edilme riski doğuyordu.
    public func loadChanges(_ repoPath: String) async {
        let token = changeTokens.begin(repoPath)
        let status = await git.status(repoPath: repoPath)
        let summary = await git.branchSummary(repoPath: repoPath)
        guard changeTokens.isCurrent(repoPath, token) else { return }
        // Okunamayan durum "temiz ağaç" DEĞİLDİR (karar 202): eldeki liste ve
        // kullanıcının seçimi korunur — geçici bir git hatası seçimi kalıcı
        // olarak boşaltıyordu. Hiç yüklenmemişse boş liste "yüklendi" sayılır
        // (panel süresiz "yükleniyor"da kalmasın).
        guard let list = status ?? (changes[repoPath] == nil ? [] : nil) else { return }
        assign(\.changes, list, for: repoPath)
        assign(\.explorerStatuses, ExplorerGitDecoration.statuses(list), for: repoPath)
        assign(\.branchSummaries, summary, for: repoPath)
        let present = Set(list.map(\.path))
        let selection = reposWithUserSelection.contains(repoPath)
            ? (selectedFiles[repoPath] ?? []).intersection(present)
            : present
        if selectedFiles[repoPath] != selection { selectedFiles.replace(selection, in: repoPath) }
    }

    /// fileTreeChanged köprüsü — git panellerinin canlılığı.
    /// `rescanRemote: false` = otomatik tik (karar 84).
    public func refresh(_ repoPath: String, rescanRemote: Bool = true) async {
        await loadAll(repoPath, rescanRemote: rescanRemote)
    }

    // MARK: - Seçim

    public func toggleFile(_ repoPath: String, path: String) {
        reposWithUserSelection.insert(repoPath)
        selectedFiles.toggle(path, in: repoPath)
    }

    public func toggleSelectAll(_ repoPath: String) {
        reposWithUserSelection.insert(repoPath)
        let all = Set((changes[repoPath] ?? []).map(\.path))
        let current = selectedFiles[repoPath] ?? []
        selectedFiles.replace(current.count == all.count ? [] : all, in: repoPath)
    }

    public func isSelected(_ repoPath: String, path: String) -> Bool {
        selectedFiles.contains(path, in: repoPath)
    }

    // MARK: - Cache eviction (refactor 5.5)

    /// Sağ panel hedefi açık tab'ı olmayan bir checkout'tan ayrılınca okunan
    /// git verisi bırakılır; kullanıcının yazdığı commit mesajı ve dosya seçimi
    /// kalır (başka terminale tıklamak taslağı silmemeli). Uçuştaki okumalar
    /// ve çok adımlı yüklemenin kalan adımları geçersizleşir.
    public func release(_ repoPath: String) {
        evictions.advance(repoPath)
        branchTokens.invalidate(repoPath)
        changeTokens.invalidate(repoPath)
        historyTokens.invalidate(repoPath)
        remoteTokens.invalidate(repoPath)
        branches.removeValue(forKey: repoPath)
        history.removeValue(forKey: repoPath)
        headHash.removeValue(forKey: repoPath)
        historyContexts.removeValue(forKey: repoPath)
        historyHasMore.removeValue(forKey: repoPath)
        historyGraphRows.removeValue(forKey: repoPath)
        commitFiles.removeValue(forKey: repoPath)
        remoteURLs.removeValue(forKey: repoPath)
        probedRemoteRepos.remove(repoPath)
        changes.removeValue(forKey: repoPath)
        branchSummaries.removeValue(forKey: repoPath)
        explorerStatuses.removeValue(forKey: repoPath)
    }

    /// Tab kapanınca repo'ya ait TÜM bellek cache'leri boşaltılır — aksi halde
    /// açılıp kapanan her repo commit/branch/diff verisini kalıcı olarak
    /// bellekte bırakıyordu. Uçuştaki okumalar da geçersizleşir; taslaklar da gider.
    public func evict(_ repoPath: String) {
        release(repoPath)
        commitMessages.removeValue(forKey: repoPath)
        selectedFiles.evict(repoPath)
        reposWithUserSelection.remove(repoPath)
    }

    // MARK: - Commit

    /// Commit butonunun kapısı (refactor 6.7): eskiden `GitChangesPanelItem`
    /// içinde view kuralıydı. En az bir dosya seçili, mesaj boşluk-dışı dolu ve
    /// uçuşta commit yok. `commit(_:)` aynı üç koşulu guard'lar — buton görünürde
    /// kapalıyken bile (Enter tuşu) sözleşme bozulmaz.
    public func canCommit(_ repoPath: String) -> Bool {
        guard !isCommitting else { return false }
        guard !(selectedFiles[repoPath] ?? []).isEmpty else { return false }
        return !commitMessage(for: repoPath)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .isEmpty
    }

    // MARK: - Commit mesajı üretimi (karar 47)

    /// Seçili dosyalar + HEAD'e göre diff metni. Seçim boşsa diff okunmaz.
    public func commitMessageRequest(_ repoPath: String) async -> CommitMessageRequest {
        let selected = selectedFiles[repoPath] ?? []
        let changes = (changes[repoPath] ?? [])
            .filter { selected.contains($0.path) }
            .map { CommitMessageRequest.Change(path: $0.path, status: $0.status) }
        guard !changes.isEmpty else { return CommitMessageRequest(vcsName: "Git", changes: []) }
        let diff = await git.workingTreeDiffText(repoPath: repoPath, files: changes.map(\.path))
        return CommitMessageRequest(vcsName: "Git", changes: changes, diff: diff)
    }

    // MARK: - Commit mesajı (kapsülleme, refactor 5.4)

    public func commitMessage(for repoPath: String) -> String {
        commitMessages[repoPath] ?? ""
    }

    public func setCommitMessage(_ message: String, for repoPath: String) {
        commitMessages[repoPath] = message
    }

    public func commit(_ repoPath: String) async {
        guard canCommit(repoPath) else { return }
        let files = Array(selectedFiles[repoPath] ?? []).sorted()
        let message = commitMessage(for: repoPath).trimmingCharacters(in: .whitespacesAndNewlines)

        isCommitting = true
        defer { isCommitting = false }

        let succeeded = await toasts.reporting {
            try await self.git.commit(repoPath: repoPath, message: message, files: files)
        }
        if succeeded {
            setCommitMessage("", for: repoPath)
            await loadAll(repoPath)
        }
    }
}

/// Source Control başlığındaki dal satırının durumu.
public enum GitHeadState: Equatable, Sendable {
    /// Dal listesi / history henüz okunmadı.
    case loading
    case branch(String)
    /// HEAD bir dala bağlı değil (`git checkout <sha>`, rebase ortası).
    case detached(shortHash: String)
    /// İlk commit'i olmayan repo.
    case unborn
}
