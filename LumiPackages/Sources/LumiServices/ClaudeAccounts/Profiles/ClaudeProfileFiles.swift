import Darwin
import Foundation
import LumiKit

/// Profil kurulumunun dosya sistemi yardımcıları (karar 190).
///
/// Bütün kontroller `lstat` ile yapılır — symlink'ler TAKİP EDİLMEZ. Yazımlar
/// atomiktir; "üzerine yazmadan yayınla" ve "üzerine yazmadan taşı" çekirdek
/// çağrılarla (`link(2)`, `renamex_np(RENAME_EXCL)`) yapılır ki eşzamanlı
/// oluşan bir kullanıcı dosyası asla ezilmesin.
enum ClaudeProfileFiles {
    /// JSON nesne okumasının üç sonucu. `unreadable` hiçbir karara temel
    /// olamaz: okunamayan dosyayı "yok" saymak, üzerine yazmaya kadar gider.
    enum ObjectRead {
        case absent
        case present([String: Any])
        /// Okundu ama nesne değil / ayrıştırılamadı (`text` dolu) ya da I/O hatası.
        case unreadable(text: String?)

        var value: [String: Any]? {
            if case let .present(object) = self { return object }
            return nil
        }
    }

    // MARK: - lstat

    static func attributes(_ url: URL) -> [FileAttributeKey: Any]? {
        try? FileManager.default.attributesOfItem(atPath: url.path)
    }

    static func exists(_ url: URL) -> Bool { attributes(url) != nil }

    static func isSymbolicLink(_ url: URL) -> Bool {
        attributes(url)?[.type] as? FileAttributeType == .typeSymbolicLink
    }

    static func isDirectory(_ url: URL) -> Bool {
        attributes(url)?[.type] as? FileAttributeType == .typeDirectory
    }

    static func isRegularFile(_ url: URL) -> Bool {
        attributes(url)?[.type] as? FileAttributeType == .typeRegular
    }

    static func posixMode(_ url: URL) -> Int? {
        (attributes(url)?[.posixPermissions] as? NSNumber)?.intValue
    }

    /// Var olan ataların symlink'leri çözülmüş mutlak yol (yol henüz yoksa da).
    static func canonicalPath(_ url: URL) -> String {
        let standardized = url.standardizedFileURL
        if exists(standardized) { return standardized.resolvingSymlinksInPath().path }
        let parent = standardized.deletingLastPathComponent()
        guard parent.path != standardized.path else { return standardized.path }
        return (canonicalPath(parent) as NSString).appendingPathComponent(standardized.lastPathComponent)
    }

    // MARK: - JSON

    static func readObject(_ url: URL) -> ObjectRead {
        guard exists(url) else { return .absent }
        guard let data = FileManager.default.contents(atPath: url.path) else { return .unreadable(text: nil) }
        let text = String(decoding: data, as: UTF8.self)
        let trimmed = text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
        guard let object = try? JSONSerialization.jsonObject(with: Data(trimmed.utf8)) as? [String: Any] else {
            return .unreadable(text: text)
        }
        return .present(object)
    }

    static func encode(_ object: [String: Any]) throws -> Data {
        var data = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
        data.append(0x0A)
        return data
    }

    /// Anahtar sırasından bağımsız eşitlik.
    static func isEqual(_ lhs: Any?, _ rhs: Any?) -> Bool {
        switch (lhs, rhs) {
        case (nil, nil): return true
        case let (left?, right?): return (left as AnyObject).isEqual(right)
        default: return false
        }
    }

    // MARK: - Yazma

    static func writeAtomically(_ data: Data, to url: URL, mode: Int) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try data.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: url.path)
    }

    /// Hedef YOKSA yazar; o arada biri oluşturduysa dokunmaz ve `false` döner.
    static func publishWithoutOverwrite(_ data: Data, to url: URL, mode: Int) throws -> Bool {
        let staged = url.deletingLastPathComponent()
            .appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString).tmp")
        try data.write(to: staged, options: .withoutOverwriting)
        defer { try? FileManager.default.removeItem(at: staged) }
        try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: staged.path)
        guard Darwin.link(staged.path, url.path) == 0 else {
            if errno == EEXIST { return false }
            throw posixError("link", url)
        }
        return true
    }

    /// Hedef YOKSA taşır (atomik); hedef varsa dokunmaz ve `false` döner.
    static func moveWithoutOverwrite(from source: URL, to destination: URL) throws -> Bool {
        guard renamex_np(source.path, destination.path, UInt32(RENAME_EXCL)) == 0 else {
            if errno == EEXIST || errno == ENOTEMPTY { return false }
            throw posixError("rename", destination)
        }
        return true
    }

    /// Symlink'i (hedefini takip etmeden) kaldırır.
    static func unlink(_ url: URL) throws {
        guard Darwin.unlink(url.path) == 0 || errno == ENOENT else { throw posixError("unlink", url) }
    }

    static func posixError(_ operation: String, _ url: URL) -> LumiError {
        let detail = String(cString: strerror(errno))
        return LumiError.claudeAccountFailed(
            operation: "profile", detail: "\(operation) \(url.lastPathComponent): \(detail)"
        )
    }
}
