import AppKit
import LumiKit
import LumiTestSupport
import SwiftUI
import XCTest
@testable import LumiState
@testable import LumiUI

/// Hover zemini çizilen satırın her noktası tıklanabilir olmalı.
///
/// Satırların iç boşluğu `Button`'ın dışında kaldığında zemin aydınlanıyor ama
/// tık yalnız yazının hizasında çalışıyordu. Test gerçek satırı ekran dışı bir
/// pencerede çizer ve 1pt arayla sentetik tık gönderir.
@MainActor
final class RowHitAreaTests: XCTestCase {
    private var fixture: ShellContextFixture!
    private var clicks = 0

    private static let width: CGFloat = 320
    /// Source Control başlığı + mesaj alanı + üç satırlık liste sığar.
    private static let panelHeight: CGFloat = 400
    private static let project = Repo(name: "alpha", path: "/r/alpha", isGitRepo: true, source: .standalone)

    override func setUp() async throws {
        _ = NSApplication.shared
        let repos = FakeRepoService()
        await repos.setRepos([Self.project])
        fixture = await ShellContextFixture.make(repo: repos)
        await fixture.context.repos.reload()
        // Ekransız koşucuda pencere olay dağıtmayabilir: tamamı düğme olan bir
        // görünüm bile tık almıyorsa satırlar hakkında bir şey söylenemez.
        let control = await sweep(x: 10) {
            Button { self.clicks += 1 } label: { Color.red.frame(height: 4) }.buttonStyle(.plain)
        }
        try XCTSkipUnless(control == "####", "sentetik tıklar bu ortamda pencereye ulaşmıyor")
    }

    override func tearDown() async throws {
        fixture?.stop()
        fixture = nil
    }

    // MARK: - Projects paneli

    func testCheckoutRowOpensFromItsWholeHoverArea() async {
        let navigation = fixture.context.navigation
        let row = await sweep(x: 150, prepare: { navigation.setRoute(AllTerminalsRoute.route) },
                              isHit: { navigation.activeRepoPath == Self.project.path }) {
            CheckoutRow(checkout: .original(Self.project))
        }
        // Kartın kendi dikey payı (ajan satırlarını saran 2pt) satırın dışındadır.
        let inset = String(repeating: ".", count: Int(Theme.Spacing.xxs))
        XCTAssertTrue(row.hasPrefix(inset) && row.hasSuffix(inset), row)
        assertFullyClickable(String(row.dropFirst(inset.count).dropLast(inset.count)))
    }

    func testProjectTitleTogglesFromItsWholeRow() async {
        fixture.context.workspaces.updateSidebarProjects([Self.project.path])
        let layout = fixture.context.layout
        var before = false
        let panel = await sweep(x: 100, height: 200,
                                prepare: { before = layout.isSidebarProjectCollapsed(Self.project.path) },
                                isHit: { layout.isSidebarProjectCollapsed(Self.project.path) != before }) {
            ProjectsPanel()
        }
        assertSingleBand(panel, height: Theme.Spacing.xxl + Theme.Spacing.xxs * 2)
    }

    // MARK: - Ortak sidebar satırları (yerel + uzak ağaç)

    func testSharedAgentAndLocationRowsSelectFromTheirWholeHoverArea() async {
        assertFullyClickable(await sweep(x: 4) {
            SidebarAgentRow(state: .done, provider: .claude, title: "Agent", isSelected: true, lastActivityAt: nil) {
                self.clicks += 1
            }
        })
        assertFullyClickable(await sweep(x: 4) {
            SidebarLocationRow(label: "~/Desktop", help: "", accessibilityLabel: "Desktop", action: { self.clicks += 1 })
        })
    }

    /// Bölüm başlığı ile aksesuarı birbirinin tıkını yutmaz: düğmenin üstü
    /// yalnız düğmeye, solu ve sağındaki ok yalnız başlığa gider.
    func testSidebarSectionHeaderAndItsAccessoryKeepTheirOwnClicks() async {
        var accessoryClicks = 0
        func header() -> some View {
            SidebarSectionHeader(systemImage: "tray", title: "Remote", isCollapsed: false, help: "",
                                 accessibilityLabel: "Remote", onToggle: { self.clicks += 1 }) {
                Button { accessoryClicks += 1 } label: { Color.red.frame(width: 20, height: 20) }.buttonStyle(.plain)
            }
        }
        for x in [CGFloat(2), 150, Self.width - 4] {
            assertFullyClickable(await sweep(x: x) { header() })
        }
        XCTAssertEqual(accessoryClicks, 0)

        let overAccessory = await sweep(x: Self.width - 36) { header() }
        XCTAssertEqual(overAccessory, String(repeating: ".", count: accessoryClicks))
        XCTAssertGreaterThan(accessoryClicks, 0)
    }

    /// Birincil eylemi olmayan checkout satırında yalnız aksesuar tık alır.
    func testCheckoutRowWithoutActionLeavesClicksToItsAccessory() async {
        func row() -> some View {
            SidebarCheckoutRow(systemImage: "house", title: "main", help: "", accessibilityLabel: "main", action: nil) { _ in
                Button { self.clicks += 1 } label: { Color.red.frame(width: 20, height: 20) }.buttonStyle(.plain)
            }
        }
        let title = await sweep(x: 60) { row() }
        XCTAssertFalse(title.isEmpty)
        XCTAssertFalse(title.contains("#"), title)
        assertSingleBand(await sweep(x: Self.width - 16) { row() }, height: 20)
    }

    /// Hub satırı ok ve durum kolonları dahil tek düğmedir; yapacağı iş yokken tık almaz.
    func testHubHeaderActsFromItsWholeRow() async {
        let hub = RemoteSample.build
        func header(action: (() -> Void)?) -> some View {
            RemoteHubHeader(name: hub.name, isDirect: false, status: RemoteHubStatus(hub: hub, link: .connected),
                            isCollapsed: false, help: "", action: action, showMenu: {})
        }
        for x in [CGFloat(2), 160, Self.width - 60, Self.width - 4] {
            assertFullyClickable(await sweep(x: x) { header { self.clicks += 1 } })
        }
        let idle = await sweep(x: 160) { header(action: nil) }
        XCTAssertFalse(idle.contains("#"), idle)
    }

    /// Hub'lar panelin en altındadır ve panelin içinde de tam satır yüksekliğinde tıklanır.
    func testHubRowsLiveInTheProjectsPanel() async throws {
        fixture.context.workspaces.updateSidebarProjects([Self.project.path])
        let store = fixture.context.remoteController, layout = fixture.context.layout
        fixture.remoteController.emit(.hubsChanged([RemoteSample.build]))
        fixture.remoteController.emitConnected(RemoteSample.build.id, RemoteHubSnapshot())
        while store.snapshots.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
        let panel = await sweep(x: 100, height: 260, prepare: { layout.setRemoteHubCollapsed("build", false) },
                                isHit: { layout.isRemoteHubCollapsed("build") }) {
            ProjectsPanel()
        }
        assertSingleBand(panel, height: SidebarHeaderMetrics.rowHeight)
    }

    // MARK: - Sağ panel

    func testSourceControlFileRowsHaveNoDeadStrips() async throws {
        let changes = ["a.md", "b.md", "c.md"].map { GitFileChange(path: $0, status: .untracked) }
        let service = FakeGitService()
        await service.setStatus(changes)
        let git = await ShellContextFixture.make(git: service)
        defer { git.stop() }
        await git.context.git.loadChanges(Self.project.path)
        let panel = SourceControlView(repoPath: Self.project.path)

        // Liste, `Changes` başlığının bittiği yerde başlar. Tarama listeyle
        // sınırlıdır: mesaj alanı tıkta kendi fare döngüsüne girer.
        let layout = git.context.layout
        let header = await sweep(x: Theme.Spacing.xs, height: Self.panelHeight, shell: git.context, prepare: {
            if layout.isSourceControlChangesCollapsed { layout.toggleSourceControlChangesCollapsed() }
        }, isHit: { layout.isSourceControlChangesCollapsed }) { panel }
        let top = try XCTUnwrap(header.lastIndex(of: "#"), header).utf16Offset(in: header) + 1
        let list = top..<(top + Int(Theme.Row.compact) * changes.count)

        let store = git.context.git
        var before: Set<String>?
        assertFullyClickable(await sweep(
            x: Theme.Spacing.xs, height: Self.panelHeight, points: list, shell: git.context,
            prepare: { before = store.selectedFiles[Self.project.path] },
            isHit: { store.selectedFiles[Self.project.path] != before }
        ) { panel })

        let viewer = git.context.fileViewer
        assertFullyClickable(await sweep(
            x: 200, height: Self.panelHeight, points: list, shell: git.context,
            prepare: { viewer.close() }, isHit: { viewer.isPresented }
        ) { panel })
    }

    func testAgentHistoryRowTogglesFromItsWholeHoverArea() async {
        let entry = AgentHistoryEntry(
            provider: .claude, sessionID: "a", title: "Fix the thing", preview: "hello",
            updatedAt: Date(), logPath: "/tmp/a"
        )
        assertFullyClickable(await sweep(x: 60) {
            AgentHistorySessionRow(
                entry: entry, isExpanded: false, isMenuPresented: .constant(false), menuItems: { [] },
                actions: .init(toggle: { self.clicks += 1 }, resume: {}, copyCommand: {}, revealPath: { _ in }, export: {})
            )
        })
    }

    /// Başlığın boşluğu da açıp kapatır; sağdaki düğme başlığın yüksekliğini
    /// ve sağ kenarını doldurur, kaçan tık başlığı kapatmaz.
    func testSectionHeaderTogglesFromItsWholeAreaExceptTrailing() async {
        var trailingClicks = 0
        func header() -> some View {
            SectionHeader(title: "Changes", disclosure: .leading, contentPadding: Theme.Spacing.md,
                          onToggle: { self.clicks += 1 }) {
                Button { trailingClicks += 1 } label: {
                    Color.red.frame(width: 40).frame(maxHeight: .infinity)
                }
                .buttonStyle(.plain)
            }
        }
        for x in [CGFloat(2), 40, 200, Self.width - 42] {
            assertFullyClickable(await sweep(x: x) { header() })
        }
        XCTAssertEqual(trailingClicks, 0)

        let overTrailing = await sweep(x: Self.width - 2) { header() }
        XCTAssertEqual(overTrailing, String(repeating: ".", count: trailingClicks))
        XCTAssertGreaterThan(trailingClicks, 0)
    }

    // MARK: - Listeler ve popover'lar

    func testFavoriteFileRowOpensFromItsWholeHoverArea() async {
        assertFullyClickable(await sweep(x: 150) {
            FavoriteFileRow(path: "Sources/App/Main.swift", isMissing: false, action: { self.clicks += 1 }) { Self.accessory }
        })
    }

    func testPastedImageRowInsertsFromItsWholeHoverArea() async {
        assertFullyClickable(await sweep(x: 150) {
            PastedImageRow(image: ClaudePastedImage(number: 1, path: "/tmp/none/1.png"), action: { self.clicks += 1 }) {
                Self.accessory
            }
        })
    }

    func testResourceSessionRowNavigatesFromItsWholeHoverArea() async {
        let session = ResourceUsageStore.SessionRow(id: TerminalID(), title: "Session", status: .working, metrics: nil)
        assertFullyClickable(await sweep(x: 60) {
            ResourceSessionRow(session: session, onNavigate: { self.clicks += 1 }, onKill: {})
        })
    }

    func testAccountCardSelectsFromItsWholeArea() async {
        assertFullyClickable(await sweep(x: 60) {
            ClaudeAccountRow(title: "a@b.c", subtitle: "Pro", isActive: false, action: { self.clicks += 1 })
        })
        // Etiketten yüksek bir düğme kartı büyütse de boşluk kalmaz.
        assertFullyClickable(await sweep(x: 60) {
            ClaudeAccountRow(title: "a@b.c", isActive: false, action: { self.clicks += 1 }) { Self.accessory }
        })
    }

    // MARK: - Yardımcılar

    private static var accessory: some View { Color.red.frame(width: 24, height: 24) }

    private func assertFullyClickable(_ row: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(row.isEmpty, file: file, line: line)
        XCTAssertFalse(row.contains { $0 != "#" }, "tıklanmayan ya da çift sayılan nokta: \(row)", file: file, line: line)
    }

    /// Büyük bir görünümün içindeki satır(lar): tek kesintisiz şerit, tam satır yüksekliği.
    private func assertSingleBand(_ map: String, height: CGFloat, file: StaticString = #filePath, line: UInt = #line) {
        let bands = map.split(separator: ".")
        XCTAssertEqual(bands.count, 1, map, file: file, line: line)
        XCTAssertEqual(bands.first.map { CGFloat($0.count) }, height, map, file: file, line: line)
    }

    /// `x` sütununda yukarıdan aşağı 1pt arayla tıklar. Her nokta bir karakter:
    /// `#` eylem bir kez çalıştı, `.` çalışmadı, `2`… birden çok çalıştı.
    /// `height` verilmezse görünüm kendi yüksekliğindedir; `points` taramayı
    /// görünümün bir dilimiyle sınırlar.
    private func sweep(
        x: CGFloat, height fixedHeight: CGFloat? = nil, points: Range<Int>? = nil, shell: ShellContext? = nil,
        prepare: () -> Void = {}, isHit: (() -> Bool)? = nil,
        @ViewBuilder _ content: () -> some View
    ) async -> String {
        let host = NSHostingView(rootView: content()
            .frame(width: Self.width, height: fixedHeight)
            .fixedSize(horizontal: false, vertical: fixedHeight == nil)
            .environment(\.shell, shell ?? fixture.context))
        let height = fixedHeight ?? host.fittingSize.height
        let window = NSWindow(
            contentRect: NSRect(x: -4000, y: -4000, width: Self.width, height: height),
            styleMask: [.borderless], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFrontRegardless()
        defer { window.close() }
        try? await Task.sleep(for: .milliseconds(100))

        var map = ""
        for point in points ?? 0..<Int(height) {
            prepare()
            clicks = 0
            click(NSPoint(x: x, y: height - CGFloat(point) - 0.5), in: window)
            try? await Task.sleep(for: .milliseconds(5))
            let count = isHit.map { $0() ? 1 : 0 } ?? clicks
            map += count == 0 ? "." : count == 1 ? "#" : "\(count)"
        }
        return map
    }

    private func click(_ point: NSPoint, in window: NSWindow) {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard let event = NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
            ) else { continue }
            window.sendEvent(event)
        }
    }
}
