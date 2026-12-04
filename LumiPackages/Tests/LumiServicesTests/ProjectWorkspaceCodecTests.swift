import XCTest
import LumiKit
@testable import LumiServices

final class ProjectWorkspaceCodecTests: XCTestCase {
    func testMalformedAndDuplicateRecordsAreHandled() {
        let valid: [String: Any] = ["projectPath": "/p", "path": "/w", "name": "W", "branch": "w", "scm": "git"]
        let malformed: [String: Any] = ["projectPath": "/p", "path": 4]
        let decoded = ProjectWorkspaceCodec.decodeList([valid, malformed, valid])
        XCTAssertEqual(decoded.count, 1, "codec preserves valid records, ignores malformed entries, and deduplicates paths")
        XCTAssertEqual(ProjectWorkspaceCodec.decodeList("bad").count, 0)
    }

    /// Karar 185: `Show` ile listeye alınan detached Git worktree'si boş dalla
    /// yazılır; okunurken düşerse kayıt her config okumasında kaybolurdu.
    func testDetachedGitWorktreeSurvivesRoundTrip() {
        let detached = ProjectWorkspace(projectPath: "/p", path: "/w", name: "w", branch: "", scm: .git)
        let decoded = ProjectWorkspaceCodec.decodeList(ProjectWorkspaceCodec.overlayList([detached]))
        XCTAssertEqual(decoded, [detached])
        XCTAssertTrue(decoded.first?.isDetached == true)
    }

    /// Plastic workspace'inin her zaman dalı vardır; dalsız kayıt bozuktur.
    func testPlasticRecordStillNeedsABranch() {
        let raw: [String: Any] = ["projectPath": "/p", "path": "/w", "name": "W", "branch": "", "scm": "plastic"]
        XCTAssertTrue(ProjectWorkspaceCodec.decodeList([raw]).isEmpty)
    }

    func testOverlayRoundTripsFields() {
        let record = ProjectWorkspace(projectPath: "/p", path: "/w", name: "W", branch: "feature/w", scm: .plastic)
        let decoded = ProjectWorkspaceCodec.decodeList(ProjectWorkspaceCodec.overlayList([record]))
        XCTAssertEqual(decoded, [record])
    }
}
