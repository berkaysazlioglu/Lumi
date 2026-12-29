import Foundation
import LumiKit

/// Telefon chat'inin görselleri (karar 222). Üç komut:
/// - `read_image` — oturumun transkriptindeki bir görsel,
/// - `upload_image` — mesaja eklenecek görsel; henüz hiçbir şey yazılmaz,
/// - `send_message` — yüklenen görseller + metin, sonucu bildirilen tek gönderim.
///
/// Relay bu komutları tanımaz, `command` / `command_result` olarak geçirir.
@MainActor
final class RemoteChatImages {
    enum Action: String { case readImage = "read_image", uploadImage = "upload_image", sendMessage = "send_message" }

    enum Failure {
        static let sessionNotFound = "session_not_found"
        static let imageNotFound = "image_not_found"
        static let imageTooLarge = "image_too_large"
        static let invalidImage = "invalid_image"
        /// Hiçbir şey yazılmadı.
        static let agentNotRunning = "agent_not_running"
        static let screenBusy = "screen_busy"
        /// Görseller ya da metin kutuda duruyor ama gönderilmedi.
        static let notSubmitted = "not_submitted"
    }

    /// Claude yolu okuyup `[Image #N]` ekine çevirene, metni sindirene kadar (karar 192).
    static let settle: Duration = .milliseconds(500)
    static let maxImages = 5

    private let terminal: any TerminalServicing
    private let chatSource: any ChatTranscriptSourcing
    private let locator: any TranscriptLocating
    private let scheduler: any KeystrokeScheduling
    private let screens: (any TerminalScreenReading)?
    private let directory: URL

    init(terminal: any TerminalServicing, chatSource: any ChatTranscriptSourcing, locator: any TranscriptLocating,
         scheduler: any KeystrokeScheduling, screens: (any TerminalScreenReading)?,
         directory: URL = RemotePastedImages.defaultDirectory) {
        self.terminal = terminal
        self.chatSource = chatSource
        self.locator = locator
        self.scheduler = scheduler
        self.screens = screens
        self.directory = directory
    }

    func handle(_ action: Action, _ payload: [String: Any]) async -> CommandResult {
        let commandId = payload["commandId"] as? String
        guard let raw = (payload["sessionId"] as? String).flatMap(UUID.init(uuidString:)),
              let meta = terminal.terminals.first(where: { $0.id.raw == raw }) else {
            return .failure(commandId, Failure.sessionNotFound)
        }
        switch action {
        case .readImage:
            return await read(payload["imageId"] as? String ?? "", meta, commandId)
        case .uploadImage:
            return upload(payload, commandId)
        case .sendMessage:
            let names = payload["images"] as? [String] ?? []
            let error = await send(payload["text"] as? String ?? "", images: names, to: meta)
            return error.map { .failure(commandId, $0) } ?? .ok(commandId)
        }
    }

    private func read(_ imageID: String, _ meta: TerminalMeta, _ commandId: String?) async -> CommandResult {
        // Chat aboneliğiyle aynı oturum seçimi (karar 80).
        guard let sessionID = meta.claudeSessionID ?? locator.locate(repoPath: meta.repoPath),
              let data = await chatSource.image(sessionID: sessionID, repoPath: meta.repoPath, imageID: imageID),
              let image = await Task.detached(priority: .userInitiated, operation: { RemoteImageEncoder.encode(data) }).value
        else { return .failure(commandId, Failure.imageNotFound) }
        var result = CommandResult.ok(commandId)
        result.data = ["image": image.data.base64EncodedString(), "ext": image.ext]
        return result
    }

    private func upload(_ payload: [String: Any], _ commandId: String?) -> CommandResult {
        do {
            let (data, format) = try RemotePastedImages.validate(
                base64: payload["data"] as? String, ext: payload["ext"] as? String)
            let file = try RemotePastedImages.storeFile(data, format: format, directory: directory)
            var result = CommandResult.ok(commandId)
            result.data = ["name": file.lastPathComponent]
            return result
        } catch RemotePastedImages.Failure.tooLarge {
            return .failure(commandId, Failure.imageTooLarge)
        } catch RemotePastedImages.Failure.invalidImage {
            return .failure(commandId, Failure.invalidImage)
        } catch {
            return .failure(commandId, error.localizedDescription)
        }
    }

    /// Görsel yolları, metin ve Enter ayrı yazımlardır; her birinden önce ekrana
    /// bakılır, yoksa arada açılan izin menüsünü Enter cevaplardı. `nil` = gönderildi.
    private func send(_ text: String, images names: [String], to meta: TerminalMeta) async -> String? {
        let files = names.compactMap { RemotePastedImages.storedFile(named: $0, in: directory) }
        guard files.count == names.count, names.count <= Self.maxImages else { return Failure.imageNotFound }
        guard await terminal.isAgentInForeground(meta.id, provider: .claude) != false else { return Failure.agentNotRunning }
        var writes = files.map { ShellQuoting.joinedPaths([$0.path]) }
        if !text.isEmpty { writes.append(text) }
        guard !writes.isEmpty else { return nil }
        var hasWritten = false
        for write in writes + ["\r"] {
            guard acceptsInput(meta.id) else { return hasWritten ? Failure.notSubmitted : Failure.screenBusy }
            do { try terminal.write(id: meta.id, text: write) } catch {
                return hasWritten ? Failure.notSubmitted : Failure.sessionNotFound
            }
            hasWritten = true
            if write != "\r" { try? await scheduler.sleep(Self.settle) }
        }
        return nil
    }

    /// Tanınmayan ekran engel değildir (yerel chat'in kuralı).
    private func acceptsInput(_ id: TerminalID) -> Bool {
        guard let screens else { return true }
        switch TerminalScreenGuard.read(screens.screen(id), provider: .claude) {
        case .prompt, .unknown: return true
        case .blocked, .menu: return false
        }
    }
}
