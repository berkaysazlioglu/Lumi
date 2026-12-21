import Foundation
import LumiKit

/// Git CLI + porcelain parse servisi (design/02 §4).
/// CLI yaklaşımı bilinçli: kullanıcının git config/hook/credential dünyasıyla
/// otomatik uyumlu (Electron notu 3). Worktree/checkout/pull/push/stash
/// kapsam DIŞI (YAGNI).
///
/// Refactor 3.10: bu tip artık yalnız ORKESTRASYON yapar — komut koşumu
/// `GitCommandRunner`, parse `GitPorcelainParser`, path doğrulaması
/// `RepoPathGuard` içindedir.
public struct GitService: GitServicing {
    static let gitExecutable = GitCommandRunner.gitExecutable
    static let commandTimeout = GitCommandRunner.commandTimeout

    /// `git commit` hook koşturur (pre-commit, GPG imzası): liste okumalarının
    /// 20 sn'lik süresi commit'i ortasında öldürüp "timeout" diyordu (karar 202).
    static let commitTimeout: TimeInterval = 120
    /// Parser'a giden diff'ler kullanıcı config'inden bağımsız olmalı:
    /// `diff.external` (difftastic) ya da `color.ui=always` hunk üretmez.
    static let diffOptions = ["--no-ext-diff", "--no-color"]
    /// Commit mesajı girdisinin tavanı — prompt zaten ~40 bin karakter tutar;
    /// binlerce untracked dosyanın her biri için süreç açılmaz.
    static let maxDiffTextCharacters = 200_000

    private let commands: GitCommandRunner
    private let guardian: RepoPathGuard
    private let prefixes = GitPathPrefixCache()
    /// `gh` (GitHub CLI) varlığı için — git'in kendisi `GitCommandRunner`dan
    /// geçer, komşu CLI'lar PATH çözümlemesinden.
    private let locator: any BinaryLocating

    public init(
        runner: any ProcessRunning = SystemProcessRunner(),
        pathGuard: RepoPathGuard = RepoPathGuard(),
        locator: any BinaryLocating = SystemBinaryLocator()
    ) {
        self.commands = GitCommandRunner(runner: runner)
        self.guardian = pathGuard
        self.locator = locator
    }

    public init(
        commands: GitCommandRunner,
        pathGuard: RepoPathGuard = RepoPathGuard(),
        locator: any BinaryLocating = SystemBinaryLocator()
    ) {
        self.commands = commands
        self.guardian = pathGuard
        self.locator = locator
    }

    // MARK: - Branch / commit log

    public func branches(repoPath: String) async -> [GitBranch] {
        let output = await commands.run(["branch", "--list", "--no-color"], in: repoPath)
        guard let output, output.exitCode == 0 else {
            commands.logQuietFailure("branches", output)
            return []
        }
        return GitPorcelainParser.parseBranches(output.stdout)
    }

    public func commits(repoPath: String, branch: String?) async -> [GitCommit] {
        var arguments = [
            "log", "--max-count=50",
            "--pretty=format:%H%x1f%h%x1f%an%x1f%aI%x1f%s",
        ]
        if let branch {
            // Default branch YALNIZ gerektiğinde ve tek `for-each-ref` ile
            // hesaplanır: eskiden her `commits` çağrısı ayrıca tam bir
            // `git branch --list` koşturuyordu (N branch → 2N process).
            let defaultBranch = await defaultBranch(in: repoPath)
            if let defaultBranch, branch != defaultBranch {
                // Kritik UX: yalnız branch'e özgü commit'ler
                arguments.append("\(defaultBranch)..\(branch)")
            } else {
                arguments.append(branch)
            }
        }

        let output = await commands.run(arguments, in: repoPath)
        guard let output, output.exitCode == 0 else {
            commands.logQuietFailure("commits", output)
            return []
        }
        return GitPorcelainParser.parseCommits(output.stdout)
    }

    /// Karar 40: History sekmesinin tek log'u. `-z` NUL çerçevelemesi mesaj
    /// içindeki satır sonlarını korur; `--decorate=full` ref'leri tam adla
    /// verir (kullanıcının `log.decorate` config'i çıktıyı kısaltamaz).
    public func history(repoPath: String, limit: Int) async -> [GitCommit] {
        guard limit > 0 else { return [] }
        let output = await commands.run(
            [
                "log", "--max-count=\(limit)", "-z", "--topo-order", "--decorate=full",
                "--pretty=format:%H%x1f%h%x1f%an%x1f%aI%x1f%P%x1f%D%x1f%s%x1f%b", "HEAD",
            ],
            in: repoPath
        )
        guard let output, output.exitCode == 0 else {
            commands.logQuietFailure("history", output)
            return []
        }
        return GitPorcelainParser.parseHistory(output.stdout)
    }

    /// History'nin upstream bağlamı — en fazla üç hafif komut: HEAD hash'i +
    /// tam ref adı (detached'ta `HEAD`), upstream hash'i + kısa adı (yoksa
    /// exit≠0 → upstream yok, arıza değil) ve ayrıştılarsa merge-base.
    public func historyContext(repoPath: String) async -> GitHistoryContext? {
        // Dosya izleyicisi tik'i başına koşar: HEAD ve upstream TEK `rev-parse`
        // ile okunur (hash, hash, HEAD'in tam adı, upstream'in kısa adı). Upstream
        // yoksa (yayınlanmamış dal, detached HEAD) komut bütünüyle düşer; yalnız
        // HEAD ikinci bir sorguyla okunur. Merge-base yalnız ayrışmışsa sorulur.
        let combined = await commands.run(
            ["rev-parse", "HEAD", "@{upstream}", "--symbolic-full-name", "HEAD", "--abbrev-ref", "@{upstream}"],
            in: repoPath
        )
        if let combined, combined.exitCode == 0,
           let parsed = GitPorcelainParser.parseHeadAndUpstream(combined.stdout),
           let branch = Self.branchName(fromFullRef: parsed.headName) {
            let upstream = GitHistoryContext.Upstream(name: parsed.upstreamName, hash: parsed.upstreamHash)
            return await historyContext(repoPath: repoPath, branch: branch, headHash: parsed.headHash, upstream: upstream)
        }
        let head = await commands.run(["rev-parse", "HEAD", "--symbolic-full-name", "HEAD"], in: repoPath)
        guard let head, head.exitCode == 0,
              let parsedHead = GitPorcelainParser.parseRevisionAndName(head.stdout) else {
            commands.logQuietFailure("historyContext", head)
            return nil
        }
        return GitHistoryContext(currentBranch: Self.branchName(fromFullRef: parsedHead.name), headHash: parsedHead.hash)
    }

    private func historyContext(
        repoPath: String,
        branch: String,
        headHash: String,
        upstream: GitHistoryContext.Upstream
    ) async -> GitHistoryContext {
        guard upstream.hash != headHash else {
            return GitHistoryContext(currentBranch: branch, headHash: headHash, upstream: upstream)
        }
        let base = await commands.run(["merge-base", headHash, upstream.hash], in: repoPath)
        let mergeBase = base.flatMap { $0.exitCode == 0 ? $0.stdout.trimmingCharacters(in: .whitespacesAndNewlines) : nil }
        return GitHistoryContext(
            currentBranch: branch,
            headHash: headHash,
            upstream: upstream,
            mergeBase: mergeBase?.isEmpty == false ? mergeBase : nil
        )
    }

    /// `refs/heads/x` → `x`; detached HEAD (`HEAD`) ya da başka ref → nil.
    private static func branchName(fromFullRef ref: String) -> String? {
        let branchPrefix = "refs/heads/"
        guard ref.hasPrefix(branchPrefix) else { return nil }
        return String(ref.dropFirst(branchPrefix.count))
    }

    /// `origin` remote adresi; tanımlı değilse `nil`.
    ///
    /// Karar 84: "origin yok" bir ARIZA DEĞİL, sorunun geçerli cevabıdır —
    /// git exit 2 + `No such remote` ile cevaplar, remote'suz depo da normaldir
    /// (GitHub eylemleri gizlenir). Eskiden bu cevap `logQuietFailure`'a
    /// gidiyordu ve her tazelemede stderr'e hata satırı yazıyordu; tek bir
    /// oturumda 8.000'den fazla satır ölçüldü. `branchSummary`'nin upstream
    /// yokluğunu sessizce "yayınlanmamış" sayması ile aynı kalıp. Log yalnız
    /// süreç HİÇ koşamadığında (launch hatası / timeout) kalır.
    public func remoteURL(repoPath: String) async -> String? {
        let output = await commands.run(["remote", "get-url", "origin"], in: repoPath)
        guard let output else {
            commands.logQuietFailure("remoteURL", nil)
            return nil
        }
        guard output.exitCode == 0 else { return nil }
        let trimmed = output.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    public func isGitHubCLIAvailable() async -> Bool {
        await locator.locate("gh") != nil
    }

    /// Üç hafif komut: upstream adı (`@{u}` yoksa exit≠0 → yayınlanmamış),
    /// ileri/geri sayısı ve `diff --shortstat HEAD` (staged+unstaged; untracked
    /// satırları git'in kendisi de saymaz).
    public func branchSummary(repoPath: String) async -> GitBranchSummary? {
        guard let stat = await commands.run(["diff", "--shortstat", "HEAD"], in: repoPath), stat.exitCode == 0 else {
            return nil
        }
        let lines = GitPorcelainParser.parseShortStat(stat.stdout)
        let upstreamOutput = await commands.run(
            ["rev-parse", "--abbrev-ref", "--symbolic-full-name", "@{upstream}"], in: repoPath
        )
        guard let upstreamOutput, upstreamOutput.exitCode == 0 else {
            return GitBranchSummary(insertions: lines.insertions, deletions: lines.deletions)
        }
        let upstream = upstreamOutput.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        let counts = await commands.run(["rev-list", "--left-right", "--count", "HEAD...@{upstream}"], in: repoPath)
        let aheadBehind = counts.flatMap { $0.exitCode == 0 ? GitPorcelainParser.parseAheadBehind($0.stdout) : nil }
        return GitBranchSummary(
            upstream: upstream.isEmpty ? nil : upstream,
            ahead: aheadBehind?.ahead ?? 0,
            behind: aheadBehind?.behind ?? 0,
            insertions: lines.insertions,
            deletions: lines.deletions
        )
    }

    /// Tek `for-each-ref` ile yalnız iki aday ref'i sorar — `branch --list`'in
    /// tüm branch'leri listeleyip parse etmesine gerek yok.
    private func defaultBranch(in repoPath: String) async -> String? {
        let output = await commands.run(
            ["for-each-ref", "--format=%(refname:short)", "refs/heads/main", "refs/heads/master"],
            in: repoPath
        )
        guard let output, output.exitCode == 0 else { return nil }
        return GitPorcelainParser.defaultBranch(fromRefOutput: output.stdout)
    }

    // MARK: - Status / commit

    public func status(repoPath: String) async -> [GitFileChange]? {
        let prefix = await pathPrefix(in: repoPath)
        var arguments = ["status", "--porcelain", "--untracked-files=all", "-z"]
        // Alt dizin checkout'u: yalnız kendi alt ağacı (yollar yine köke göre gelir).
        if !prefix.isEmpty { arguments += ["--", "."] }
        let output = await commands.run(arguments, in: repoPath)
        guard let output, output.exitCode == 0 else {
            commands.logQuietFailure("status", output)
            return nil
        }
        return GitPorcelainParser.parseStatusZeroTerminated(output.stdout, prefix: prefix)
    }

    /// Checkout'un git köküne göre yolu (`rev-parse --show-prefix`): kökte boş,
    /// alt dizinde `pkg/`. Kısa süre önbelleklenir — `status` her dosya
    /// değişiminde koşar. Okunamazsa boş (olağan depo varsayımı).
    private func pathPrefix(in repoPath: String) async -> String {
        if let cached = prefixes.value(for: repoPath) { return cached }
        let output = await commands.run(["rev-parse", "--show-prefix"], in: repoPath)
        guard let output, output.exitCode == 0 else { return "" }
        let prefix = output.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        prefixes.store(prefix, for: repoPath)
        return prefix
    }

    /// Seçili dosyaları stage edip commit'ler (karar 202).
    ///
    /// `git add -- <yol>` ZATEN stage edilmiş silmeyi (`git rm`) bulamayıp
    /// bütün seçimi düşürüyordu; yeniden adlandırmada yalnız hedef
    /// commit'lenince kaynağın silinmesi index'te asılı kalıyordu.
    /// `update-index --add --remove` her durumu (ekleme, değişiklik, silme)
    /// tek adımda stage eder; yollar stdin'den NUL ile gider — binlerce dosya
    /// argv sınırına takılmaz, ad içindeki özel karakterler bozulmaz.
    ///
    /// Merge sürerken git kısmi commit'e izin vermez: çakışma kalmışsa index'e
    /// DOKUNULMADAN reddedilir, kalmamışsa commit yol kısıtı olmadan atılır.
    public func commit(repoPath: String, message: String, files: [String]) async throws {
        guard !files.isEmpty else {
            throw LumiError.gitFailed(operation: "commit", detail: "No files selected")
        }
        for file in files {
            _ = try guardian.resolveKeepingLeaf(repoPath: repoPath, relativePath: file)
        }
        let changes = await status(repoPath: repoPath) ?? []
        let isMerging = await isMergeInProgress(repoPath)
        if isMerging, changes.contains(where: \.isConflicted) {
            throw LumiError.gitFailed(
                operation: "commit",
                detail: "Unresolved merge conflicts. Resolve them and mark the files as resolved, then commit."
            )
        }
        let selected = Set(files)
        let renameSources = changes.filter { selected.contains($0.path) }.compactMap(\.originalPath)
        let pathspecs = Data((files + renameSources).flatMap { Array($0.utf8) + [0] })

        let stage = await commands.run(
            ["update-index", "--add", "--remove", "-z", "--stdin"], in: repoPath, input: pathspecs
        )
        guard let stage, stage.exitCode == 0 else {
            throw LumiError.gitFailed(
                operation: "add",
                detail: stage.map { String($0.stderr.prefix(500)) } ?? "timeout"
            )
        }
        let arguments = isMerging
            ? ["commit", "-m", message]
            : ["commit", "-m", message, "--pathspec-from-file=-", "--pathspec-file-nul"]
        guard let commitOutput = await commands.run(
            arguments, in: repoPath, input: isMerging ? nil : pathspecs, timeout: Self.commitTimeout
        ) else {
            throw LumiError.gitFailed(operation: "commit", detail: "timeout")
        }
        guard commitOutput.exitCode == 0 else {
            let detail = commitOutput.stderr.isEmpty ? commitOutput.stdout : commitOutput.stderr
            throw LumiError.gitFailed(
                operation: "commit",
                detail: String(detail.prefix(500))
            )
        }
    }

    private func isMergeInProgress(_ repoPath: String) async -> Bool {
        let output = await commands.run(["rev-parse", "-q", "--verify", "MERGE_HEAD"], in: repoPath)
        return output?.exitCode == 0
    }

    // MARK: - Dosya içerikleri / diff'ler

    /// Metin önizlemesinin üst sınırı: NSTextView'a bundan büyük tek parça
    /// metin basmak ana thread'i kilitler (video dosyası crash'inin ikinci yüzü).
    public static let maxTextPreviewBytes = 8 * 1024 * 1024
    /// NUL sniff penceresi — uzantısı yanıltan binary'ler için (git'in kendi
    /// binary sezgisiyle aynı yaklaşım).
    static let binarySniffBytes = 8 * 1024

    public func readFile(repoPath: String, file: String) async throws -> String {
        let absolute = try resolveInsideRepo(repoPath, file)
        guard let data = FileManager.default.contents(atPath: absolute) else {
            throw LumiError.fileOperationFailed(path: file, detail: "file could not be read")
        }
        guard data.count <= Self.maxTextPreviewBytes else {
            let megabytes = Double(data.count) / (1024 * 1024)
            throw LumiError.fileOperationFailed(
                path: file,
                detail: String(format: "file is too large to preview (%.1f MB)", megabytes)
            )
        }
        guard !Self.looksBinary(data) else {
            throw LumiError.fileOperationFailed(
                path: file,
                detail: "binary file cannot be previewed as text"
            )
        }
        return String(decoding: data, as: UTF8.self)
    }

    /// Karar 110: atomik yazım (yarım dosya kalmaz) + eski POSIX izinlerinin
    /// geri konması — atomik değiştirme yeni inode açtığı için çalıştırılabilir
    /// script'ler `+x`'ini kaybederdi. Symlink guard'ın çözdüğü hedefe yazılır.
    public func writeFile(repoPath: String, file: String, contents: String) async throws {
        let absolute = try resolveInsideRepo(repoPath, file)
        let fileManager = FileManager.default
        let permissions = (try? fileManager.attributesOfItem(atPath: absolute))?[.posixPermissions]
        do {
            try Data(contents.utf8).write(to: URL(fileURLWithPath: absolute), options: .atomic)
        } catch {
            throw LumiError.fileOperationFailed(path: file, detail: error.localizedDescription)
        }
        if let permissions {
            try? fileManager.setAttributes([.posixPermissions: permissions], ofItemAtPath: absolute)
        }
    }

    /// İlk 8 KB'de NUL byte varsa binary sayılır.
    static func looksBinary(_ data: Data) -> Bool {
        data.prefix(Self.binarySniffBytes).contains(0)
    }

    public func fileDiff(repoPath: String, file: String) async throws -> UnifiedDiff {
        let absolute = try guardian.resolveKeepingLeaf(repoPath: repoPath, relativePath: file)

        let tracked = await commands.run(["ls-files", "--", file], in: repoPath)
        let isTracked = (tracked?.exitCode == 0) && !(tracked?.stdout.isEmpty ?? true)

        // Index'te de diskte de yok = stage edilmiş silme (`git rm`): içerik
        // yalnız HEAD'dedir. Eskiden untracked yoluna düşüp BOŞ diff gösteriyordu
        // (karar 202). Diskteki varlık symlink'i izlemeden sorulur.
        let existsOnDisk = (try? FileManager.default.attributesOfItem(atPath: absolute)) != nil
        if isTracked || !existsOnDisk {
            if let output = await commands.run(["diff"] + Self.diffOptions + ["HEAD", "--", file], in: repoPath),
               output.exitCode == 0 {
                return UnifiedDiffParser.parse(output.stdout, filePath: file)
            }
            // İlk commit'i olmayan depoda HEAD yoktur: stage edilen içerik gösterilir.
            guard let staged = await commands.run(["diff"] + Self.diffOptions + ["--cached", "--", file], in: repoPath),
                  staged.exitCode == 0 else {
                throw LumiError.gitFailed(operation: "diff", detail: "git diff failed for \(file)")
            }
            return UnifiedDiffParser.parse(staged.stdout, filePath: file)
        }

        // Untracked: /dev/null'a karşı tamamı-ekleme diff'i (exit 1 = fark var, hata değil)
        guard let output = await commands.run(
            ["diff", "--no-index"] + Self.diffOptions + ["--", "/dev/null", file],
            in: repoPath
        ) else {
            throw LumiError.gitFailed(operation: "diff", detail: "timeout")
        }
        return UnifiedDiffParser.parse(output.stdout, filePath: file)
    }

    /// Karar 47: tracked dosyalar tek `git diff HEAD -- files` ile; untracked
    /// olanlar (`ls-files --others`) `/dev/null`a karşı ayrı ayrı (`--no-index`
    /// exit 1 = fark var, hata değil). Guard ihlali ya da hata → boş metin.
    public func workingTreeDiffText(repoPath: String, files: [String]) async -> String {
        guard !files.isEmpty else { return "" }
        for file in files where (try? guardian.resolveKeepingLeaf(repoPath: repoPath, relativePath: file)) == nil {
            commands.logQuietFailure("diff (path outside repo: \(file))", nil)
            return ""
        }
        var text = ""
        if let tracked = await commands.run(["diff"] + Self.diffOptions + ["HEAD", "--"] + files, in: repoPath),
           tracked.exitCode == 0 {
            text += tracked.stdout
        } else {
            commands.logQuietFailure("diff HEAD", nil)
        }
        // `-z`: ASCII dışı ad tırnaksız gelir (yoksa `"\303..."` diye kaçışlanıp
        // dosya bulunamıyordu — karar 202).
        let untracked = await commands.run(
            ["ls-files", "--others", "--exclude-standard", "-z", "--"] + files, in: repoPath
        )
        for file in (untracked?.stdout ?? "").split(separator: "\0").map(String.init) {
            guard text.count < Self.maxDiffTextCharacters else { break }
            let arguments = ["diff", "--no-index"] + Self.diffOptions + ["--", "/dev/null", file]
            if let output = await commands.run(arguments, in: repoPath) {
                text += output.stdout
            }
        }
        return text
    }

    public func commitFiles(repoPath: String, sha: String) async -> [CommitFile] {
        let prefix = await pathPrefix(in: repoPath)
        // Merge commit'te düz `diff-tree` hiçbir şey basmaz; ilk parent'a göre
        // listelenir (`imagePreview`'in `sha^` tabanıyla aynı taraf).
        var arguments = [
            "diff-tree", "--no-commit-id", "-r", "--name-status", "-z", "--root", "--diff-merges=first-parent",
        ]
        // Alt dizin checkout'u: yollar checkout'a göreli, dışındaki dosyalar listelenmez.
        if !prefix.isEmpty { arguments.append("--relative") }
        let output = await commands.run(arguments + [sha], in: repoPath)
        guard let output, output.exitCode == 0 else {
            commands.logQuietFailure("commitFiles", output)
            return []
        }
        return GitPorcelainParser.parseDiffTreeZeroTerminated(output.stdout)
    }

    public func commitFileDiff(repoPath: String, sha: String, file: String) async throws -> UnifiedDiff {
        _ = try guardian.resolveKeepingLeaf(repoPath: repoPath, relativePath: file)
        // `git show` ilk (root) commit'te de çalışır — `sha^` parent sorunu yok
        guard let output = await commands.run(
            ["show", "--pretty=format:", "--patch"] + Self.diffOptions + ["-m", "--first-parent", sha, "--", file],
            in: repoPath
        ), output.exitCode == 0 else {
            throw LumiError.gitFailed(operation: "show", detail: "diff unavailable for \(file) @ \(sha)")
        }
        return UnifiedDiffParser.parse(output.stdout, filePath: file)
    }

    // MARK: - Görsel önizleme (karar 21)

    /// Tek bir tarafın bellek sınırı: bunun üstündeki blob yüklenmez, UI
    /// "too large" gösterir (viewer'ın 100MB'lık bir PSD'yi RAM'e almaması için).
    static let maxImagePreviewBytes = 20 * 1024 * 1024

    private struct BlobResult {
        let data: Data?
        let isTooLarge: Bool

        static let missing = BlobResult(data: nil, isTooLarge: false)
    }

    public func imagePreview(repoPath: String, file: String, sha: String?) async -> ImagePreview {
        guard let absolute = try? resolveInsideRepo(repoPath, file) else {
            fputs("[lumi-git] imagePreview reddedildi (repo dışı path): \(file)\n", stderr)
            return ImagePreview(filePath: file, before: nil, after: nil)
        }
        // Commit modunda iki taraf da blob; working-tree modunda "after" disktir.
        let before: BlobResult
        let after: BlobResult
        if let sha {
            before = await blob(repoPath: repoPath, revision: "\(sha)^", file: file)
            after = await blob(repoPath: repoPath, revision: sha, file: file)
        } else {
            before = await blob(repoPath: repoPath, revision: "HEAD", file: file)
            after = Self.readCapped(absolute)
        }
        return ImagePreview(
            filePath: file,
            before: before.data,
            after: after.data,
            isTooLarge: before.isTooLarge || after.isTooLarge
        )
    }

    /// `git show <revision>:./<path>` — `./` yolu çalışma dizinine (checkout'a)
    /// göre çözer; yalın `<revision>:<path>` git KÖKÜNE göredir ve alt dizin
    /// checkout'unda yanlış dosyayı arardı (karar 202).
    /// Eksik taraf (root commit'in parent'ı, eklenen/silinen dosya) BEKLENEN
    /// durumdur: sessizce nil döner, log gürültüsü üretilmez.
    private func blob(repoPath: String, revision: String, file: String) async -> BlobResult {
        let output = await commands.runRaw(["show", "\(revision):./\(file)"], in: repoPath)
        guard let output, output.exitCode == 0, !output.stdout.isEmpty else { return .missing }
        guard output.stdout.count <= Self.maxImagePreviewBytes else {
            return BlobResult(data: nil, isTooLarge: true)
        }
        return BlobResult(data: output.stdout, isTooLarge: false)
    }

    /// Disk içeriği — boyut önce attribute'tan okunur (sınır üstü dosya hiç
    /// belleğe alınmaz).
    private static func readCapped(_ absolutePath: String) -> BlobResult {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: absolutePath),
              let size = attributes[.size] as? Int else { return .missing }
        guard size <= maxImagePreviewBytes else { return BlobResult(data: nil, isTooLarge: true) }
        guard let data = FileManager.default.contents(atPath: absolutePath), !data.isEmpty else {
            return .missing
        }
        return BlobResult(data: data, isTooLarge: false)
    }

    // MARK: - Path traversal guard (karar 11: TÜM path'lerde)

    func resolveInsideRepo(_ repoPath: String, _ relativePath: String) throws -> String {
        try guardian.resolve(repoPath: repoPath, relativePath: relativePath)
    }
}

/// `rev-parse --show-prefix` sonuçlarının kısa ömürlü önbelleği. Ön ek
/// neredeyse hiç değişmez (yalnız `git init` daha içeride/dışarıda yeniden
/// yapılırsa); ömür o değişimi de dakikalar içinde yakalar.
final class GitPathPrefixCache: @unchecked Sendable {
    static let lifetime: TimeInterval = 60

    private let lock = NSLock()
    private var entries: [String: (prefix: String, expires: Date)] = [:]

    func value(for repoPath: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        guard let entry = entries[repoPath], entry.expires > Date() else { return nil }
        return entry.prefix
    }

    func store(_ prefix: String, for repoPath: String) {
        lock.lock()
        entries[repoPath] = (prefix, Date().addingTimeInterval(Self.lifetime))
        lock.unlock()
    }
}
