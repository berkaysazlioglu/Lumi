import Foundation
import LumiKit

/// Model kayıtlarının env dosyalarını okur/yazar/siler (karar 177).
///
/// - Kayıtlar `~/.claude/lumi-models/*.env`'dir; karar 54'ün
///   `~/.claude/deepseek.env`'i de olduğu yerde bir kayıt olarak okunur ve
///   düzenlenir — taşınmaz, elle `source` eden kurulumlar bozulmaz.
/// - Yazım atomiktir ve izin 0600'e çekilir (dosya bir sır taşır).
/// - Silme yalnız bu iki konumdaki dosyalarda çalışır.
public actor CustomModelService: CustomModelServicing {
    private let directory: URL
    private let legacyDeepSeekFile: URL
    private var fileManager: FileManager { .default }

    public init(homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser) {
        directory = homeDirectory.appendingPathComponent(CustomModelEnvironment.directoryPath, isDirectory: true)
        legacyDeepSeekFile = homeDirectory.appendingPathComponent(CustomModelEnvironment.legacyDeepSeekPath)
    }

    public func list() async -> [CustomModel] {
        let files = (try? fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        // Yol `save`'deki gibi kurulur: kayıt kimliği yoldur ve dizin listesi
        // symlink'leri çözülmüş verebilir (`/var` → `/private/var`).
        let candidates = files
            .filter { $0.pathExtension == CustomModelEnvironment.fileExtension }
            .map { directory.appendingPathComponent($0.lastPathComponent) }
            + [legacyDeepSeekFile]
        return candidates.compactMap { read($0) }.sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    public func save(_ definition: CustomModelDefinition, replacing envFilePath: String?) async throws -> CustomModel {
        var definition = definition
        definition.name = definition.name.trimmingCharacters(in: .whitespaces)
        definition.apiKey = definition.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let target = try envFilePath.map(managedFile) ?? newFile(for: definition.name)
        if let problem = CustomModelEnvironment.problem(with: definition) {
            throw LumiError.configIOFailed(file: target.path, detail: problem)
        }
        do {
            try fileManager.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(CustomModelEnvironment.fileContents(definition).utf8).write(to: target, options: .atomic)
            try fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
        } catch {
            throw LumiError.configIOFailed(file: target.path, detail: error.localizedDescription)
        }
        return CustomModel(envFilePath: target.path, definition: definition)
    }

    public func delete(envFilePath: String) async throws {
        let file = try managedFile(envFilePath)
        guard fileManager.fileExists(atPath: file.path) else { return }
        do {
            try fileManager.removeItem(at: file)
        } catch {
            throw LumiError.configIOFailed(file: file.path, detail: error.localizedDescription)
        }
    }

    // MARK: - Yardımcılar

    private func read(_ file: URL) -> CustomModel? {
        guard let contents = try? String(contentsOf: file, encoding: .utf8),
              let definition = CustomModelEnvironment.parse(contents, fallbackName: fallbackName(for: file))
        else { return nil }
        return CustomModel(envFilePath: file.path, definition: definition)
    }

    private func fallbackName(for file: URL) -> String {
        file == legacyDeepSeekFile ? "DeepSeek" : file.deletingPathExtension().lastPathComponent
    }

    /// Yalnız Lumi'nin konumlarındaki dosyalar yazılır/silinir.
    private func managedFile(_ path: String) throws -> URL {
        let file = URL(fileURLWithPath: path).standardizedFileURL
        let inDirectory = file.deletingLastPathComponent().standardizedFileURL.path == directory.standardizedFileURL.path
            && file.pathExtension == CustomModelEnvironment.fileExtension
        guard inDirectory || file.path == legacyDeepSeekFile.standardizedFileURL.path else {
            throw LumiError.configIOFailed(file: path, detail: "not a Lumi model file")
        }
        return file
    }

    private func newFile(for name: String) -> URL {
        let slug = CustomModelEnvironment.slug(for: name)
        var candidate = directory.appendingPathComponent("\(slug).\(CustomModelEnvironment.fileExtension)")
        var counter = 2
        while fileManager.fileExists(atPath: candidate.path) {
            candidate = directory.appendingPathComponent("\(slug)-\(counter).\(CustomModelEnvironment.fileExtension)")
            counter += 1
        }
        return candidate
    }
}
