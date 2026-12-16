import CryptoKit
import Foundation
import LumiKit

/// `settings.json`'ın üç yönlü senkronu (karar 190; Orca
/// `claude-profile-settings.ts`).
///
/// Varsayılan home'da SON SENKRONDAN BERİ değişen her üst düzey anahtar
/// profile uygulanır; değişmeyenler profilde kalır — Claude'un o hesapta
/// kendisinin kaydettiği ayarlar (`/model` gibi) bir sonraki tazelemede
/// silinmez. Kayıt değerleri değil yalnız özetleri tutar (ayarlardaki proxy
/// anahtarları ikinci kez diske yazılmasın). Auth'a ait anahtarlar ve auth env
/// değişkenleri HİÇBİR yönde paylaşılmaz: bir hesabın girişi diğerine cevap
/// vermez. Lumi'nin hook girdileri (`hooks`, karar 45) bu yolla profillere iner.
enum ClaudeProfileSettings {
    static let privateKeys: Set<String> = [
        "apiKeyHelper", "awsAuthRefresh", "awsCredentialExport", "forceLoginMethod", "forceLoginOrgUUID",
    ]

    static func isPrivateEnvEntry(_ name: String, _ value: Any) -> Bool {
        let upper = name.uppercased()
        if ClaudeAuthEnvironment.conflictingKeys.contains(upper) { return true }
        return upper == "ANTHROPIC_CUSTOM_HEADERS" && isAuthLikeHeaders(value as? String)
    }

    static func isAuthLikeHeaders(_ value: String?) -> Bool {
        guard let value else { return false }
        return value.range(of: "authorization|x-api-key|api-key|bearer", options: [.regularExpression, .caseInsensitive]) != nil
    }

    // MARK: - Seçim

    /// Varsayılan ayarların paylaşılan kısmı.
    static func shared(_ source: [String: Any]) -> [String: Any] {
        var result: [String: Any] = [:]
        for (key, value) in source where !privateKeys.contains(key) {
            guard key == "env", let env = value as? [String: Any] else {
                result[key] = value
                continue
            }
            let sharedEnv = env.filter { !isPrivateEnvEntry($0.key, $0.value) }
            if !sharedEnv.isEmpty || env.isEmpty { result["env"] = sharedEnv }
        }
        return result
    }

    static func privateEnv(_ value: Any?) -> [String: Any] {
        (value as? [String: Any] ?? [:]).filter { isPrivateEnvEntry($0.key, $0.value) }
    }

    static func digest(_ value: Any) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .fragmentsAllowed])) ?? Data()
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - Birleştirme (saf)

    /// - Parameters:
    ///   - defaults: varsayılan ayarların paylaşılan kısmı.
    ///   - current: profilin mevcut ayarları (`nil` = yok).
    ///   - lastSync: son senkronun özetleri (`nil` = kayıt yok).
    static func merge(
        defaults: [String: Any], current: [String: Any]?, lastSync: [String: String]?
    ) -> [String: Any] {
        guard let current else { return defaults }
        guard let lastSync else {
            // Kayıt yoksa varsayılan bütünüyle kazanır; hesabın kendi giriş anahtarları kalır.
            var settings = defaults
            for key in privateKeys where current[key] != nil { settings[key] = current[key] }
            if current["env"] != nil { applyEnv(&settings, defaults: defaults, current: current) }
            return settings
        }
        var settings = current
        let digests = defaults.mapValues(digest)
        for key in Set(digests.keys).union(lastSync.keys) where lastSync[key] != digests[key] {
            guard !privateKeys.contains(key) else { continue }
            if key == "env" {
                applyEnv(&settings, defaults: defaults, current: current)
            } else {
                settings[key] = defaults[key]
            }
        }
        return settings
    }

    /// `env`: varsayılanın paylaşılan girdileri + profilin kendi auth girdileri.
    private static func applyEnv(_ settings: inout [String: Any], defaults: [String: Any], current: [String: Any]) {
        let ownPrivate = privateEnv(current["env"])
        let privateNames = Set(ownPrivate.keys.map { $0.uppercased() })
        var env = (defaults["env"] as? [String: Any] ?? [:]).filter { !privateNames.contains($0.key.uppercased()) }
        env.merge(ownPrivate) { _, own in own }
        if env.isEmpty, defaults["env"] == nil {
            settings["env"] = nil
        } else {
            settings["env"] = env
        }
    }

    // MARK: - Dosya

    static func sync(source: URL, target: URL, record: URL) throws -> ClaudeProfileOutcome {
        if ClaudeProfileFiles.isSymbolicLink(target) { return .userOwned }
        let defaults: [String: Any]
        switch ClaudeProfileFiles.readObject(source) {
        case .absent: defaults = [:]
        case let .present(object): defaults = shared(object)
        case .unreadable: throw ClaudeProfileLocations.refusal("your Claude settings.json is unreadable")
        }
        let lastSync = ClaudeProfileFiles.readObject(record).value as? [String: String]
        let outcome = try write(defaults: defaults, lastSync: lastSync, target: target, sourceMode: source)
        let digests = defaults.mapValues(digest)
        if lastSync != digests {
            try ClaudeProfileFiles.writeAtomically(try ClaudeProfileFiles.encode(digests), to: record, mode: 0o600)
        }
        return outcome
    }

    /// Yazmadan hemen önce dosya yeniden okunur; o arada Claude kaydettiyse
    /// birleştirme bir kez daha yapılır (kaydı ezmemek için).
    private static func write(
        defaults: [String: Any], lastSync: [String: String]?, target: URL, sourceMode: URL
    ) throws -> ClaudeProfileOutcome {
        for _ in 0 ..< 3 {
            let before = ClaudeProfileFiles.readObject(target)
            if case .unreadable(nil) = before {
                throw ClaudeProfileLocations.refusal("the account's settings.json is unreadable")
            }
            let settings = merge(defaults: defaults, current: before.value, lastSync: lastSync)
            if let current = before.value, ClaudeProfileFiles.isEqual(current, settings) { return .unchanged }
            let after = ClaudeProfileFiles.readObject(target)
            guard ClaudeProfileFiles.isEqual(before.value, after.value) else { continue }
            let mode = (ClaudeProfileFiles.posixMode(sourceMode) ?? 0o600) & 0o777
            try ClaudeProfileFiles.writeAtomically(try ClaudeProfileFiles.encode(settings), to: target, mode: mode)
            return .synced
        }
        throw ClaudeProfileLocations.refusal("the account's settings.json kept changing")
    }
}
