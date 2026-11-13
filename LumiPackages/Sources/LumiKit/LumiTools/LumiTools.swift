import Foundation

/// Lumi'nin Claude terminallerine açtığı araç sunucusunun sözleşmesi (karar 155).
///
/// Her Lumi Claude terminali gömülü `lumi` modu (karar 142) üzerinden TEK bir
/// loopback MCP sunucusu görür; araçlar alan başına gruplanır ve `tools/list`
/// bu listeyi aynen döner. Orchestrator'ın (`OrchestratorTools`) ve task
/// ajanının (`TaskAgentTools`) sunucuları ayrıdır: farklı süreçlere, farklı
/// yetkiyle verilirler.
public enum LumiTools {
    /// Mod ve MCP sunucu adı — Claude araçları `mcp__plugin_lumi_lumi__<ad>` olarak görür.
    public static let serverName = "lumi"

    public static let specs: [OrchestratorToolSpec] =
        LumiProjectTools.specs + LumiTerminalTools.specs + LumiSettingsTools.specs + LumiTaskTools.specs
            + RemoteMCPTools.specs

    static let emptySchema = #"{"type":"object","properties":{},"additionalProperties":false}"#
    static let terminalArgument = #""terminal_id":{"type":"string","description":"Terminal id from list_terminals (a unique prefix of 6+ characters is enough)."}"#
}

/// Araç sunucusunun uç noktası — Claude terminallerinin ortamına yazılır.
public struct LumiToolsEndpoint: Sendable, Equatable {
    public static let urlVariable = "LUMI_MCP_URL"
    public static let tokenVariable = "LUMI_MCP_TOKEN"

    public let port: UInt16
    /// `Authorization: Bearer <token>` — aynı kullanıcı hesabındaki başka
    /// süreçler (Lumi dışındaki claude'lar dahil) onu bilmeden araç çağıramaz.
    public let token: String

    public init(port: UInt16, token: String) {
        self.port = port
        self.token = token
    }

    public var url: String { "http://127.0.0.1:\(port)/mcp" }

    /// `lumi` modunun `.mcp.json`'ının açtığı değişkenler.
    public var environment: [String: String] {
        [Self.urlVariable: url, Self.tokenVariable: token]
    }
}

public protocol LumiToolsServing: Sendable {
    /// Sunucuyu başlatır (idempotent — çalışıyorsa aynı uç döner).
    func start(handler: any OrchestratorToolHandling) async throws -> LumiToolsEndpoint
    func stop() async
}
