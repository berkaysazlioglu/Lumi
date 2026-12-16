import Foundation
import LumiKit

/// `claude --version` çıktısı (karar 190): hesap başına config dizini ancak
/// Keychain'i dizine göre kapsayan sürümlerde (2.1+) yalıtılmıştır. Daha eski
/// bir CLI özel dizin verilse de düz servise — kullanıcının kendi oturumuna —
/// yazar/okur; Lumi böyle bir kurulumda yönetilen hesap eklemez ve seçmez.
struct ClaudeCLIVersion: Sendable, Equatable, Comparable {
    let major: Int
    let minor: Int
    let patch: Int

    /// `2.1.348 (Claude Code)` → 2.1.348. Tanınmayan çıktı → `nil`.
    static func parse(_ output: String) -> ClaudeCLIVersion? {
        guard let match = output.range(of: #"\d+\.\d+(\.\d+)?"#, options: .regularExpression) else { return nil }
        let parts = output[match].split(separator: ".").compactMap { Int($0) }
        guard parts.count >= 2 else { return nil }
        return ClaudeCLIVersion(major: parts[0], minor: parts[1], patch: parts.count > 2 ? parts[2] : 0)
    }

    var supportsScopedCredentials: Bool {
        let minimum = ClaudeAuthLocations.minimumScopedVersion
        return (major, minor) >= (minimum.major, minimum.minor)
    }

    var description: String { "\(major).\(minor).\(patch)" }

    static func < (lhs: Self, rhs: Self) -> Bool {
        (lhs.major, lhs.minor, lhs.patch) < (rhs.major, rhs.minor, rhs.patch)
    }

    static let probeTimeout: TimeInterval = 15

    /// Sürümü okur; okunamazsa `nil` (bilinmiyor — login sonrası doğrulama
    /// yine korur).
    static func probe(
        binary: String, runner: any EnvironmentProcessRunning, environment: [String: String]
    ) async -> ClaudeCLIVersion? {
        guard let output = await runner.run(
            binary, arguments: ["--version"], environment: environment, timeout: probeTimeout
        ), output.exitCode == 0 else { return nil }
        return parse(output.stdout)
    }

    static func unsupportedDetail(_ version: ClaudeCLIVersion) -> String {
        let minimum = ClaudeAuthLocations.minimumScopedVersion
        return "Claude Code \(version.description) keeps every login in one Keychain item, so "
            + "separate accounts would overwrite your own login. Update Claude Code to "
            + "\(minimum.major).\(minimum.minor) or newer."
    }
}
