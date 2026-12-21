import Foundation
import LumiKit

/// `git` CLI çağrı katmanı (refactor 3.10): argv + cwd + timeout + sessiz-hata
/// politikası. `ProcessRunning` üstünde durur; parse ve iş mantığı içermez.
public struct GitCommandRunner: Sendable {
    public static let gitExecutable = "/usr/bin/git"
    public static let commandTimeout: TimeInterval = 20
    /// Karar 199: Lumi arka planda okur — `git status` / `git diff` index'i
    /// fırsatçı olarak tazeleyip `.git/index.lock` yazmasın. O yazım hem
    /// Lumi'nin kendi dosya izleyicisini tetikliyor (sonsuz tazeleme döngüsü)
    /// hem de kullanıcının terminaldeki git komutuyla kilit yarışına giriyordu.
    /// Zorunlu kilitler (`add`, `commit`) etkilenmez.
    public static let globalArguments = ["--no-optional-locks"]

    private let runner: any ProcessRunning
    private let executable: String
    private let timeout: TimeInterval

    public init(
        runner: any ProcessRunning = SystemProcessRunner(),
        executable: String = GitCommandRunner.gitExecutable,
        timeout: TimeInterval = GitCommandRunner.commandTimeout
    ) {
        self.runner = runner
        self.executable = executable
        self.timeout = timeout
    }

    /// `timeout` verilmezse varsayılan (liste okumaları). Hook koşturan
    /// komutlar (`commit`) kendi süresini verir.
    public func run(
        _ arguments: [String],
        in repoPath: String,
        input: Data? = nil,
        timeout: TimeInterval? = nil
    ) async -> ProcessOutput? {
        await runner.run(
            executable,
            arguments: Self.globalArguments + arguments,
            currentDirectory: repoPath,
            standardInput: input,
            timeout: timeout ?? self.timeout
        )
    }

    public func runRaw(_ arguments: [String], in repoPath: String) async -> RawProcessOutput? {
        await runner.runRaw(
            executable,
            arguments: Self.globalArguments + arguments,
            currentDirectory: repoPath,
            timeout: timeout
        )
    }

    /// "Boş ve sessiz" parite: UI'ya hata sızdırılmaz ama iz bırakılır.
    /// Git olmayan dizin BEKLENEN durumdur (paneller boş ve sessiz) — her tab
    /// değişiminde log gürültüsü üretmez.
    public func logQuietFailure(_ operation: String, _ output: ProcessOutput?) {
        if let output, output.stderr.contains("not a git repository") { return }
        // Karar 84: git'in stderr'i satır sonuyla biter; kırpılmazsa her kayıt
        // İKİ satır olur (mesaj + boş satır) ve teşhis log'u iki katına çıkar.
        let detail = output.map {
            let stderr = $0.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            return "exit \($0.exitCode): \(stderr.prefix(200))"
        } ?? "timeout/launch failure"
        fputs("[lumi-git] \(operation) başarısız (sessiz): \(detail)\n", stderr)
    }
}
