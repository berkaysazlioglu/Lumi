import XCTest
@testable import LumiUI

/// Sol panel dialoglarının metinleri: silme sürerken buton ne olduğunu söyler.
@MainActor
final class SidebarDialogTests: XCTestCase {
    func testDeleteWorkspaceButtonTitleFollowsState() {
        XCTAssertEqual(DeleteWorkspaceDialogOverlay.confirmTitle(isDeleting: false, canForce: false), "Delete")
        XCTAssertEqual(DeleteWorkspaceDialogOverlay.confirmTitle(isDeleting: false, canForce: true), "Force Delete")
        XCTAssertEqual(DeleteWorkspaceDialogOverlay.confirmTitle(isDeleting: true, canForce: true), "Deleting…")
    }
}
