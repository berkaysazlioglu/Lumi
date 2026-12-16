import Foundation
import LumiKit
import XCTest
@testable import LumiServices

/// Karar 189: Codex onay hakemi rollout'tan (Orca `readApprovalsReviewer`).
final class CodexApprovalsReviewerReaderTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("lumi-reviewer-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func rollout(_ lines: [String]) throws -> String {
        let url = directory.appendingPathComponent("rollout.jsonl")
        try (lines.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
        return url.path
    }

    private func turnContext(_ reviewer: String) -> String {
        #"{"type":"turn_context","payload":{"turn_id":"t","approvals_reviewer":"\#(reviewer)"}}"#
    }

    func testLatestEvidenceWins() throws {
        let settings = #"{"type":"event_msg","payload":{"type":"thread_settings_applied","thread_settings":{"approvals_reviewer":"user"}}}"#
        XCTAssertTrue(CodexApprovalsReviewerReader.isAutoReviewed(transcriptPath: try rollout([
            turnContext("user"), #"{"type":"response_item"}"#, turnContext("auto_review"),
        ])))
        XCTAssertFalse(CodexApprovalsReviewerReader.isAutoReviewed(transcriptPath: try rollout([
            turnContext("auto_review"), settings,
        ])))
    }

    func testLegacyGuardianSpellingCountsAsAutoReview() throws {
        XCTAssertTrue(CodexApprovalsReviewerReader.isAutoReviewed(transcriptPath: try rollout([turnContext("guardian_subagent")])))
    }

    func testMissingFileOrEvidenceMeansAHumanDecides() throws {
        XCTAssertFalse(CodexApprovalsReviewerReader.isAutoReviewed(transcriptPath: directory.appendingPathComponent("none").path))
        XCTAssertFalse(CodexApprovalsReviewerReader.isAutoReviewed(transcriptPath: try rollout([#"{"type":"response_item"}"#])))
    }

    func testEnrichOnlyTouchesCodexPermissionRequests() throws {
        let path = try rollout([turnContext("auto_review")])
        let terminal = TerminalID()
        let request = AgentHookEvent(provider: .codex, terminalID: terminal, kind: .permissionRequest, transcriptPath: path)
        XCTAssertTrue(CodexApprovalsReviewerReader.enrich(request).isApprovalAutoReviewed)
        let stop = AgentHookEvent(provider: .codex, terminalID: terminal, kind: .stop, transcriptPath: path)
        XCTAssertFalse(CodexApprovalsReviewerReader.enrich(stop).isApprovalAutoReviewed)
        let claude = AgentHookEvent(provider: .claude, terminalID: terminal, kind: .permissionRequest, transcriptPath: path)
        XCTAssertFalse(CodexApprovalsReviewerReader.enrich(claude).isApprovalAutoReviewed)
    }
}
