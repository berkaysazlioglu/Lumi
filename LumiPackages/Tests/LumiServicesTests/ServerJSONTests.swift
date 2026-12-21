import Foundation
import XCTest
@testable import LumiServices

/// Kullanıcı sunucusunun JSON'unu hoşgörüyle okuma (karar 138).
final class ServerJSONTests: XCTestCase {
    func testNumbersAndStringsAreReadEitherWay() {
        XCTAssertEqual(ServerJSON.string(42), "42")
        XCTAssertEqual(ServerJSON.string("abc"), "abc")
        XCTAssertNil(ServerJSON.string(nil))
        XCTAssertEqual(ServerJSON.int("7"), 7)
        XCTAssertEqual(ServerJSON.int(7), 7)
        XCTAssertNil(ServerJSON.int("seven"))
    }

    func testDatesAcceptFractionalAndPlainSeconds() throws {
        let plain = try XCTUnwrap(ServerJSON.date("2026-11-01T10:00:00Z"))
        let fractional = try XCTUnwrap(ServerJSON.date("2026-11-01T10:00:00.500Z"))
        XCTAssertEqual(fractional.timeIntervalSince(plain), 0.5, accuracy: 0.001)
        XCTAssertNil(ServerJSON.date("yesterday"))
    }

    func testErrorEnvelopeAcceptsObjectAndPlainString() {
        let object = ServerJSON.envelope(["error": ["code": "not_found", "message": "No such session"]])
        XCTAssertEqual(object.code, "not_found")
        XCTAssertEqual(object.message, "No such session")
        let plain = ServerJSON.envelope(["error": "Something broke"])
        XCTAssertNil(plain.code)
        XCTAssertEqual(plain.message, "Something broke")
        let none = ServerJSON.envelope(["ok": true])
        XCTAssertNil(none.code)
        XCTAssertNil(none.message)
    }
}
