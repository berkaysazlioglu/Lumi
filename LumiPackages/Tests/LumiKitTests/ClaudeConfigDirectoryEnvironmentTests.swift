import LumiKit
import XCTest

/// Karar 190 — `CLAUDE_CONFIG_DIR` enjeksiyonu kullanıcının kendi değerini
/// kaybettirmez; Lumi'nin enjekte ettiği değer "kullanıcınınki" sayılmaz.
final class ClaudeConfigDirectoryEnvironmentTests: XCTestCase {
    private typealias Env = ClaudeConfigDirectoryEnvironment

    func testManagedAccountIsInjectedWithMarkers() {
        let env = Env.applying("/p/home", to: ["PATH": "/bin"])
        XCTAssertEqual(env[Env.variable], "/p/home")
        XCTAssertEqual(env[Env.injectedMarker], "/p/home")
        XCTAssertNil(env[Env.userValueMarker])
        XCTAssertEqual(env["PATH"], "/bin")
    }

    func testSystemDefaultKeepsTheUsersOwnValue() {
        XCTAssertEqual(Env.applying(nil, to: [Env.variable: "/mine"])[Env.variable], "/mine")
        XCTAssertNil(Env.applying(nil, to: [:])[Env.variable])
    }

    /// Lumi bir Lumi terminalinden başlatılırsa miras aldığı değer bir hesabın home'udur.
    func testAValueLumiInjectedIsNotMistakenForTheUsersOwn() {
        let inherited = Env.applying("/p/home", to: [Env.variable: "/mine"])
        XCTAssertEqual(inherited[Env.userValueMarker], "/mine")
        XCTAssertEqual(Env.userConfigDirectory(in: inherited), "/mine")
        let restored = Env.applying(nil, to: inherited)
        XCTAssertEqual(restored[Env.variable], "/mine")
        XCTAssertNil(restored[Env.injectedMarker])

        let noUserValue = Env.applying(nil, to: Env.applying("/p/home", to: [:]))
        XCTAssertNil(noUserValue[Env.variable], "System default'ta hesabın home'u sızmaz")
    }

    func testSwitchingBetweenAccountsNeverChainsHomes() {
        let first = Env.applying("/a/home", to: [Env.variable: "/mine"])
        let second = Env.applying("/b/home", to: first)
        XCTAssertEqual(second[Env.variable], "/b/home")
        XCTAssertEqual(second[Env.userValueMarker], "/mine")
    }
}
