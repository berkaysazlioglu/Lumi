import Foundation
import LumiKit

/// Bir hesabın profil home'unu kurar ya da tazeler (karar 190; Orca
/// `claude-profile-setup.ts` + `claude-profile-provisioning.ts`).
///
/// Sıra: yol/sahiplik doğrulaması → home oluşturma → geçmiş linkleri →
/// paylaşılan dizin/dosyalar → `settings.json` → `.claude.json` → işaret.
/// **İşaret EN SON yazılır:** yarıda kalan kurulum işaretsiz kalır, hesap
/// "hazır" sayılmaz ve bir sonraki denemede baştan yapılır. Adımların
/// hataları kurulumu kesmez (uyarı olur); yalnız sahiplik/yol reddi keser —
/// o hâlde hiçbir şey yazılmamıştır.
///
/// Senkron dosya sistemi işidir; çağıran cooperative pool'u bloklamamak için
/// ayrı bir kuyrukta koşturur (karar 86, `ClaudeProfileSetupRunner`).
struct ClaudeProfileSetup: Sendable {
    static let memoryImport = Data("@~/.claude/CLAUDE.md\n".utf8)

    let locations: ClaudeProfileLocations

    /// Sahiplik reddinde fırlatır (hiçbir şey yazılmadan); diğer sorunlar rapora girer.
    func run(accountID: String) throws -> ClaudeProfileReport {
        let home = try prepareDirectory(accountID: accountID)
        guard let record = locations.settingsRecord(accountID) else {
            throw ClaudeProfileLocations.refusal("invalid account id")
        }
        var report = ClaudeProfileReport()
        let defaultHome = locations.defaultHome
        try? FileManager.default.createDirectory(
            at: defaultHome, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]
        )
        ClaudeProfileHistory.share(profileHome: home, defaultHome: defaultHome, report: &report)
        provisionEntries(home: home, defaultHome: defaultHome, report: &report)
        report.run("settings.json") {
            try ClaudeProfileSettings.sync(
                source: defaultHome.appendingPathComponent("settings.json"),
                target: home.appendingPathComponent("settings.json"),
                record: record
            )
        }
        report.run(ClaudeProfileLocations.stateFileName) {
            try ClaudeProfileState.sync(
                source: locations.defaultStateFile,
                target: home.appendingPathComponent(ClaudeProfileLocations.stateFileName)
            )
        }
        try writeMarker(accountID: accountID)
        return report
    }

    /// Yol + sahiplik kapısı; home'u (0700) oluşturur. İşaret başka bir hesaba
    /// aitse REDDEDER — yanlış hesabın klasörüne asla dokunulmaz.
    func prepareDirectory(accountID: String) throws -> URL {
        let home = try locations.validate(accountID)
        if let marker = locations.marker(accountID), ClaudeProfileFiles.exists(marker) {
            guard !ClaudeProfileFiles.isSymbolicLink(marker),
                  ClaudeProfileFiles.readObject(marker).value?["accountId"] as? String == accountID else {
                throw ClaudeProfileLocations.refusal("the account folder belongs to another account")
            }
        }
        if ClaudeProfileFiles.exists(home), !ClaudeProfileFiles.isDirectory(home) {
            throw ClaudeProfileLocations.refusal("the account home is not a directory")
        }
        for url in [locations.root, home.deletingLastPathComponent(), home] {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
        }
        // Oluşturma sırasında araya bir link girmediğini yeniden doğrula.
        return try locations.validate(accountID)
    }

    private func provisionEntries(home: URL, defaultHome: URL, report: inout ClaudeProfileReport) {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: defaultHome.path)) ?? []
        for name in names.sorted() where ClaudeProfileSharing.isSharedEntry(name) {
            let source = defaultHome.appendingPathComponent(name)
            let target = home.appendingPathComponent(name)
            report.run(name) {
                // Link verilmiş girdiler hedef türüne göre paylaşılır.
                var isDirectory: ObjCBool = false
                guard FileManager.default.fileExists(atPath: source.path, isDirectory: &isDirectory) else {
                    return .absent
                }
                if isDirectory.boolValue {
                    return try ClaudeProfileSharing.linkDirectory(source: source, target: target)
                }
                guard !ClaudeProfileSharing.isUnsharedFile(name) else { return .absent }
                if name == "CLAUDE.md", locations.defaultHomeIsStandard {
                    // Claude üst dizinin belleğini zaten yüklüyor; kopya çift yüklerdi.
                    return try ClaudeProfileSharing.copyFile(source: source, target: target) { _ in Self.memoryImport }
                }
                return try ClaudeProfileSharing.copyFile(source: source, target: target)
            }
        }
    }

    private func writeMarker(accountID: String) throws {
        guard let marker = locations.marker(accountID) else { return }
        if locations.isPrepared(accountID) { return }
        let object: [String: Any] = ["version": 1, "accountId": accountID]
        try ClaudeProfileFiles.writeAtomically(try ClaudeProfileFiles.encode(object), to: marker, mode: 0o600)
    }
}
