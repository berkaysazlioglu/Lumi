import Foundation
import XCTest
import LumiKit
@testable import LumiServices

/// Karar 199'un uçtan uca kanıtı — gerçek FSEvents izleyicisi + gerçek git.
///
/// Hata: Lumi'nin tazelemesi `git status` koşturuyor, `git status` de
/// `.git/index.lock` yazıp AYNI izleyiciyi tetikliyordu; döngü izleyicinin
/// gecikmesi (0,5 sn) ritminde sonsuza dek sürüyordu. Bu test tazelemenin
/// koşturduğu komutların hiçbir olay ÜRETMEDİĞİNİ, gerçek değişimlerin ise
/// doğru türde olay ürettiğini doğrular.
final class RefreshLoopIntegrationTests: XCTestCase {
    private var repoDir: URL!
    private var service: RepoService!
    private let git = GitService()

    private actor EventLog {
        private(set) var events: [RepoEvent] = []
        func append(_ event: RepoEvent) { events.append(event) }
        func removeAll() { events = [] }
    }

    override func setUp() async throws {
        // Kasıtlı olarak CANONICAL DEĞİL: `NSTemporaryDirectory()` `/var/…` verir,
        // FSEvents ise `/private/var/…` bildirir. İzleyici kökü kendisi çözer —
        // çözmezse süzgecin tamamı devre dışı kalır ve bu testler düşer.
        repoDir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("lumi-loop-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: repoDir, withIntermediateDirectories: true)
        try run("init", "--initial-branch=main")
        try run("config", "user.email", "test@lumi.local")
        try run("config", "user.name", "Lumi Test")
        try run("config", "commit.gpgsign", "false")
        try "v1\n".write(to: repoDir.appendingPathComponent("tracked.txt"), atomically: true, encoding: .utf8)
        try run("add", "-A")
        try run("commit", "-q", "-m", "base")
        service = RepoService()
    }

    override func tearDown() async throws {
        await service.unwatchFileTree(repoPath: repoDir.path)
        try? FileManager.default.removeItem(at: repoDir)
    }

    private func run(_ arguments: String...) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = arguments
        process.currentDirectoryURL = repoDir
        process.standardOutput = Pipe()
        process.standardError = Pipe()
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, "git \(arguments.joined(separator: " "))")
    }

    /// İzleyiciyi kurar ve olayları toplamaya başlar. FSEvents akışının
    /// oturması ve kurulum yazımlarının (commit) kuyruğunun boşalması beklenir.
    private func startWatching() async throws -> (EventLog, Task<Void, Never>) {
        let log = EventLog()
        let stream = service.events()
        let collector = Task {
            for await event in stream { await log.append(event) }
        }
        await service.watchFileTree(repoPath: repoDir.path)
        try await Task.sleep(for: .seconds(1.5))
        await log.removeAll()
        return (log, collector)
    }

    private func waitForEvent(_ log: EventLog, _ expected: RepoEvent, timeout: Duration = .seconds(5)) async -> Bool {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if await log.events.contains(expected) { return true }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return false
    }

    /// Asıl kanıt: tazelemenin koşturduğu okuma komutları izleyiciyi tetiklemez.
    func testLumiOwnGitReadsProduceNoWatcherEvents() async throws {
        let (log, collector) = try await startWatching()
        defer { collector.cancel() }

        for _ in 0 ..< 4 {
            _ = await git.status(repoPath: repoDir.path)
            _ = await git.branchSummary(repoPath: repoDir.path)
            _ = await git.branches(repoPath: repoDir.path)
            _ = await git.history(repoPath: repoDir.path, limit: 50)
            _ = await git.historyContext(repoPath: repoDir.path)
            _ = await service.fileTree(repoPath: repoDir.path)
            _ = await service.capabilities(repoPath: repoDir.path)
        }
        // İzleyicinin gecikmesinden (0,5 sn) uzun: geç gelen olay da yakalanır.
        try await Task.sleep(for: .seconds(1.5))

        let events = await log.events
        XCTAssertEqual(events, [], "Lumi'nin kendi okumaları tazeleme döngüsü kurmamalı")
    }

    /// Kullanıcının terminalindeki düz `git status` index kilidini alır; o
    /// yazım da gürültüdür (depo durumu değişmedi).
    func testPlainGitStatusFromATerminalIsNoise() async throws {
        let (log, collector) = try await startWatching()
        defer { collector.cancel() }

        // Dosyanın mtime'ı index'tekinden farklı olsun ki git index'i tazelemek istesin.
        try FileManager.default.setAttributes(
            [.modificationDate: Date()], ofItemAtPath: repoDir.appendingPathComponent("tracked.txt").path
        )
        try await Task.sleep(for: .seconds(1.5))
        await log.removeAll()
        for _ in 0 ..< 3 { try run("status", "--porcelain") }
        try await Task.sleep(for: .seconds(1.5))

        let events = await log.events
        XCTAssertFalse(events.contains(.fileTreeChanged(repoPath: repoDir.path)), "status çalışma ağacını değiştirmez")
    }

    func testFileWriteProducesWorkTreeEventOnly() async throws {
        let (log, collector) = try await startWatching()
        defer { collector.cancel() }

        try "v2\n".write(to: repoDir.appendingPathComponent("tracked.txt"), atomically: false, encoding: .utf8)

        let arrived = await waitForEvent(log, .fileTreeChanged(repoPath: repoDir.path))
        XCTAssertTrue(arrived)
        try await Task.sleep(for: .seconds(1))
        let events = await log.events
        XCTAssertFalse(events.contains(.gitStateChanged(repoPath: repoDir.path)), "dosya yazımı depo durumu değildir")
    }

    func testCommitFromATerminalProducesGitStateEvent() async throws {
        try "v2\n".write(to: repoDir.appendingPathComponent("tracked.txt"), atomically: false, encoding: .utf8)
        let (log, collector) = try await startWatching()
        defer { collector.cancel() }

        try run("commit", "-q", "-am", "second")

        let arrived = await waitForEvent(log, .gitStateChanged(repoPath: repoDir.path))
        XCTAssertTrue(arrived, "commit HEAD / index / ref'i değiştirir")
    }

    /// Bağlı worktree'nin git dizini checkout'un DIŞINDADIR: terminalden
    /// atılan commit eskiden hiç görülmüyordu.
    func testCommitInLinkedWorktreeProducesGitStateEvent() async throws {
        let worktree = repoDir.deletingLastPathComponent().appendingPathComponent("lumi-loop-wt-\(UUID().uuidString)")
        try run("worktree", "add", "-q", "-b", "feature", worktree.path)
        defer { try? FileManager.default.removeItem(at: worktree) }
        let log = EventLog()
        let stream = service.events()
        let collector = Task { for await event in stream { await log.append(event) } }
        defer { collector.cancel() }
        await service.watchFileTree(repoPath: worktree.path)
        try await Task.sleep(for: .seconds(1.5))
        await log.removeAll()

        let commit = Process()
        commit.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        commit.arguments = ["commit", "-q", "--allow-empty", "-m", "in worktree"]
        commit.currentDirectoryURL = worktree
        commit.standardOutput = Pipe()
        commit.standardError = Pipe()
        try commit.run()
        commit.waitUntilExit()
        XCTAssertEqual(commit.terminationStatus, 0)

        let arrived = await waitForEvent(log, .gitStateChanged(repoPath: worktree.path))
        await service.unwatchFileTree(repoPath: worktree.path)
        XCTAssertTrue(arrived, "worktree'nin HEAD'i ana deponun .git/worktrees altındadır")
    }

    /// Gitignore'lu dizine düşen yazım (derleme çıktısı) taramadan sonra gürültüdür.
    func testWritesInsideGitIgnoredDirectoryAreNoiseAfterAScan() async throws {
        try "out/\n".write(to: repoDir.appendingPathComponent(".gitignore"), atomically: true, encoding: .utf8)
        try FileManager.default.createDirectory(at: repoDir.appendingPathComponent("out"), withIntermediateDirectories: true)
        try "seed".write(to: repoDir.appendingPathComponent("out/seed.o"), atomically: true, encoding: .utf8)
        await service.watchFileTree(repoPath: repoDir.path)
        _ = await service.fileTree(repoPath: repoDir.path) // ignore kümesini izleyiciye verir
        let log = EventLog()
        let stream = service.events()
        let collector = Task { for await event in stream { await log.append(event) } }
        defer { collector.cancel() }
        try await Task.sleep(for: .seconds(1.5))
        await log.removeAll()

        for index in 0 ..< 5 {
            try "obj \(index)".write(to: repoDir.appendingPathComponent("out/build-\(index).o"), atomically: false, encoding: .utf8)
        }
        try await Task.sleep(for: .seconds(1.5))

        let events = await log.events
        XCTAssertEqual(events, [], "ignore'lu dizindeki derleme çıktısı ağacı da git durumunu da değiştirmez")
    }
}
