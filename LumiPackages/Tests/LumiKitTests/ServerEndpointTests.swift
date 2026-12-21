import XCTest
@testable import LumiKit

/// Kullanıcının kendi sunucusunun adresi (karar 138): https zorunlu, düz http
/// yalnız loopback'te.
final class ServerEndpointTests: XCTestCase {
    func testEndpointRequiresHTTPSExceptLoopback() {
        XCTAssertEqual(try ServerEndpoint.normalize(" my-app.herokuapp.com/ ").get().absoluteString, "https://my-app.herokuapp.com")
        XCTAssertEqual(try ServerEndpoint.normalize("http://localhost:3000").get().absoluteString, "http://localhost:3000")
        XCTAssertEqual(try ServerEndpoint.normalize("http://127.0.0.1:8080/").get().absoluteString, "http://127.0.0.1:8080")
        XCTAssertEqual(ServerEndpoint.normalize("http://example.com"), .failure(.insecure))
        XCTAssertEqual(ServerEndpoint.normalize("   "), .failure(.empty))
        XCTAssertEqual(ServerEndpoint.normalize("ftp://example.com"), .failure(.invalid))
    }
}
