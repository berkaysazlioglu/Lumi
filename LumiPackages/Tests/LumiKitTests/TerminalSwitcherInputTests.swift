import XCTest
@testable import LumiKit

/// Karar 161: ⌃Tab değiştiricisinin tuş eşlemesi.
final class TerminalSwitcherInputTests: XCTestCase {
    private typealias Input = TerminalSwitcherInput
    private typealias Key = TerminalSwitcherInput.KeyCode

    func testControlTabCyclesAndShiftReverses() {
        XCTAssertEqual(Input.keyDown(keyCode: Key.tab, modifiers: .init(control: true), isActive: false), .cycle(reverse: false))
        XCTAssertEqual(
            Input.keyDown(keyCode: Key.tab, modifiers: .init(control: true, shift: true), isActive: true),
            .cycle(reverse: true)
        )
    }

    func testOtherTabCombinationsPassThrough() {
        XCTAssertNil(Input.keyDown(keyCode: Key.tab, modifiers: .init(), isActive: false), "düz Tab terminale gider")
        XCTAssertNil(Input.keyDown(keyCode: Key.tab, modifiers: .init(control: true, command: true), isActive: false))
        XCTAssertNil(Input.keyDown(keyCode: Key.tab, modifiers: .init(control: true, option: true), isActive: false))
    }

    func testKeysWhileActive() {
        XCTAssertEqual(Input.keyDown(keyCode: Key.escape, modifiers: .init(control: true), isActive: true), .cancel)
        XCTAssertEqual(Input.keyDown(keyCode: Key.returnKey, modifiers: .init(control: true), isActive: true), .commit)
        XCTAssertEqual(Input.keyDown(keyCode: Key.left, modifiers: .init(control: true), isActive: true), .move(-1))
        XCTAssertEqual(Input.keyDown(keyCode: Key.down, modifiers: .init(control: true), isActive: true), .move(1))
        XCTAssertEqual(Input.keyDown(keyCode: 0, modifiers: .init(control: true), isActive: true), .swallow)
    }

    func testKeysWhileInactivePassThrough() {
        XCTAssertNil(Input.keyDown(keyCode: Key.escape, modifiers: .init(), isActive: false))
        XCTAssertNil(Input.keyDown(keyCode: Key.left, modifiers: .init(control: true), isActive: false))
    }

    func testReleasingControlCommitsOnlyWhileActive() {
        XCTAssertEqual(Input.modifiersChanged(.init(), isActive: true), .commit)
        XCTAssertEqual(Input.modifiersChanged(.init(shift: true), isActive: true), .commit)
        XCTAssertNil(Input.modifiersChanged(.init(control: true), isActive: true))
        XCTAssertNil(Input.modifiersChanged(.init(), isActive: false))
    }
}
