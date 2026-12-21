import XCTest
import LumiTestSupport
@testable import LumiServices

/// Karar 199: Lumi'nin git çağrıları fırsatçı index tazelemesi yapmaz —
/// `.git/index.lock` Lumi'nin kendi dosya izleyicisini tetikliyordu.
final class GitCommandRunnerTests: XCTestCase {
    func testEveryCommandRunsWithoutOptionalLocks() async {
        let runner = FakeProcessRunner()
        let commands = GitCommandRunner(runner: runner)

        _ = await commands.run(["status", "--porcelain"], in: "/repo")
        _ = await commands.runRaw(["show", "HEAD:file"], in: "/repo")

        let lines = await runner.commandLines
        XCTAssertEqual(lines, [
            "/usr/bin/git --no-optional-locks status --porcelain",
            "/usr/bin/git --no-optional-locks show HEAD:file",
        ])
    }
}
