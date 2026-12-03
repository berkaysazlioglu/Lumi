import Foundation
import LumiKit

/// Araç sunucusunun uç dosyası (karar 179): Lumi dışındaki yerel bir istemcinin
/// (ör. kullanıcının kendi launchd ajanı) bu açılışın adresini ve token'ını
/// bulduğu tek yer. Dosya `0600` ile doğar — aynı kullanıcı dışında kimse
/// okuyamaz — ve Lumi kapanırken silinir. `pid` bayat dosyayı (Lumi çöktüyse)
/// ayırt etmek içindir.
public enum LumiToolsEndpointFile {
    public static func write(_ endpoint: LumiToolsEndpoint, to file: URL, pid: Int32 = ProcessInfo.processInfo.processIdentifier) throws {
        let body: [String: Any] = ["url": endpoint.url, "token": endpoint.token, "port": Int(endpoint.port), "pid": Int(pid)]
        let data = try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Geçici dosya baştan 0600 açılır (token hiçbir an başkasına okunur
        // olmaz), sonra yerine taşınır.
        let temp = file.appendingPathExtension("tmp")
        try? FileManager.default.removeItem(at: temp)
        let fd = open(temp.path, O_WRONLY | O_CREAT | O_TRUNC, 0o600)
        guard fd >= 0 else { throw CocoaError(.fileWriteNoPermission, userInfo: [NSFilePathErrorKey: temp.path]) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        try handle.write(contentsOf: data)
        try handle.close()
        _ = try FileManager.default.replaceItemAt(file, withItemAt: temp)
    }

    public static func remove(_ file: URL) {
        try? FileManager.default.removeItem(at: file)
    }
}
