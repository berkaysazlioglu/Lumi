import Foundation

/// Claude Code'u Anthropic-uyumlu başka bir sunucuya yönlendiren model kaydı
/// (karar 177). Kayıt diskte tek bir env dosyasıdır; `New <ad>` terminali onu
/// `source` edip `claude` açar (karar 54'ün kalıbı, DeepSeek de bir kayıttır).
public struct CustomModelDefinition: Sendable, Equatable {
    public var name: String
    public var baseURL: String
    /// Boş = anahtarsız sunucu (yerel Ollama); dosyaya yer tutucu yazılır.
    public var apiKey: String
    public var model: String
    /// Alt ajan / haiku rolü; boş = ana model.
    public var fastModel: String
    /// Lumi'nin yönetmediği değişkenler (DeepSeek'in efor/compact ayarları,
    /// elle eklenenler) — düzenlemede sırasıyla korunur.
    public var extraVariables: [EnvVariable]

    public struct EnvVariable: Sendable, Equatable {
        public let name: String
        public let value: String

        public init(name: String, value: String) {
            self.name = name
            self.value = value
        }
    }

    public init(
        name: String, baseURL: String, apiKey: String = "", model: String,
        fastModel: String = "", extraVariables: [EnvVariable] = []
    ) {
        self.name = name
        self.baseURL = baseURL
        self.apiKey = apiKey
        self.model = model
        self.fastModel = fastModel
        self.extraVariables = extraVariables
    }

    /// DeepSeek bakiye göstergesi (karar 75) bu kaydın anahtarını kullanır.
    public var isDeepSeek: Bool {
        guard let host = URL(string: baseURL)?.host?.lowercased() else { return false }
        return host == "deepseek.com" || host.hasSuffix(".deepseek.com")
    }
}

/// Diskteki kayıt: tanım + env dosyasının yolu (kimlik).
public struct CustomModel: Sendable, Equatable, Identifiable {
    public let envFilePath: String
    public let definition: CustomModelDefinition

    public init(envFilePath: String, definition: CustomModelDefinition) {
        self.envFilePath = envFilePath
        self.definition = definition
    }

    public var id: String { envFilePath }
    public var name: String { definition.name }
    public var isDeepSeek: Bool { definition.isDeepSeek }
    public var apiKey: String? { definition.apiKey.isEmpty ? nil : definition.apiKey }

    public var launchCommand: String {
        CustomModelEnvironment.launchCommand(envFilePath: envFilePath)
    }

    /// Satır alt başlığı: `api.deepseek.com · deepseek-flash[1m]`.
    public var summary: String {
        let server = URL(string: definition.baseURL).flatMap { url in
            url.host.map { host in url.port.map { "\(host):\($0)" } ?? host }
        } ?? definition.baseURL
        return "\(server) · \(definition.model)"
    }
}

/// "Add Model" şablonları: alanları doldurur, kullanıcı düzenler.
public enum CustomModelPreset: String, Sendable, CaseIterable, Identifiable {
    case deepSeek
    case ollama
    case custom

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .deepSeek: "DeepSeek"
        case .ollama: "Ollama"
        case .custom: "Custom"
        }
    }

    /// DeepSeek değerleri DeepSeek'in Claude Code entegrasyon dokümanından
    /// birebir (karar 54): Lumi kendi model/efor politikası uydurmaz.
    public var definition: CustomModelDefinition {
        switch self {
        case .deepSeek:
            CustomModelDefinition(
                name: "DeepSeek",
                baseURL: "https://api.deepseek.com/anthropic",
                model: "deepseek-flash[1m]",
                fastModel: "deepseek-flash",
                extraVariables: [
                    .init(name: "CLAUDE_CODE_EFFORT_LEVEL", value: "max"),
                    .init(name: "CLAUDE_CODE_AUTO_COMPACT_WINDOW", value: "786432"),
                ]
            )
        case .ollama:
            CustomModelDefinition(name: "Ollama", baseURL: "http://localhost:11434", model: "")
        case .custom:
            CustomModelDefinition(name: "", baseURL: "https://", model: "")
        }
    }

    /// Model alanının örnek değeri.
    public var modelPlaceholder: String {
        switch self {
        case .deepSeek: "deepseek-flash[1m]"
        case .ollama: "qwen3.6:35b"
        case .custom: "model-name"
        }
    }

    public var docsURL: String? {
        switch self {
        case .deepSeek: "https://api-docs.deepseek.com/quick_start/agent_integrations/claude_code"
        case .ollama: "https://docs.ollama.com/integrations/claude-code"
        case .custom: nil
        }
    }
}
