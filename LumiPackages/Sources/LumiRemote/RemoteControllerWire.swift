import Foundation
import LumiKit

/// Controller tarafının tel çözümleyicisi (docs/design/08). Hub'ın yayınladığı
/// frame'ler `RemoteProtocol`'ün ürettiği biçimdedir; çözümleyici aynı modülde
/// durur ki iki taraf gidiş-dönüş testiyle (`RemoteControllerWireTests`) kilitlensin.
/// Bozuk öğe sessizce düşer — tek bir kötü kayıt bütün listeyi silmez.
enum RemoteControllerWire {
    static func hubs(_ payload: [String: Any], excluding ownHubId: String) -> [RemoteHubInfo] {
        (payload["hubs"] as? [[String: Any]] ?? []).compactMap { raw in
            guard let id = raw["hubId"] as? String, id != ownHubId,
                  let name = raw["name"] as? String else { return nil }
            return RemoteHubInfo(
                id: id, name: name,
                isOnline: raw["online"] as? Bool ?? false,
                lastSeenAt: date(fromMillis: raw["lastSeenAt"]),
                controllerCount: raw["controllerCount"] as? Int ?? 0)
        }
    }

    static func sessions(_ payload: [String: Any]) -> [RemoteSessionInfo] {
        (payload["sessions"] as? [[String: Any]] ?? []).compactMap { raw in
            guard let id = raw["id"] as? String else { return nil }
            return RemoteSessionInfo(
                id: id,
                title: raw["title"] as? String,
                repoName: raw["repoName"] as? String ?? "",
                status: raw["status"] as? String ?? "idle",
                provider: (raw["provider"] as? String).flatMap(AgentProvider.init(rawValue:)),
                awaitingDecision: raw["awaitingDecision"] as? Bool ?? false,
                lastActivityAt: date(fromMillis: raw["lastActivityAt"]),
                chat: chatDescriptor(raw["chat"]))
        }
    }

    /// Karar 215: alan yoksa ya da başka sürümdense `nil` — sade chat kullanılır.
    private static func chatDescriptor(_ raw: Any?) -> RemoteChatDescriptor? {
        guard let raw, JSONSerialization.isValidJSONObject(raw), let data = try? JSONSerialization.data(withJSONObject: raw),
              let descriptor = try? JSONDecoder().decode(RemoteChatDescriptor.self, from: data) else { return nil }
        return descriptor.isSupported ? descriptor : nil
    }

    static func chatRequestCommand(commandId: String, sessionId: String, body: String) -> [String: Any] {
        ["commandId": commandId, "action": RemoteChatHost.action, "sessionId": sessionId, "body": body]
    }

    /// `projects` frame'inin (ya da `welcome`'ın) proje ağacı ve Other grupları.
    static func tree(_ payload: [String: Any]) -> (projects: [RemoteProjectNode], others: [RemoteOtherGroup]) {
        let projects = (payload["projects"] as? [[String: Any]] ?? []).compactMap { raw -> RemoteProjectNode? in
            guard let path = raw["path"] as? String, let name = raw["name"] as? String else { return nil }
            let appearance = raw["appearance"] as? [String: String]
            return RemoteProjectNode(
                path: path, name: name,
                checkouts: (raw["checkouts"] as? [[String: Any]] ?? []).compactMap(checkout),
                color: appearance?["color"], icon: appearance?["icon"], rootTitle: appearance?["rootTitle"])
        }
        let others = (payload["others"] as? [[String: Any]] ?? []).compactMap { raw -> RemoteOtherGroup? in
            guard let path = raw["path"] as? String else { return nil }
            return RemoteOtherGroup(
                path: path, label: raw["label"] as? String ?? (path as NSString).lastPathComponent,
                agentIds: raw["agentIds"] as? [String] ?? [])
        }
        return (projects, others)
    }

    private static func checkout(_ raw: [String: Any]) -> RemoteCheckoutNode? {
        guard let path = raw["path"] as? String else { return nil }
        return RemoteCheckoutNode(
            path: path,
            title: raw["title"] as? String ?? (path as NSString).lastPathComponent,
            kind: raw["kind"] as? String ?? ProjectCheckoutNode.Kind.original.rawValue,
            branch: raw["branch"] as? String,
            agentIds: raw["agentIds"] as? [String] ?? [])
    }

    /// `scrollback` (snapshot) ya da `data` frame'i → oturum kimliği + parça.
    static func terminalChunk(type: String, payload: [String: Any]) -> (sessionId: String, chunk: RemoteTerminalChunk)? {
        guard type == "scrollback" || type == "data",
              let sessionId = payload["sessionId"] as? String,
              let encoded = payload["data"] as? String,
              let data = Data(base64Encoded: encoded) else { return nil }
        let isSnapshot = type == "scrollback"
        return (sessionId, RemoteTerminalChunk(
            data: data,
            cols: isSnapshot ? payload["cols"] as? Int : nil,
            rows: isSnapshot ? payload["rows"] as? Int : nil,
            isSnapshot: isSnapshot))
    }

    struct CommandReply {
        let commandId: String
        let ok: Bool
        let error: String?
        let sessionId: String?
        var data: [String: String] = [:]
        /// Parçalardan toplanmış, hâlâ sıkışık `chat_rpc` gövdesi.
        var packed: Data?
    }

    static func commandReply(_ payload: [String: Any]) -> CommandReply? {
        guard let commandId = payload["commandId"] as? String else { return nil }
        return CommandReply(
            commandId: commandId, ok: payload["ok"] as? Bool ?? false,
            error: payload["error"] as? String, sessionId: payload["sessionId"] as? String,
            data: payload["data"] as? [String: String] ?? [:])
    }

    // MARK: - Controller → hub

    static func startSessionCommand(
        commandId: String, checkoutPath: String, kind: RemoteSessionKind, prompt: String = ""
    ) -> [String: Any] {
        var payload: [String: Any] = ["commandId": commandId, "action": "start_session", "repoPath": checkoutPath, "prompt": prompt]
        switch kind {
        case .claude(let model):
            // `chat` türü Mac'te bir claude TERMİNALİ açar ve kimliğini döner (karar 89).
            payload["kind"] = "chat"
            if let model { payload["model"] = model.rawValue }
        case .shell:
            payload["kind"] = "shell"
        }
        return payload
    }

    static func sendTextCommand(commandId: String, sessionId: String, text: String) -> [String: Any] {
        ["commandId": commandId, "action": "send_text", "sessionId": sessionId, "text": text]
    }

    static func pasteImageCommand(commandId: String, sessionId: String, image: RemotePastedImage) -> [String: Any] {
        ["commandId": commandId, "action": "paste_image", "sessionId": sessionId,
         "data": image.data.base64EncodedString(), "ext": image.ext]
    }

    static func readScreenCommand(commandId: String, sessionId: String) -> [String: Any] {
        ["commandId": commandId, "action": "read_screen", "sessionId": sessionId]
    }

    /// Chat frame'leri (`chat`, `chat_append`, `chat_status`, `prompt`) → oturum + olay.
    /// Telefonun çözümleyicisiyle (`PhoneProtocol`) aynı alanlar.
    static func chatEvent(type: String, payload: [String: Any]) -> (sessionId: String, event: RemoteChatEvent)? {
        guard let sessionId = payload["sessionId"] as? String else { return nil }
        switch type {
        case "chat":
            let messages = (payload["messages"] as? [[String: Any]] ?? []).compactMap(ChatMessage.decode)
            return (sessionId, .snapshot(messages, hasEarlier: payload["hasEarlier"] as? Bool ?? false))
        case "chat_append":
            let messages = (payload["messages"] as? [[String: Any]] ?? []).compactMap(ChatMessage.decode)
            return (sessionId, .append(messages, afterId: payload["afterId"] as? String))
        case "chat_status":
            return (sessionId, .status(ChatTurnStatus.decode(payload)))
        case "prompt":
            return ChatPrompt.decode(payload).map { (sessionId, .prompt($0)) }
        default:
            return nil
        }
    }

    static func chatSubscribe(sessionId: String, afterId: String?) -> [String: Any] {
        var payload: [String: Any] = ["sessionId": sessionId, "mode": "chat"]
        if let afterId { payload["afterId"] = afterId }
        return payload
    }

    static func promptRespond(sessionId: String, itemId: String, revision: Int, answer: RemotePromptAnswer) -> [String: Any] {
        var payload: [String: Any] = ["sessionId": sessionId, "itemId": itemId, "expectedRevision": revision]
        switch answer {
        case .option(let optionId):
            payload["optionId"] = optionId
        case .selections(let selections):
            payload["selections"] = selections.map { selection -> [String: Any] in
                var entry: [String: Any] = ["indices": selection.indices]
                if let other = selection.other { entry["other"] = other }
                return entry
            }
        }
        return payload
    }

    static func deleteSessionCommand(commandId: String, sessionId: String) -> [String: Any] {
        ["commandId": commandId, "action": "delete_session", "sessionId": sessionId]
    }

    private static func date(fromMillis value: Any?) -> Date? {
        guard let millis = (value as? Double) ?? (value as? Int).map(Double.init) else { return nil }
        return Date(timeIntervalSince1970: millis / 1000)
    }
}
