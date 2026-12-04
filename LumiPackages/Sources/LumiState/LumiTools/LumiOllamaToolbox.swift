import Foundation
import LumiKit

/// `LumiOllamaTools`'un yürütücüsü (karar 182): Settings ▸ Agent ▸ Ollama'nın
/// formsuz hâli, aynı `OllamaStore` üzerinden — indirme store'da yaşar,
/// bitince karar 178'in kuralıyla kayıt doğar. Sormak (`refresh`) Ollama'yı
/// başlatmaz; başlatan yalnız `ollama_start` ve `ollama_download`'dır.
/// `ollama_install` var olan kurulumu (uygulama ya da CLI) gösterir, yalnız
/// hiçbiri yoksa store'un kurulumunu başlatır (karar 184).
@MainActor
public final class LumiOllamaToolbox: MCPToolHandling {
    /// Ollama model adı: harf/rakamla başlar; `.` `_` `-` `:` `/` içerebilir.
    static let maxModelNameLength = 200
    private static let modelNameCharacters = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "._-:/"))

    private let models: CustomModelStore
    private var ollama: OllamaStore { models.ollama }

    public init(models: CustomModelStore) {
        self.models = models
    }

    public func call(name: String, arguments: Data) async -> MCPToolResult {
        let args = LumiToolSupport.arguments(arguments)
        do {
            switch name {
            case LumiOllamaTools.status: return await status()
            case LumiOllamaTools.install: return await install()
            case LumiOllamaTools.start: return try await start()
            case LumiOllamaTools.download: return try await download(args)
            case LumiOllamaTools.cancelDownload: return try cancelDownload(args)
            case LumiOllamaTools.unload: return try await unload(args)
            case LumiOllamaTools.delete: return try await delete(args)
            default: return .failure("Unknown tool \(name).")
            }
        } catch let failure as LumiToolFailure {
            return .failure(failure.message)
        } catch {
            return .failure(error.localizedDescription)
        }
    }

    // MARK: - ollama_status

    private func status() async -> MCPToolResult {
        await ollama.refresh()
        var payload: [String: Any] = [
            "memory": Self.size(ollama.physicalMemoryBytes),
            "suggested": OllamaCatalogEntry.qwen.map(suggestion),
        ]
        switch ollama.status {
        case .running(let version):
            payload["state"] = "running"
            payload["version"] = version
        case .stopped(let installation?):
            payload["state"] = "stopped"
            payload["installation"] = ["kind": installation.kind.rawValue, "path": installation.path]
            payload["note"] = "ollama_start starts it; ollama_download starts it too."
        case .stopped(nil), .unknown:
            payload["state"] = ollama.isInstalling ? "installing" : "not-installed"
            if !ollama.isInstalling { payload["note"] = Self.notInstalled }
        }
        if let progress = ollama.installProgress { payload["installing"] = Self.installRow(progress) }
        if let failure = ollama.installFailure { payload["installFailure"] = failure }
        if ollama.status.isRunning {
            payload["downloaded"] = ollama.installed.map { model -> [String: Any] in
                var row: [String: Any] = ["name": model.name, "size": Self.size(model.sizeBytes)]
                row["record"] = models.ollamaRecord(for: model.name)?.name ?? "none — ollama_download adds one"
                return row
            }
            payload["inMemory"] = ollama.loaded.map { ["name": $0.name, "size": Self.size($0.sizeBytes)] }
        }
        if !ollama.downloadOrder.isEmpty {
            payload["downloading"] = ollama.downloadOrder.map { name -> [String: Any] in
                var row: [String: Any] = ["name": name]
                guard let progress = ollama.downloads[name] else { return row }
                row["status"] = progress.status
                if let fraction = progress.fraction { row["percent"] = Int(fraction * 100) }
                if progress.totalBytes > 0 {
                    row["of"] = Self.size(progress.totalBytes)
                }
                return row
            }
        }
        if !ollama.failedDownloads.isEmpty { payload["failedDownloads"] = ollama.failedDownloads }
        return MCPToolResult(text: LumiToolFormat.json(payload))
    }

    private func suggestion(_ entry: OllamaCatalogEntry) -> [String: Any] {
        var row: [String: Any] = [
            "tag": entry.tag,
            "title": entry.title,
            "summary": entry.summary,
            "download": Self.size(entry.downloadBytes),
        ]
        if ollama.isInstalled(entry.tag) { row["downloaded"] = true }
        if ollama.exceedsMemory(entry.downloadBytes) { row["warning"] = Self.memoryWarning }
        return row
    }

    private static func installRow(_ progress: OllamaInstallProgress) -> [String: Any] {
        var row: [String: Any] = ["stage": progress.stage.rawValue]
        if let fraction = progress.fraction {
            row["percent"] = Int(fraction * 100)
            row["of"] = size(progress.totalBytes)
        }
        return row
    }

    // MARK: - ollama_install

    private func install() async -> MCPToolResult {
        await ollama.refresh()
        if case .running(let version) = ollama.status {
            return MCPToolResult(text: "Ollama \(version) is already running; nothing to install.")
        }
        if let installation = ollama.status.installation {
            return MCPToolResult(text: "Ollama is already installed: \(installation.summary). Lumi uses it — "
                + "nothing was installed. ollama_start starts it.")
        }
        if ollama.isInstalling {
            return MCPToolResult(text: "Ollama is already being installed. Follow it with ollama_status.")
        }
        ollama.install()
        return MCPToolResult(text: "Installing the official Ollama.app from Ollama's GitHub releases. It continues "
            + "in Lumi; follow it with ollama_status (`installing`, then `installFailure` if it fails). When it "
            + "is done, ollama_download downloads a model and starts Ollama.")
    }

    // MARK: - ollama_start

    private func start() async throws -> MCPToolResult {
        await ollama.refresh()
        if case .running(let version) = ollama.status { return MCPToolResult(text: "Ollama \(version) is already running.") }
        try requireInstalled()
        try await ollama.startServer()
        guard case .running(let version) = ollama.status else {
            throw LumiToolFailure("Ollama is still starting. Check again with ollama_status in a few seconds.")
        }
        return MCPToolResult(text: "Ollama \(version) is running.")
    }

    // MARK: - ollama_download / ollama_cancel_download

    private func download(_ args: [String: Any]) async throws -> MCPToolResult {
        let model = try Self.modelName(args)
        await ollama.refresh()
        try requireInstalled()
        await models.load()
        if let active = downloading(model) {
            return MCPToolResult(text: "\(active) is already downloading. Follow it with ollama_status.")
        }
        if ollama.isInstalled(model) {
            await models.addOllamaRecord(for: model)
            let record = models.ollamaRecord(for: model)?.name ?? model
            return MCPToolResult(text: "\(model) is already downloaded. Open it with "
                + "start_terminal(kind: \"custom\", custom_model: \"\(record)\").")
        }
        ollama.download(model)
        let entry = OllamaCatalogEntry.qwen.first { OllamaStore.sameModel($0.tag, model) }
        var text = "Downloading \(model)"
        if let entry { text += " (\(Self.size(entry.downloadBytes)))" }
        text += ". It continues in Lumi; follow it with ollama_status. When it finishes Lumi adds a model "
            + "record (\"\(entry?.title ?? model)\") that start_terminal(kind: \"custom\") opens."
        if let entry, ollama.exceedsMemory(entry.downloadBytes) {
            text += " Warning: \(Self.memoryWarning); it may run slowly."
        }
        return MCPToolResult(text: text)
    }

    private func cancelDownload(_ args: [String: Any]) throws -> MCPToolResult {
        let model = try LumiToolSupport.requiredString(args, "model")
        guard let active = downloading(model) else {
            let list = ollama.downloadOrder.isEmpty ? "nothing is downloading" : "downloading: "
                + ollama.downloadOrder.joined(separator: ", ")
            throw LumiToolFailure("\(model) is not downloading (\(list)).")
        }
        ollama.cancelDownload(active)
        return MCPToolResult(text: "Stopping the download of \(active). Ollama keeps what was downloaded; "
            + "ollama_download resumes it.")
    }

    private func downloading(_ model: String) -> String? {
        ollama.downloadOrder.first { OllamaStore.sameModel($0, model) }
    }

    // MARK: - ollama_unload / ollama_delete

    private func unload(_ args: [String: Any]) async throws -> MCPToolResult {
        let model = try LumiToolSupport.requiredString(args, "model")
        await ollama.refresh()
        guard ollama.status.isRunning else { throw LumiToolFailure("Ollama is not running, so nothing is in memory.") }
        guard let loaded = ollama.loaded.first(where: { OllamaStore.sameModel($0.name, model) }) else {
            throw LumiToolFailure("\(model) is not in memory. In memory: \(Self.list(ollama.loaded.map(\.name))).")
        }
        try await ollama.unloadModel(loaded.name)
        return MCPToolResult(text: "Unloaded \(loaded.name); \(Self.size(loaded.sizeBytes)) of memory is free. "
            + "It loads again on its next request.")
    }

    private func delete(_ args: [String: Any]) async throws -> MCPToolResult {
        let model = try LumiToolSupport.requiredString(args, "model")
        await ollama.refresh()
        guard ollama.status.isRunning else {
            throw LumiToolFailure("Ollama is not running; deleting needs it. Call ollama_start first.")
        }
        guard let installed = ollama.installed.first(where: { OllamaStore.sameModel($0.name, model) }) else {
            throw LumiToolFailure("\(model) is not downloaded. Downloaded: \(Self.list(ollama.installed.map(\.name))).")
        }
        let records = models.models
            .filter { $0.definition.isLocalOllama && OllamaStore.sameModel($0.definition.model, installed.name) }
            .map(\.name)
        try await ollama.deleteModel(installed.name)
        var text = "Deleted \(installed.name); \(Self.size(installed.sizeBytes)) of disk is free."
        if !records.isEmpty { text += " Removed model records: \(records.joined(separator: ", "))." }
        return MCPToolResult(text: text)
    }

    // MARK: - Yardımcılar

    private static let memoryWarning = "larger than \(Int(OllamaStore.memoryWarningRatio * 100))% of this Mac's memory"

    private static let notInstalled = """
        Ollama is not installed (no Ollama.app and no ollama CLI found). ollama_install installs the official \
        app — only when the user asked for it; or get it from \(OllamaStatus.downloadPageURL.absoluteString).
        """

    private func requireInstalled() throws {
        guard ollama.status.isMissing else { return }
        if ollama.isInstalling {
            throw LumiToolFailure("Ollama is still being installed. Follow it with ollama_status.")
        }
        throw LumiToolFailure(Self.notInstalled)
    }

    static func modelName(_ args: [String: Any]) throws -> String {
        let name = try LumiToolSupport.requiredString(args, "model")
        let isValid = name.count <= maxModelNameLength
            && name.unicodeScalars.allSatisfy { $0.isASCII && modelNameCharacters.contains($0) }
            && name.first.map { $0.isLetter || $0.isNumber } == true
        guard isValid else {
            throw LumiToolFailure("\"\(name)\" is not an Ollama model name (letters, digits and . _ - : / only), e.g. qwen3.8:27b.")
        }
        return name
    }

    private static func list(_ names: [String]) -> String {
        names.isEmpty ? "nothing" : names.joined(separator: ", ")
    }

    private static func size(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
