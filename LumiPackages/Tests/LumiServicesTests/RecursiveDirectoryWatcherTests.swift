import XCTest
@testable import LumiServices

/// FSEvents süzgeci (karar 28 + 199): exclude'lu ve gitignore'lu dizinlerdeki
/// yazımlar tarama tetiklemez; `.git` altında yalnız depo durumunu taşıyan
/// dosyalar sinyaldir — kilitler ve fsmonitor gürültüsü Lumi'nin kendi
/// `git status`'undan doğar ve tazeleme döngüsü kurardı.
final class RecursiveDirectoryWatcherTests: XCTestCase {
    private let root = "/Users/x/proj"
    private let excluded: Set<String> = ["node_modules", "Library", "Temp"]

    private func classify(
        _ path: String,
        ignored: Set<String> = [],
        layout: GitDirectoryLayout? = nil
    ) -> FileSystemChange {
        FileSystemChangeFilter.classify(
            path: path, root: root, excludedNames: excluded, ignoredPaths: ignored, gitLayout: layout
        )
    }

    // MARK: - Çalışma ağacı

    func testEventInsideExcludedDirectoryIsNoise() {
        XCTAssertEqual(classify("/Users/x/proj/Library/ArtifactDB/data"), [])
        XCTAssertEqual(classify("/Users/x/proj/src/node_modules/pkg"), [])
        XCTAssertEqual(classify("/Users/x/proj/Temp"), [])
    }

    func testEventOnSourceFileIsWorkTreeChange() {
        XCTAssertEqual(classify("/Users/x/proj/src/main.swift"), .workTree)
        XCTAssertEqual(classify("/Users/x/proj/README.md"), .workTree)
    }

    func testRootItselfAndPathsOutsideRootRefreshEverything() {
        XCTAssertEqual(classify("/Users/x/proj"), [.workTree, .gitState], "kökün kendisi = yeniden tara bayrağı")
        XCTAssertEqual(classify("/Users/x/other/file"), [.workTree, .gitState])
    }

    func testExcludedNameOutsideRootDoesNotMatch() {
        // Kök path'inin kendi bileşenleri filtrelenmez
        XCTAssertEqual(
            FileSystemChangeFilter.classify(
                path: "/Users/x/Library/proj/file", root: "/Users/x/Library/proj", excludedNames: excluded
            ),
            .workTree
        )
    }

    func testWritesInsideGitIgnoredDirectoryAreNoise() {
        let ignored: Set<String> = ["target/", "docs/out/", ".env"]
        XCTAssertEqual(classify("/Users/x/proj/target/debug/app.o", ignored: ignored), [])
        XCTAssertEqual(classify("/Users/x/proj/docs/out/index.html", ignored: ignored), [])
        XCTAssertEqual(classify("/Users/x/proj/docs/guide.md", ignored: ignored), .workTree)
    }

    /// Ignore'lu dizinin KENDİSİ ve tek tek ignore'lu dosyalar ağaçta görünür:
    /// oluşmaları / silinmeleri ağacı değiştirir.
    func testIgnoredDirectoryItselfAndIgnoredFilesStillSignal() {
        let ignored: Set<String> = ["target/", ".env"]
        XCTAssertEqual(classify("/Users/x/proj/target", ignored: ignored), .workTree)
        XCTAssertEqual(classify("/Users/x/proj/.env", ignored: ignored), .workTree)
    }

    // MARK: - .git

    func testGitStateFilesSignalGitState() {
        for name in ["HEAD", "index", "packed-refs", "MERGE_HEAD", "FETCH_HEAD", "config"] {
            XCTAssertEqual(classify("/Users/x/proj/.git/\(name)"), .gitState, name)
        }
        XCTAssertEqual(classify("/Users/x/proj/.git/refs/heads/main"), .gitState)
        XCTAssertEqual(classify("/Users/x/proj/.git/refs/remotes/origin/feature/x"), .gitState)
        XCTAssertEqual(classify("/Users/x/proj/.git"), .gitState, "dizin düzeyinde olay: güvenli taraf")
    }

    /// Döngünün kaynağı: `git status` her çağrıda `index.lock` oluşturup siler,
    /// fsmonitor açıkken çerez dosyası yazar.
    func testLocksObjectsLogsAndFsmonitorAreNoise() {
        XCTAssertEqual(classify("/Users/x/proj/.git/index.lock"), [])
        XCTAssertEqual(classify("/Users/x/proj/.git/HEAD.lock"), [])
        XCTAssertEqual(classify("/Users/x/proj/.git/refs/heads/main.lock"), [])
        XCTAssertEqual(classify("/Users/x/proj/.git/fsmonitor--daemon/cookies/1234-5"), [])
        XCTAssertEqual(classify("/Users/x/proj/.git/objects/ab/cdef"), [])
        XCTAssertEqual(classify("/Users/x/proj/.git/logs/HEAD"), [])
        XCTAssertEqual(classify("/Users/x/proj/.git/COMMIT_EDITMSG"), [])
    }

    func testBatchUnionsBothAxes() {
        let change = FileSystemChangeFilter.classify(
            paths: ["/Users/x/proj/Library/a", "/Users/x/proj/README.md", "/Users/x/proj/.git/HEAD"],
            root: root, excludedNames: excluded
        )
        XCTAssertEqual(change, [.workTree, .gitState])
        XCTAssertEqual(
            FileSystemChangeFilter.classify(
                paths: ["/Users/x/proj/Library/a", "/Users/x/proj/.git/index.lock"], root: root, excludedNames: excluded
            ),
            []
        )
    }

    // MARK: - Bağlı worktree (git dizini checkout'un dışında)

    private let layout = GitDirectoryLayout(
        gitDirectory: "/Users/x/main/.git/worktrees/proj", commonDirectory: "/Users/x/main/.git"
    )

    func testLinkedWorktreeGitDirectorySignalsGitState() {
        XCTAssertEqual(classify("/Users/x/main/.git/worktrees/proj/HEAD", layout: layout), .gitState)
        XCTAssertEqual(classify("/Users/x/main/.git/worktrees/proj/index", layout: layout), .gitState)
        XCTAssertEqual(classify("/Users/x/main/.git/worktrees/proj/index.lock", layout: layout), [])
    }

    func testCommonDirectoryOnlySignalsSharedState() {
        XCTAssertEqual(classify("/Users/x/main/.git/refs/heads/feature", layout: layout), .gitState)
        XCTAssertEqual(classify("/Users/x/main/.git/packed-refs", layout: layout), .gitState)
        // Ana checkout'un HEAD/index'i ve başka worktree'ler bu checkout'u ilgilendirmez.
        XCTAssertEqual(classify("/Users/x/main/.git/HEAD", layout: layout), [])
        XCTAssertEqual(classify("/Users/x/main/.git/index", layout: layout), [])
        XCTAssertEqual(classify("/Users/x/main/.git/worktrees/other/HEAD", layout: layout), [])
        XCTAssertEqual(classify("/Users/x/main/.git/objects/ab/cd", layout: layout), [])
    }

    func testLayoutParsingSkipsOrdinaryRepositories() {
        XCTAssertNil(GitDirectoryLayout.parse("/Users/x/proj/.git\n/Users/x/proj/.git\n", repoPath: root))
        XCTAssertNil(GitDirectoryLayout.parse("garbage", repoPath: root))
        XCTAssertEqual(
            GitDirectoryLayout.parse("/Users/x/main/.git/worktrees/proj\n/Users/x/main/.git\n", repoPath: root),
            layout
        )
        XCTAssertEqual(layout.watchedPaths, ["/Users/x/main/.git/worktrees/proj", "/Users/x/main/.git"])
    }
}
