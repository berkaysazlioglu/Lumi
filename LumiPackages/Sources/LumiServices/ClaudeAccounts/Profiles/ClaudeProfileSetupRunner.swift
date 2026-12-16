import Foundation
import LumiKit

/// Profil kurulumunu cooperative pool DIŞINDA, tek bir seri kuyrukta koşturur
/// (karar 86 + 190). Kurulum senkron dosya sistemi işidir; seri kuyruk aynı
/// home'a iki kurulumun aynı anda girmesini de engeller.
struct ClaudeProfileSetupRunner: Sendable {
    private static let queue = DispatchQueue(label: "com.lumi.claude-profiles", qos: .utility)

    let setup: ClaudeProfileSetup

    init(locations: ClaudeProfileLocations) {
        setup = ClaudeProfileSetup(locations: locations)
    }

    func run(accountID: String) async throws -> ClaudeProfileReport {
        try await perform { try setup.run(accountID: accountID) }
    }

    func prepareDirectory(accountID: String) async throws -> URL {
        try await perform { try setup.prepareDirectory(accountID: accountID) }
    }

    func remove(accountID: String) async throws {
        try await perform { try ClaudeProfileRemoval.remove(accountID: accountID, locations: setup.locations) }
    }

    private func perform<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            Self.queue.async {
                continuation.resume(with: Result { try work() })
            }
        }
    }
}
