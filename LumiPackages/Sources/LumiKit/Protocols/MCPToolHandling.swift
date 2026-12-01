import Foundation

// Lumi'nin loopback MCP sunucularının ortak araç sözleşmesi: Lumi araç
// sunucusu (karar 155) ve task ajanı sunucusu (karar 137).

/// Bir aracın MCP tanımı: ad, model için açıklama ve JSON Schema girdisi.
public struct MCPToolSpec: Sendable, Equatable {
    public let name: String
    public let description: String
    /// JSON Schema nesnesi (ham JSON metni).
    public let inputSchema: String

    public init(name: String, description: String, inputSchema: String) {
        self.name = name
        self.description = description
        self.inputSchema = inputSchema
    }
}

/// Bir araç çağrısının sonucu — MCP `content: [{type: text}]` + `isError`.
public struct MCPToolResult: Sendable, Equatable {
    public let text: String
    public let isError: Bool

    public init(text: String, isError: Bool = false) {
        self.text = text
        self.isError = isError
    }

    public static func failure(_ text: String) -> MCPToolResult {
        MCPToolResult(text: text, isError: true)
    }
}

/// Araçların yürütücüsü. `arguments` ham JSON nesnesidir (MCP
/// `params.arguments`); doğrulama yürütücünün işidir.
public protocol MCPToolHandling: Sendable {
    func call(name: String, arguments: Data) async -> MCPToolResult
}
