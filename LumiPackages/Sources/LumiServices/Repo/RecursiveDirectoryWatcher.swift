import CoreServices
import Foundation

/// Bir FSEvents batch'inin checkout için ne anlama geldiği (karar 199).
///
/// İki eksen ayrı tutulur çünkü tüketicileri ayrıdır: çalışma ağacı değişimi
/// dosya ağacını + `git status`'u, git durumu değişimi dal/geçmiş okumalarını
/// tazeler. Tek "bir şey değişti" sinyali her dosya yazımında tam taramayı VE
/// bütün git taburunu birlikte koşturuyordu.
struct FileSystemChange: OptionSet, Sendable, Equatable {
    let rawValue: Int

    /// Çalışma ağacında (ignore edilmeyen) bir dosya/dizin değişti.
    static let workTree = FileSystemChange(rawValue: 1 << 0)
    /// `.git` içinde depo durumunu değiştiren bir yazım oldu (HEAD, index, ref).
    static let gitState = FileSystemChange(rawValue: 1 << 1)
}

/// Bağlı worktree'nin checkout DIŞINDAKİ git dizinleri (karar 199).
///
/// `git worktree add` ile açılan checkout'ta `.git` bir dosyadır; HEAD ve index
/// `<ana>/.git/worktrees/<ad>/`'da, dallar ortak `<ana>/.git/refs/`'te yaşar.
/// Yalnız checkout kökünü izlemek terminalden atılan commit'i hiç görmüyordu
/// (Source Control bir sonraki dosya yazımına kadar bayat kalıyordu).
struct GitDirectoryLayout: Sendable, Equatable {
    /// Checkout'un kendi git dizini (HEAD, index, MERGE_HEAD…).
    let gitDirectory: String
    /// Bütün worktree'lerin paylaştığı dizin (refs, packed-refs, config).
    let commonDirectory: String

    /// Ortak dizinde bu checkout'u ilgilendiren dosyalar — ana checkout'un
    /// HEAD/index'i (aynı dizinde durur) bu checkout'un durumu DEĞİLDİR.
    static let sharedStateFiles: Set<String> = ["packed-refs", "config", "FETCH_HEAD"]
    static let sharedStateDirectories: Set<String> = ["refs"]

    /// `git rev-parse --path-format=absolute --absolute-git-dir --git-common-dir`
    /// çıktısı. Git dizini checkout'un içindeyse (olağan depo) `nil`: ek
    /// izlenecek yol yoktur.
    static func parse(_ output: String, repoPath: String) -> GitDirectoryLayout? {
        let lines = output.split(whereSeparator: \.isNewline).map(String.init)
        guard lines.count == 2 else { return nil }
        // Git gerçek yolu basar; checkout yolu symlink üstünden verilmiş olabilir.
        let realRoot = RecursiveDirectoryWatcher.realPath(repoPath)
        let root = realRoot.hasSuffix("/") ? realRoot : realRoot + "/"
        guard !RecursiveDirectoryWatcher.realPath(lines[0]).hasPrefix(root) else { return nil }
        return GitDirectoryLayout(gitDirectory: lines[0], commonDirectory: lines[1])
    }

    var watchedPaths: [String] {
        gitDirectory == commonDirectory ? [gitDirectory] : [gitDirectory, commonDirectory]
    }
}

/// FSEvents yollarını `FileSystemChange`'e çeviren saf süzgeç.
///
/// **Neden dosya düzeyinde (karar 199):** eski süzgeç dizin düzeyindeydi ve
/// `.git`'i bütünüyle geçiriyordu. `git status` her çağrıda `.git/index.lock`
/// oluşturup sildiği (ve fsmonitor açıkken `.git/fsmonitor--daemon/cookies`'e
/// yazdığı) için Lumi'nin KENDİ tazelemesi izleyiciyi yeniden tetikliyor, döngü
/// gecikme süresinin (0,5 sn) ritminde sonsuza dek sürüyordu. `.git` altında
/// yalnız depo durumunu taşıyan dosyalar sinyal sayılır; kilitler, nesne
/// deposu, loglar ve fsmonitor gürültüdür.
enum FileSystemChangeFilter {
    /// `.git/<ad>` — depo durumunun kendisi.
    static let gitStateFiles: Set<String> = [
        "HEAD", "index", "packed-refs", "config", "ORIG_HEAD", "FETCH_HEAD",
        "MERGE_HEAD", "REBASE_HEAD", "CHERRY_PICK_HEAD", "REVERT_HEAD", "BISECT_LOG",
    ]
    /// `.git/<dizin>/…` — ref'ler ve süren rebase.
    static let gitStateDirectories: Set<String> = ["refs", "rebase-merge", "rebase-apply"]
    static let gitDirectoryName = ".git"
    static let lockSuffix = ".lock"

    static func classify(
        paths: [String],
        root: String,
        excludedNames: Set<String>,
        ignoredPaths: Set<String> = [],
        gitLayout: GitDirectoryLayout? = nil
    ) -> FileSystemChange {
        var change: FileSystemChange = []
        for path in paths {
            change.formUnion(classify(
                path: path, root: root, excludedNames: excludedNames,
                ignoredPaths: ignoredPaths, gitLayout: gitLayout
            ))
            if change == [.workTree, .gitState] { break }
        }
        return change
    }

    /// Kökün kendisi ya da kök dışı bir yol (FSEvents'in "yeniden tara"
    /// bayrakları) her iki ekseni de tetikler — güvenli taraf.
    static func classify(
        path: String,
        root: String,
        excludedNames: Set<String>,
        ignoredPaths: Set<String> = [],
        gitLayout: GitDirectoryLayout? = nil
    ) -> FileSystemChange {
        if let gitLayout, let change = classifyExternalGit(path: path, layout: gitLayout) { return change }
        let normalizedRoot = root.hasSuffix("/") ? root : root + "/"
        guard path.hasPrefix(normalizedRoot) else { return [.workTree, .gitState] }
        let components = path.dropFirst(normalizedRoot.count).split(separator: "/")
        guard let first = components.first else { return [.workTree, .gitState] }
        if first == gitDirectoryName {
            return isGitStateSignal(components.dropFirst()) ? .gitState : []
        }
        if components.contains(where: { excludedNames.contains(String($0)) }) { return [] }
        return isIgnored(components, ignoredPaths: ignoredPaths) ? [] : .workTree
    }

    /// Checkout dışındaki git dizinlerine düşen yol; ikisine de düşmüyorsa `nil`.
    /// Önce checkout'un kendi dizini denenir (ortak dizinin İÇİNDE durur).
    private static func classifyExternalGit(path: String, layout: GitDirectoryLayout) -> FileSystemChange? {
        if let components = components(of: path, under: layout.gitDirectory) {
            return isGitStateSignal(components[...]) ? .gitState : []
        }
        guard let components = components(of: path, under: layout.commonDirectory) else { return nil }
        guard let first = components.first, let last = components.last else { return .gitState }
        guard !last.hasSuffix(lockSuffix) else { return [] }
        let isShared = components.count == 1
            ? GitDirectoryLayout.sharedStateFiles.contains(String(first))
            : GitDirectoryLayout.sharedStateDirectories.contains(String(first))
        return isShared ? .gitState : []
    }

    private static func components(of path: String, under directory: String) -> [Substring]? {
        if path == directory { return [] }
        let prefix = directory.hasSuffix("/") ? directory : directory + "/"
        guard path.hasPrefix(prefix) else { return nil }
        return path.dropFirst(prefix.count).split(separator: "/")
    }

    /// `.git`'in kendisi (dizin düzeyinde gelen "yeniden tara" olayı) sinyaldir;
    /// altındaki yollar yalnız durum dosyası / ref ise.
    private static func isGitStateSignal(_ components: ArraySlice<Substring>) -> Bool {
        guard let first = components.first else { return true }
        guard let last = components.last, !last.hasSuffix(lockSuffix) else { return false }
        if components.count == 1 { return gitStateFiles.contains(String(first)) }
        return gitStateDirectories.contains(String(first))
    }

    /// Yol, tamamen ignore edilen bir dizinin (`git ls-files --ignored
    /// --directory` çıktısında sonda `/`) İÇİNDE mi? Dosya ağacı o dizine
    /// inmediği için içindeki yazım hiçbir yüzeyi değiştirmez. Dizinin kendisi
    /// ve tek tek ignore edilen dosyalar ağaçta görünür — onlar sinyaldir.
    private static func isIgnored(_ components: [Substring], ignoredPaths: Set<String>) -> Bool {
        guard !ignoredPaths.isEmpty else { return false }
        var prefix = ""
        for component in components.dropLast() {
            prefix += prefix.isEmpty ? String(component) : "/" + component
            if ignoredPaths.contains(prefix + "/") { return true }
        }
        return false
    }
}

/// FSEvents tabanlı recursive dizin izleyicisi.
/// 500ms latency parametresi event fırtınalarını coalesce eder — Electron'daki
/// debounce'un FSEvents-doğal karşılığı (Electron notu 2).
///
/// Olaylar DOSYA düzeyindedir (`kFSEventStreamCreateFlagFileEvents`): süzgeç
/// `.git/index.lock` ile `.git/index`'i ayırabilmelidir (`FileSystemChangeFilter`).
final class RecursiveDirectoryWatcher: @unchecked Sendable {
    private var stream: FSEventStreamRef?
    private let root: String
    private let excludedNames: Set<String>
    private let gitLayout: GitDirectoryLayout?
    private let onChange: @Sendable (FileSystemChange) -> Void
    /// Son taramanın ignore kümesi — izleyici kuyruğundan okunur, servis yazar.
    private let ignoredLock = NSLock()
    private var ignoredPaths: Set<String> = []

    init?(
        path: String,
        latency: TimeInterval,
        queue: DispatchQueue,
        excludedNames: Set<String> = [],
        gitLayout: GitDirectoryLayout? = nil,
        onChange: @escaping @Sendable (FileSystemChange) -> Void
    ) {
        // FSEvents GERÇEK yolu bildirir (`/private/var/…`, symlink'siz). Kök
        // öyle saklanmazsa (`/var/…`, `/tmp/…`, symlink üstünden açılan proje)
        // hiçbir olay kökün altında görünmez ve süzgecin tamamı devre dışı kalır.
        self.root = Self.realPath(path)
        self.excludedNames = excludedNames
        self.gitLayout = gitLayout.map {
            GitDirectoryLayout(
                gitDirectory: Self.realPath($0.gitDirectory), commonDirectory: Self.realPath($0.commonDirectory)
            )
        }
        self.onChange = onChange

        var context = FSEventStreamContext()
        context.info = Unmanaged.passUnretained(self).toOpaque()

        let callback: FSEventStreamCallback = { _, info, count, eventPaths, _, _ in
            guard let info else { return }
            let watcher = Unmanaged<RecursiveDirectoryWatcher>
                .fromOpaque(info)
                .takeUnretainedValue()
            watcher.handle(eventPaths: eventPaths, count: count)
        }

        guard let created = FSEventStreamCreate(
            nil,
            callback,
            &context,
            ([path] + (gitLayout?.watchedPaths ?? [])) as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            latency,
            FSEventStreamCreateFlags(kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagFileEvents)
        ) else {
            return nil
        }

        stream = created
        FSEventStreamSetDispatchQueue(created, queue)
        FSEventStreamStart(created)
    }

    /// `realpath(3)`: symlink'leri çözer ve `/private` ön ekini KORUR
    /// (`resolvingSymlinksInPath` onu söker). Çözülemezse yol aynen kalır.
    static func realPath(_ path: String) -> String {
        guard let resolved = realpath(path, nil) else { return path }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    /// Tarama bitince çağrılır: gitignore'lu dizinlere (ör. `target/`, `out/`)
    /// düşen yazımlar bir sonraki olaydan itibaren gürültü sayılır.
    func setIgnoredPaths(_ paths: Set<String>) {
        ignoredLock.lock()
        ignoredPaths = paths
        ignoredLock.unlock()
    }

    private func handle(eventPaths: UnsafeMutableRawPointer, count: Int) {
        // kFSEventStreamCreateFlagUseCFTypes → eventPaths bir CFArray<CFString>
        let array = Unmanaged<CFArray>.fromOpaque(eventPaths).takeUnretainedValue() as NSArray
        let paths = array.compactMap { $0 as? String }
        guard paths.count == count else {
            onChange([.workTree, .gitState]) // beklenmedik biçim: güvenli taraf, tazele
            return
        }
        ignoredLock.lock()
        let ignored = ignoredPaths
        ignoredLock.unlock()
        let change = FileSystemChangeFilter.classify(
            paths: paths, root: root, excludedNames: excludedNames,
            ignoredPaths: ignored, gitLayout: gitLayout
        )
        if !change.isEmpty { onChange(change) }
    }

    func cancel() {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }

    deinit {
        cancel()
    }
}
