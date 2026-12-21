import AppKit
import SwiftTerm
import XCTest
@testable import LumiTerminal

/// Karar 206: hover taramasının önbelleği sonucu değiştirmez, yalnız aynı
/// buffer durumundaki tekrar okumaları keser — ve içerik değişince bayat kalmaz.
@MainActor
final class TerminalLinkScanCacheTests: XCTestCase {
    private var view: DropAwareTerminalView!

    /// Düz yol, URL, TUI'nin kırdığı yol (girintili devam), sağ kenara dayanan
    /// uzun satır ve boş satırlar.
    private static let screen = [
        "see Sources/LumiKit/Models/ClaudeMod.swift for the rule",
        "docs at https://example.com/a/b?c=d and README.md",
        "",
        "⏺ Read(/Users/dev/project/Sources/Lu",
        "      miKit/Detection/LinkText.swift)",
        "",
        String(repeating: "x", count: 40) + " /var/log/" + String(repeating: "y", count: 60),
        "tail.txt and more",
    ]

    override func setUp() async throws {
        view = DropAwareTerminalView(
            frame: NSRect(x: 0, y: 0, width: 800, height: 480),
            font: .monospacedSystemFont(ofSize: 13, weight: .regular)
        )
        show(Self.screen)
    }

    private func show(_ lines: [String]) {
        var out = "\u{1B}[2J"
        for (row, line) in lines.enumerated() {
            out += "\u{1B}[\(row + 1);1H" + line
        }
        view.feed(text: out)
    }

    private var terminal: Terminal { view.getTerminal() }

    private func hits(row: Int, col: Int, cache: inout TerminalLinkScanCache, reads: inout Int) -> [TerminalLinkHit] {
        let terminal = terminal
        var count = 0
        let result = TerminalLinkLocator.hits(rowCount: terminal.rows, row: row, col: col, cache: &cache) {
            count += 1
            return TerminalLinkLocator.rowText(in: terminal, row: $0)
        }
        reads += count
        return result
    }

    func testCachedScanMatchesFreshScanInEveryCell() {
        let terminal = terminal
        var cache = TerminalLinkScanCache()
        var reads = 0
        var found = 0
        for row in 0..<Self.screen.count + 1 {
            for col in 0..<terminal.cols {
                let fresh = TerminalLinkLocator.hits(rowCount: terminal.rows, row: row, col: col) {
                    TerminalLinkLocator.rowText(in: terminal, row: $0)
                }
                let cached = hits(row: row, col: col, cache: &cache, reads: &reads)
                XCTAssertEqual(cached, fresh, "satır \(row), sütun \(col)")
                found += cached.count
            }
        }
        XCTAssertGreaterThan(found, 0, "ekranda aday bulunmalı")
    }

    func testFixtureProducesTheExpectedKindsOfCandidates() {
        var cache = TerminalLinkScanCache()
        var reads = 0
        XCTAssertTrue(hits(row: 0, col: 10, cache: &cache, reads: &reads)
            .contains { $0.text == "Sources/LumiKit/Models/ClaudeMod.swift" })
        XCTAssertTrue(hits(row: 1, col: 12, cache: &cache, reads: &reads)
            .contains { $0.text.hasPrefix("https://example.com/a/b") && !$0.requiresExistence })
        // Kırılmış yol: iki satıra yayılan aday, alt satırdaki hücreden de bulunur.
        let wrapped = "/Users/dev/project/Sources/LumiKit/Detection/LinkText.swift"
        XCTAssertTrue(hits(row: 3, col: 12, cache: &cache, reads: &reads).contains { $0.text == wrapped })
        XCTAssertTrue(hits(row: 4, col: 10, cache: &cache, reads: &reads).contains { $0.text == wrapped && $0.spans.count == 2 })
    }

    func testSweepingARowAgainReadsNothing() {
        var cache = TerminalLinkScanCache()
        var reads = 0
        for col in 0..<terminal.cols { _ = hits(row: 4, col: col, cache: &cache, reads: &reads) }
        XCTAssertGreaterThan(reads, 0)
        XCTAssertGreaterThan(cache.cachedRowCount, 1)

        var again = 0
        for col in 0..<terminal.cols { _ = hits(row: 4, col: col, cache: &cache, reads: &again) }
        XCTAssertEqual(again, 0, "aynı buffer durumunda satırlar yeniden okunmaz")
    }

    func testBlankCellReadsOnlyItsOwnRow() {
        var cache = TerminalLinkScanCache()
        var reads = 0
        XCTAssertTrue(hits(row: 0, col: terminal.cols - 2, cache: &cache, reads: &reads).isEmpty)
        XCTAssertTrue(hits(row: 2, col: 5, cache: &cache, reads: &reads).isEmpty)
        XCTAssertEqual(reads, 2, "boş hücrede komşu satırlar okunmaz")
    }

    func testPreparingForAnotherBufferStateEmptiesTheCache() {
        var cache = TerminalLinkScanCache()
        var reads = 0
        let key = TerminalLinkScanCache.Key(generation: 1, yDisp: 0, cols: 100, rows: 30, isAlternateBuffer: false)
        cache.prepare(for: key)
        _ = hits(row: 0, col: 10, cache: &cache, reads: &reads)
        XCTAssertGreaterThan(cache.cachedRowCount, 0)

        cache.prepare(for: key)
        XCTAssertGreaterThan(cache.cachedRowCount, 0, "aynı durum önbelleği korur")

        cache.prepare(for: TerminalLinkScanCache.Key(generation: 2, yDisp: 0, cols: 100, rows: 30, isAlternateBuffer: false))
        XCTAssertEqual(cache.cachedRowCount, 0)
    }

    // MARK: - View: bayat sonuç yok

    private func useDisk(_ paths: Set<String>) {
        view.linkPathCache = TerminalLinkPathCache(probe: { paths.contains($0) }, runsInline: true)
    }

    /// İçerik, çağıran hiçbir şey bildirmeden değişir (doğrudan besleme, ekran
    /// güncellemesi henüz koşmadı): sorgu yeni içeriği görür.
    func testQueryAfterAnUnannouncedFeedSeesTheNewContent() {
        useDisk(["/tmp/first.txt", "/tmp/second.txt"])
        show(["/tmp/first.txt"])
        let cell = TerminalLinkHitTest.Cell(col: 3, row: 0)
        XCTAssertEqual(view.link(atCell: cell)?.text, "/tmp/first.txt")

        show(["/tmp/second.txt"])
        XCTAssertEqual(view.link(atCell: cell)?.text, "/tmp/second.txt")
    }

    /// Ekran güncellemesi koştuktan (kirli aralık sıfırlandıktan) sonra da.
    func testQueryAfterTheDisplayUpdateSeesTheNewContent() {
        useDisk(["/tmp/first.txt", "/tmp/second.txt"])
        show(["/tmp/first.txt"])
        let cell = TerminalLinkHitTest.Cell(col: 3, row: 0)
        XCTAssertEqual(view.link(atCell: cell)?.text, "/tmp/first.txt")

        show(["/tmp/second.txt"])
        RunLoop.main.run(until: Date().addingTimeInterval(0.12))
        XCTAssertNil(terminal.getUpdateRange(), "güncelleme kirli aralığı tüketti")
        XCTAssertEqual(view.link(atCell: cell)?.text, "/tmp/second.txt")
    }

    func testRepeatedQueriesOnUnchangedContentKeepOneGeneration() {
        useDisk(["/tmp/first.txt"])
        show(["/tmp/first.txt"])
        RunLoop.main.run(until: Date().addingTimeInterval(0.12))
        _ = view.link(atCell: TerminalLinkHitTest.Cell(col: 3, row: 0))
        let generation = view.bufferGeneration

        for col in 0..<20 { _ = view.link(atCell: TerminalLinkHitTest.Cell(col: col, row: 0)) }

        XCTAssertEqual(view.bufferGeneration, generation)
        XCTAssertNotNil(view.linkScan.key)
    }
}
