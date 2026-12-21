import Foundation
import XCTest
import LumiKit
import LumiState
import LumiTestSupport
@testable import LumiAppCore

/// Sağ panel hedefinin (karar 136) izleme + yükleme köprüsü, gerçek
/// bağlamayla (`wireActiveRepo` + `startFileTreeBridge`).
///
/// All Terminals / Custom View'da terminaller arasında hızlı gezinmek her ara
/// checkout için tam yükleme başlatıyor, açık tab'ı olmayan checkout'ların
/// önbelleği hiç bırakılmıyordu. Kuralın kendisi `ToolsTargetCoordinatorTests`
/// içindedir.
@MainActor
final class RepoFeatureAssemblyToolsTargetTests: XCTestCase {
    private let checkouts = ["/tmp/lumi-target-a", "/tmp/lumi-target-b", "/tmp/lumi-target-c", "/tmp/lumi-target-d"]
    private var registry: FakeServiceRegistry!
    private var shared: SharedStores!
    private var assembly: RepoFeatureAssembly!

    override func setUp() async throws {
        registry = FakeServiceRegistry()
        shared = SharedStores.make(
            config: registry.config,
            terminal: registry.terminal,
            toastAutoDismissAfter: 60
        )
        await registry.fakeRepo.setDefaultFileTree([
            FileTreeNode(name: "Sources", path: "Sources", type: .folder, isIgnored: false, children: []),
        ])
        for path in checkouts {
            await registry.fakeRepo.setCapabilities(ProjectCapabilities(isGitRepo: true), for: path)
        }
    }

    override func tearDown() async throws {
        shared.terminals.stop()
        await assembly?.shutdown()
        registry.removeTemporaryDirectories()
        assembly = nil
        registry = nil
        shared = nil
    }

    // MARK: - Senaryolar

    func testRapidSwitchingInAllTerminalsLoadsOnlyTheLastCheckout() async throws {
        let ids = try await startInAllTerminals()
        try await settle(on: ids[0], checkouts[0])
        let before = await fileTreeCalls()
        let watchedBefore = await registry.fakeRepo.watchCalls.count

        for id in ids.dropFirst() { shared.terminals.focus(id) }

        await waitForFileTreeCall(checkouts[3], after: before)
        let calls = await fileTreeCalls().dropFirst(before.count)
        XCTAssertEqual(Array(calls), [checkouts[3]], "ara checkout'lar taranmamalı")
        let watched = await registry.fakeRepo.watchCalls.dropFirst(watchedBefore)
        XCTAssertEqual(Array(watched), [checkouts[3]], "ara checkout'lar izlenmemeli")
        await waitForLiveWatchers([checkouts[3]])
    }

    /// Repo route'u beklemeden geçer (davranış değişmedi); ama hızlı tab
    /// geçişinde watch/unwatch çağrıları iç içe geçip ara checkout'ların
    /// izleyicisini açık bırakmamalı.
    func testRapidTabSwitchingLeavesOnlyTheActiveCheckoutWatched() async throws {
        assembly = RepoFeatureAssembly()
        assembly.build(services: registry, shared: shared)
        await assembly.start()

        for path in checkouts { shared.navigation.openTab(path) }

        await waitUntil("son tab yüklenmedi") { self.assembly.gitStore.changes[self.checkouts[3]] != nil }
        await waitForLiveWatchers([checkouts[3]])
        for path in checkouts {
            XCTAssertNotNil(assembly.repoStore.fileTrees[path], "açık tab'ın önbelleği korunur: \(path)")
        }
    }

    func testLeavingCheckoutWithoutTabReleasesItsCaches() async throws {
        let ids = try await startInAllTerminals()
        try await settle(on: ids[0], checkouts[0])
        XCTAssertNotNil(assembly.gitStore.changes[checkouts[0]])

        try await settle(on: ids[1], checkouts[1])

        XCTAssertNil(assembly.repoStore.fileTrees[checkouts[0]], "dosya ağacı bırakılmalı")
        XCTAssertNil(assembly.gitStore.changes[checkouts[0]], "git önbelleği bırakılmalı")
        XCTAssertNil(assembly.gitStore.branches[checkouts[0]])
        let unwatched = await registry.fakeRepo.unwatchCalls
        XCTAssertTrue(unwatched.contains(checkouts[0]), "izleyici bırakılmalı")
    }

    func testLeavingOpenTabCheckoutKeepsItsCaches() async throws {
        let ids = try await startInAllTerminals()
        shared.navigation.registerOpenTab(checkouts[0])
        try await settle(on: ids[0], checkouts[0])

        try await settle(on: ids[1], checkouts[1])

        XCTAssertNotNil(assembly.repoStore.fileTrees[checkouts[0]], "açık tab'ın ağacı kalır")
        XCTAssertNotNil(assembly.gitStore.changes[checkouts[0]], "açık tab'ın git verisi kalır")
    }

    /// Başka terminale tıklamak yazılmış commit mesajını silmez.
    func testReleaseKeepsCommitDraft() async throws {
        let ids = try await startInAllTerminals()
        try await settle(on: ids[0], checkouts[0])
        assembly.gitStore.setCommitMessage("wip: panel", for: checkouts[0])

        try await settle(on: ids[1], checkouts[1])

        XCTAssertNil(assembly.gitStore.changes[checkouts[0]])
        XCTAssertEqual(assembly.gitStore.commitMessage(for: checkouts[0]), "wip: panel")
    }

    /// Repo route'u birleştirme penceresini beklemez: bekleme hiç bitmese de
    /// tab açılınca izleme + yükleme başlar (davranış değişmedi).
    func testRepoRouteDoesNotWaitForTheSettleWindow() async throws {
        let ids = try await startInAllTerminals(sleep: { _ in try await Task.sleep(for: .seconds(3600)) })
        shared.terminals.focus(ids[0])

        shared.navigation.openTab(checkouts[1])

        await waitUntil("tab'lı checkout yüklenmedi") { self.assembly.gitStore.changes[self.checkouts[1]] != nil }
        await waitForLiveWatchers([checkouts[1]])
        let calls = await fileTreeCalls()
        XCTAssertFalse(calls.contains(checkouts[0]), "birleşmeyi bekleyen ara hedef hiç yüklenmez")
    }

    /// Bırakılan checkout'un geç gelen izleyici tik'i önbelleği yeniden doğurmaz.
    func testLateWatcherTickForReleasedCheckoutIsIgnored() async throws {
        let ids = try await startInAllTerminals()
        try await settle(on: ids[0], checkouts[0])
        try await settle(on: ids[1], checkouts[1])
        let before = await fileTreeCalls()

        registry.fakeRepo.emit(.fileTreeChanged(repoPath: checkouts[0]))
        registry.fakeRepo.emit(.fileTreeChanged(repoPath: checkouts[1]))

        await waitForFileTreeCall(checkouts[1], after: before)
        let calls = await fileTreeCalls().dropFirst(before.count)
        XCTAssertFalse(calls.contains(checkouts[0]), "bırakılmış checkout taranmamalı")
        XCTAssertNil(assembly.repoStore.fileTrees[checkouts[0]])
    }

    /// Hedef `nil`e inince (Remote route'u) izleme kapanır ama önbellek kalır;
    /// bir sonraki farklı hedef onu bırakır.
    func testLeavingToNonTerminalRouteKeepsCacheUntilNextTarget() async throws {
        let ids = try await startInAllTerminals()
        try await settle(on: ids[0], checkouts[0])

        shared.navigation.setRoute(.content(ContentRouteID("remote")))
        await waitForLiveWatchers([])
        XCTAssertNotNil(assembly.repoStore.fileTrees[checkouts[0]], "geri dönüş için tutulur")

        shared.navigation.setRoute(.content(.allTerminals))
        try await settle(on: ids[1], checkouts[1])
        XCTAssertNil(assembly.repoStore.fileTrees[checkouts[0]], "farklı hedefe geçince bırakılır")
    }

    /// Kapanan tab hedef iken izleyicisi kapanır ve geç tik ağacı doğurmaz.
    func testClosingTargetTabUnwatchesIt() async throws {
        assembly = RepoFeatureAssembly()
        assembly.build(services: registry, shared: shared)
        await assembly.start()
        shared.navigation.openTab(checkouts[0])
        shared.navigation.openTab(checkouts[1])
        await waitUntil("tab yüklenmedi") { self.assembly.gitStore.changes[self.checkouts[1]] != nil }

        shared.navigation.closeTab(checkouts[1])

        await waitUntil("kalan tab yüklenmedi") { self.assembly.repoStore.fileTrees[self.checkouts[0]] != nil }
        await waitForLiveWatchers([checkouts[0]])
        XCTAssertNil(assembly.repoStore.fileTrees[checkouts[1]])
    }

    // MARK: - Yardımcılar

    /// Testlerin birleştirme penceresi: gerçek 150 ms yerine kısa bir bekleme.
    /// Testlerdeki geçiş patlamaları senkron olduğundan yine tek hedefe çöker.
    private static let quickSettle: @Sendable (Duration) async throws -> Void = { _ in
        try await Task.sleep(for: .milliseconds(5))
    }

    /// Dört checkout'ta birer terminal, route All Terminals; açılış
    /// yüklemeleri bittikten sonra döner (taban çizgisi).
    private func startInAllTerminals(
        sleep: (@Sendable (Duration) async throws -> Void)? = nil
    ) async throws -> [TerminalID] {
        assembly = RepoFeatureAssembly()
        assembly.build(services: registry, shared: shared)
        assembly.toolsTargetSleep = sleep ?? Self.quickSettle
        await assembly.start()
        let projects = checkouts
        shared.navigation.projectOrder = { projects }
        await shared.terminals.start()
        shared.navigation.setRoute(.content(.allTerminals))
        for path in checkouts { shared.terminals.spawn(in: path) }
        await waitUntil("terminaller store'a düşmedi") { self.shared.terminals.terminals.count == self.checkouts.count }
        let ids = try checkouts.map { path in
            try XCTUnwrap(shared.terminals.terminals.first { $0.repoPath == path }?.id)
        }
        // Spawn'ların doğurduğu hedef değişimleri otursun (bekleme hiç
        // bitmiyorsa oturacak bir şey yok).
        if sleep == nil { try await settle(on: ids[3], checkouts[3]) }
        return ids
    }

    /// Terminale odaklanır ve hedefin dosya ağacı + git durumu yüklenene dek bekler.
    private func settle(on id: TerminalID, _ path: String) async throws {
        shared.terminals.focus(id)
        await waitUntil("\(path) yüklenmedi") {
            self.assembly.repoStore.fileTrees[path] != nil && self.assembly.gitStore.changes[path] != nil
        }
    }

    private func waitForLiveWatchers(_ expected: Set<String>) async {
        let deadline = ContinuousClock.now + .milliseconds(2000)
        while ContinuousClock.now < deadline {
            if await registry.fakeRepo.liveWatchers == expected { return }
            try? await Task.sleep(for: .milliseconds(5))
        }
        let live = await registry.fakeRepo.liveWatchers
        XCTAssertEqual(live, expected, "açık izleyiciler")
    }

    private func fileTreeCalls() async -> [String] {
        await registry.fakeRepo.fileTreeCalls
    }

    private func waitForFileTreeCall(_ path: String, after before: [String]) async {
        let deadline = ContinuousClock.now + .milliseconds(2000)
        while ContinuousClock.now < deadline {
            if await fileTreeCalls().dropFirst(before.count).contains(path) { return }
            try? await Task.sleep(for: .milliseconds(5))
        }
        XCTFail("\(path) taranmadı")
    }
}
