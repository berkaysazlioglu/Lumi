import XCTest
@testable import LumiKit

/// Karar 152: prompt kütüphanesinin saf değer tipleri.
final class PromptModelsTests: XCTestCase {
    // MARK: - PromptModelLabel

    func testModelLabelDropsClaudePrefixAndDateSuffix() {
        XCTAssertEqual(PromptModelLabel.label(for: "claude-opus-5-5"), "opus-5-5")
        XCTAssertEqual(PromptModelLabel.label(for: "claude-haiku-4-5-20251001"), "haiku-4-5")
        XCTAssertEqual(PromptModelLabel.label(for: "claude-sonnet-4-5"), "sonnet-4-5")
    }

    func testModelLabelUnknownForNilOrEmpty() {
        XCTAssertEqual(PromptModelLabel.label(for: nil), PromptModelLabel.unknown)
        XCTAssertEqual(PromptModelLabel.label(for: ""), "unknown")
        XCTAssertEqual(PromptModelLabel.label(for: "   "), "unknown")
    }

    func testModelLabelLeavesNonClaudeIDsUnchanged() {
        XCTAssertEqual(PromptModelLabel.label(for: "gpt-5"), "gpt-5")
        XCTAssertEqual(PromptModelLabel.label(for: "deepseek-chat"), "deepseek-chat")
    }

    func testRecordModelLabelAndHistoryID() {
        let id = PromptRecord.historyID(sessionID: "s1", timestampMilliseconds: 1_700_000_000_123)
        XCTAssertEqual(id, "h:s1:1700000000123")
        XCTAssertEqual(PromptRecord.historyID(sessionID: nil, timestampMilliseconds: 5), "h::5")
        let record = PromptRecord(id: id, text: "x", date: Date(), cwd: "/a", project: "a", model: "claude-opus-5-5")
        XCTAssertTrue(record.isFromHistory)
        XCTAssertEqual(record.modelLabel, "opus-5-5")
        XCTAssertFalse(PromptRecord(id: "uuid-1", text: "x", date: Date(), cwd: "", project: "").isFromHistory)
    }

    // MARK: - PromptTagRules

    func testSanitizedTrimsDropsEmptyAndDedupesCaseInsensitivelyKeepingFirst() {
        let tags = [
            PromptTag(id: "1", name: "  bug-fix  ", detail: "  hata  "),
            PromptTag(id: "2", name: "   "),
            PromptTag(id: "3", name: "BUG-FIX", detail: "ikinci"),
            PromptTag(id: "4", name: "refactor"),
        ]
        let result = PromptTagRules.sanitized(tags)
        XCTAssertEqual(result, [
            PromptTag(id: "1", name: "bug-fix", detail: "hata"),
            PromptTag(id: "4", name: "refactor", detail: ""),
        ])
    }

    func testSanitizedCapsCountAndNameLength() {
        let many = (0..<20).map { PromptTag(id: "\($0)", name: "tag-\($0)") }
        let capped = PromptTagRules.sanitized(many)
        XCTAssertEqual(capped.count, PromptTagRules.maximumCount)
        XCTAssertEqual(capped.map(\.id), (0..<15).map { "\($0)" })

        let long = PromptTagRules.sanitized([PromptTag(name: String(repeating: "a", count: 50))])
        XCTAssertEqual(long.first?.name.count, PromptTagRules.maximumNameLength)
    }

    // MARK: - PromptFilter

    private func record(
        _ id: String,
        text: String = "metin",
        project: String = "Lumi",
        model: String? = "claude-opus-5-5",
        tags: [String]? = nil
    ) -> PromptRecord {
        PromptRecord(id: id, text: text, date: Date(), cwd: "/x", project: project, model: model, tags: tags)
    }

    func testEmptyFilterIsInactiveAndPassesEverything() {
        let filter = PromptFilter(query: "   ")
        XCTAssertFalse(filter.isActive)
        let records = [record("a"), record("b")]
        XCTAssertEqual(filter.apply(to: records), records)
    }

    func testIsActiveForEachCriterion() {
        XCTAssertTrue(PromptFilter(query: "x").isActive)
        XCTAssertTrue(PromptFilter(project: "Lumi").isActive)
        XCTAssertTrue(PromptFilter(model: "opus-5-5").isActive)
        XCTAssertTrue(PromptFilter(tag: .untagged).isActive)
    }

    func testQueryIsCaseAndDiacriticInsensitive() {
        XCTAssertTrue(PromptFilter(query: "LOGIN").matches(record("a", text: "fix the login screen")))
        XCTAssertTrue(PromptFilter(query: "cafe").matches(record("b", text: "Café menüsü")))
        XCTAssertTrue(PromptFilter(query: "DÜZELT").matches(record("c", text: "bunu duzelt")))
        XCTAssertFalse(PromptFilter(query: "yok").matches(record("d", text: "bunu duzelt")))
    }

    func testProjectAndModelLabelFilters() {
        let lumi = record("a", project: "Lumi", model: "claude-haiku-4-5-20251001")
        let other = record("b", project: "Orca", model: nil)
        XCTAssertEqual(PromptFilter(project: "Lumi").apply(to: [lumi, other]), [lumi])
        XCTAssertEqual(PromptFilter(model: "haiku-4-5").apply(to: [lumi, other]), [lumi])
        XCTAssertEqual(PromptFilter(model: PromptModelLabel.unknown).apply(to: [lumi, other]), [other])
    }

    func testTagSelections() {
        let never = record("never", tags: nil)
        let none = record("none", tags: [])
        let bug = record("bug", tags: ["bug-fix", "ui"])
        let all = [never, none, bug]
        XCTAssertEqual(PromptFilter(tag: .untagged).apply(to: all), [never, none])
        XCTAssertEqual(PromptFilter(tag: .tag("ui")).apply(to: all), [bug])
        XCTAssertEqual(PromptFilter(tag: .tag("yok")).apply(to: all), [])
    }

    func testCriteriaCombine() {
        let match = record("a", text: "Login ekranı", project: "Lumi", tags: ["ui"])
        let wrongProject = record("b", text: "Login ekranı", project: "Orca", tags: ["ui"])
        let wrongText = record("c", text: "Ayarlar", project: "Lumi", tags: ["ui"])
        let wrongTag = record("d", text: "login", project: "Lumi", tags: ["bug"])
        let filter = PromptFilter(query: "login", project: "Lumi", model: "opus-5-5", tag: .tag("ui"))
        XCTAssertEqual(filter.apply(to: [match, wrongProject, wrongText, wrongTag]), [match])
    }

    // MARK: - PromptProjectResolver

    func testKnownRootLongestPrefixWins() {
        var resolver = PromptProjectResolver(
            roots: [
                PromptProjectRoot(path: "/w/Lumi", name: "Lumi"),
                PromptProjectRoot(path: "/w/Lumi/vendor/Orca/", name: "Orca"),
            ],
            managedWorkspaceRoot: nil,
            hasVCSMarker: { _ in false }
        )
        XCTAssertEqual(resolver.project(for: "/w/Lumi/LumiPackages"), "Lumi")
        XCTAssertEqual(resolver.project(for: "/w/Lumi"), "Lumi")
        XCTAssertEqual(resolver.project(for: "/w/Lumi/vendor/Orca/src"), "Orca")
        // Önek eşleşmesi yol sınırına bakar: `/w/LumiX` Lumi değildir.
        XCTAssertEqual(resolver.project(for: "/w/LumiX"), "LumiX")
    }

    func testManagedWorkspaceRootGivesProjectSegment() {
        var resolver = PromptProjectResolver(
            roots: [], managedWorkspaceRoot: "/Users/me/lumi/workspaces", hasVCSMarker: { _ in false }
        )
        XCTAssertEqual(resolver.project(for: "/Users/me/lumi/workspaces/Game/feature-x"), "Game")
        XCTAssertEqual(resolver.project(for: "/Users/me/lumi/workspaces/Game/feature-x/Assets"), "Game")
    }

    func testNearestVCSMarkerAncestorWins() {
        var resolver = PromptProjectResolver(
            roots: [], managedWorkspaceRoot: nil, hasVCSMarker: { $0 == "/w/Lumi" }
        )
        XCTAssertEqual(resolver.project(for: "/w/Lumi/LumiPackages/Sources"), "Lumi")
    }

    func testFallsBackToLastPathComponentAndUnknown() {
        var resolver = PromptProjectResolver(roots: [], managedWorkspaceRoot: nil, hasVCSMarker: { _ in false })
        XCTAssertEqual(resolver.project(for: "/tmp/scratch/"), "scratch")
        XCTAssertEqual(resolver.project(for: ""), "unknown")
    }

    func testResultIsCachedPerDirectory() {
        final class Counter: @unchecked Sendable { var calls = 0 }
        let counter = Counter()
        var resolver = PromptProjectResolver(roots: [], managedWorkspaceRoot: nil) { _ in
            counter.calls += 1
            return false
        }
        XCTAssertEqual(resolver.project(for: "/a/b/c"), "c")
        let first = counter.calls
        XCTAssertGreaterThan(first, 0)
        XCTAssertEqual(resolver.project(for: "/a/b/c"), "c")
        XCTAssertEqual(resolver.project(for: "/a/b/c/"), "c")
        XCTAssertEqual(counter.calls, first)
    }
}
