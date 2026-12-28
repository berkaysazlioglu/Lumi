import Foundation

// Hub'daki bir terminalin, bu Mac'teki chat görünümüyle AYNI görünüm ve store'la
// sürülmesi (karar 215). Hub çözülmüş transkript kayıtlarını, hook olaylarını ve
// istek cevaplarını yollar; ekran zaten terminal aynasından (`scrollback`/`data`) gelir.
//
// Relay yalnız tanıdığı frame tiplerini geçirir. Bu yüzden istekler `command`
// (`action: chat_rpc`), cevaplar ve akışlar hedefli `command_result`'tır: sunucu değişmez.

/// `sessions` öğesindeki additive `chat` alanı. Varlığı hub'ın bu sözleşmeyi
/// konuştuğunu söyler; sürüm eşleşmezse controller eski sade chat'e düşer.
public struct RemoteChatDescriptor: Codable, Sendable, Equatable {
    /// `TerminalTranscriptRecord` ya da aşağıdaki tiplerin biçimi uyumsuz
    /// değişince artırılır (`RemoteChatWireTests` örneği kilitler).
    public static let currentVersion = 1

    public var version: Int
    public var provider: AgentProvider
    /// Claude oturumu / Codex thread'i; Codex'te ilk turn'e kadar `nil`.
    public var sessionID: String?
    public var repoPath: String
    public var name: String
    public var createdAt: Date
    public var launchedClaudeDirectly: Bool

    public init(meta: TerminalMeta, provider: AgentProvider) {
        version = Self.currentVersion
        self.provider = provider
        sessionID = meta.chatSessionID
        repoPath = meta.repoPath
        name = meta.name
        createdAt = meta.createdAt
        launchedClaudeDirectly = meta.launchedClaudeDirectly
    }

    public var isSupported: Bool { version == Self.currentVersion }
}

/// Controller'ın hub'dan istedikleri. Terminal kimliği zarftadır.
public enum RemoteChatRequest: Codable, Sendable, Equatable {
    /// Transkripti izle; cevaplar `RemoteChatPush` olarak `streamID` ile akar.
    /// `sessionID` hub'ın o anki konuşması değilse akış hemen biter.
    case follow(streamID: String, sessionID: String, subagentID: String?, transcriptPath: String?, resumeToken: UInt64?)
    /// Hook olayları; önce süren turun olayları (`isReplay`) gelir.
    case watchHooks(streamID: String)
    case unfollow(streamID: String)
    /// Ajanın prompt'una yaz. Hub kendi ekranı `expecting` değilse yazmaz.
    case write(text: String, expecting: TerminalScreenGuard)
    case isAgentInForeground(AgentProvider)
    case submitKey
    case codexModels
    case codexSkills
    case sideQuestion(ClaudeSideQuestionRequest)
    case files
    case image(TerminalChatImage)
    /// Ek dosyanın bir parçası; son parçada hub'daki yol döner.
    case attach(uploadID: String, name: String, chunk: Data, isLast: Bool)
    /// Konuşmanın kopyasıyla hub'da yeni terminal.
    case fork
}

public enum RemoteChatReply: Codable, Sendable, Equatable {
    case done
    case flag(Bool?)
    case text(String)
    case models([CodexModel])
    case skills([TerminalChatSkill])
    case files([FileTreeNode])
    case image(Data?, ext: String)
}

/// İzlenen akışın öğesi.
public enum RemoteChatPush: Sendable, Equatable {
    case transcript([TerminalTranscriptRecord], isSnapshot: Bool, resumeToken: UInt64)
    case hook(AgentHookEvent, isReplay: Bool)
    /// Kesme hook doğurmadı, hub onu çıkarsadı (karar 104).
    case interrupted
    case ended
}

extension RemoteChatPush: Codable {
    private enum CodingKeys: String, CodingKey { case records, isSnapshot, token, hook, isReplay, interrupted, ended }

    /// Tanınmayan (daha yeni bir hub'ın) kaydı bütün akışı düşürmez.
    private struct Lenient: Decodable {
        let record: TerminalTranscriptRecord?
        init(from decoder: any Decoder) throws { record = try? TerminalTranscriptRecord(from: decoder) }
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        if let records = try values.decodeIfPresent([Lenient].self, forKey: .records) {
            self = .transcript(records.compactMap(\.record), isSnapshot: try values.decode(Bool.self, forKey: .isSnapshot),
                               resumeToken: try values.decode(UInt64.self, forKey: .token))
        } else if let hook = try values.decodeIfPresent(AgentHookEvent.self, forKey: .hook) {
            self = .hook(hook, isReplay: try values.decode(Bool.self, forKey: .isReplay))
        } else if values.contains(.interrupted) {
            self = .interrupted
        } else {
            self = .ended
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .transcript(let records, let isSnapshot, let token):
            try values.encode(records, forKey: .records)
            try values.encode(isSnapshot, forKey: .isSnapshot)
            try values.encode(token, forKey: .token)
        case .hook(let event, let isReplay):
            try values.encode(event, forKey: .hook)
            try values.encode(isReplay, forKey: .isReplay)
        case .interrupted:
            try values.encode(true, forKey: .interrupted)
        case .ended:
            try values.encode(true, forKey: .ended)
        }
    }
}

/// Hata kodları (`command_result.error`).
public enum RemoteChatError {
    /// Hub'ın ekranı controller'ın gördüğü değil; hiçbir şey yazılmadı.
    public static let screenChanged = "screen_changed"
    public static let sessionNotFound = "session_not_found"
    public static let badRequest = "bad_request"
    public static let tooLarge = "too_large"
    public static let failed = "failed"
}

/// Gövdenin frame'lere bölünmesi: JSON → zlib → relay'in 1 MB sınırına sığan parçalar.
public enum RemoteChatFrames {
    /// base64 ve zarfla birlikte 1 MB'ın altında kalır.
    public static let partBytes = 600 * 1024
    /// Toplanan sıkışık gövdenin üst sınırı (bozuk akış belleği doldurmasın).
    public static let maxBody = 64 * 1024 * 1024

    public static func parts<Body: Encodable>(_ body: Body) throws -> [[String: String]] {
        let json = try JSONEncoder().encode(body)
        let packed = try (json as NSData).compressed(using: .zlib) as Data
        let count = max(1, (packed.count + partBytes - 1) / partBytes)
        return (0..<count).map { index in
            let part = packed[(index * partBytes)..<min(packed.count, (index + 1) * partBytes)]
            return ["part": String(index), "parts": String(count), "body": part.base64EncodedString()]
        }
    }

    public static func decode<Body: Decodable>(_ type: Body.Type, from packed: Data) throws -> Body {
        let json = try (packed as NSData).decompressed(using: .zlib) as Data
        return try JSONDecoder().decode(type, from: json)
    }
}

/// Parçaları sırayla toplar; eksik ya da sırası bozuk mesaj düşer.
public struct RemoteChatAssembler: Sendable {
    private var buffer = Data()
    private var next = 0

    public init() {}

    /// Son parça gelince tam (hâlâ sıkışık) gövde.
    public mutating func append(_ data: [String: String]) -> Data? {
        guard let index = data["part"].flatMap({ Int($0) }), let count = data["parts"].flatMap({ Int($0) }),
              let part = data["body"].flatMap({ Data(base64Encoded: $0) }) else { return nil }
        if index == 0 { buffer = Data(); next = 0 }
        guard index == next, buffer.count + part.count <= RemoteChatFrames.maxBody else {
            next = -1
            return nil
        }
        buffer.append(part)
        next += 1
        guard next == count else { return nil }
        defer { buffer = Data(); next = 0 }
        return buffer
    }
}
