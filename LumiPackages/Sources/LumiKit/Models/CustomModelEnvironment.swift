import Foundation

/// Model kaydının env dosyası: üretim, ayrıştırma, doğrulama (karar 177).
///
/// Dosya I/O'su `CustomModelServicing` implementasyonundadır. Anahtar Lumi
/// config'ine ASLA yazılmaz (karar 9 + 54): tek kaynak bu dosyadır (0600).
/// Abonelik override edilmez: env yalnız dosyayı `source` eden terminalde
/// geçerlidir, düz `claude` hâlâ Anthropic hesabıyla açılır.
public enum CustomModelEnvironment {
    /// `~/.claude/lumi-models/<slug>.env`
    public static let directoryPath = ".claude/lumi-models"
    /// Karar 54'ün dosyası; varsa bir kayıt olarak okunur, yeri değişmez
    /// (elle `source` eden kurulumlar bozulmaz).
    public static let legacyDeepSeekPath = ".claude/deepseek.env"
    public static let fileExtension = "env"

    /// Anahtarsız sunucuda yazılan token. Boş bırakılamaz: token yoksa Claude
    /// Code abonelik kimliğini (OAuth) özel sunucuya gönderirdi.
    public static let keylessToken = "no-key"

    static let nameVariable = "LUMI_MODEL_NAME"
    static let baseURLVariable = "ANTHROPIC_BASE_URL"
    static let tokenVariable = "ANTHROPIC_AUTH_TOKEN"
    static let apiKeyVariable = "ANTHROPIC_API_KEY"
    static let modelVariable = "ANTHROPIC_MODEL"
    static let mainModelVariables = ["ANTHROPIC_DEFAULT_OPUS_MODEL", "ANTHROPIC_DEFAULT_SONNET_MODEL"]
    static let fastModelVariables = ["ANTHROPIC_DEFAULT_HAIKU_MODEL", "CLAUDE_CODE_SUBAGENT_MODEL"]

    static var managedVariables: Set<String> {
        Set([nameVariable, baseURLVariable, tokenVariable, apiKeyVariable, modelVariable]
            + mainModelVariables + fastModelVariables)
    }

    // MARK: - Üretim

    /// Değerler ÇİFT TIRNAKLI: `[1m]` soneki zsh'te glob olmasın.
    public static func fileContents(_ definition: CustomModelDefinition) -> String {
        let token = definition.apiKey.isEmpty ? keylessToken : definition.apiKey
        let fast = definition.fastModel.isEmpty ? definition.model : definition.fastModel
        var lines = [
            "# Lumi tarafından yönetilir (Settings ▸ Agent ▸ Models).",
            "# Kullanım: source <bu dosya> && claude",
            export(nameVariable, definition.name),
            export(baseURLVariable, definition.baseURL),
            export(tokenVariable, token),
            // Kabukta global bir API anahtarı varsa özel sunucuya gitmesin.
            export(apiKeyVariable, ""),
            export(modelVariable, definition.model),
        ]
        lines += mainModelVariables.map { export($0, definition.model) }
        lines += fastModelVariables.map { export($0, fast) }
        lines += definition.extraVariables.map { export($0.name, $0.value) }
        return lines.joined(separator: "\n") + "\n"
    }

    public static func launchCommand(envFilePath: String) -> String {
        "source \"\(envFilePath)\" && claude"
    }

    // MARK: - Ayrıştırma

    /// `export X="…"`, `export X=…` ve `X=…` biçimleri okunur (dosya elle
    /// yazılmış olabilir). Sunucu adresi ya da model yoksa kayıt değildir.
    public static func parse(_ contents: String, fallbackName: String) -> CustomModelDefinition? {
        let variables = assignments(in: contents)
        let lookup = Dictionary(variables.map { ($0.name, $0.value) }, uniquingKeysWith: { _, last in last })
        guard let baseURL = lookup[baseURLVariable], !baseURL.isEmpty,
              let model = lookup[modelVariable], !model.isEmpty else { return nil }
        let token = lookup[tokenVariable] ?? ""
        let fast = fastModelVariables.lazy.compactMap { lookup[$0] }.first ?? ""
        let name = lookup[nameVariable].flatMap { $0.isEmpty ? nil : $0 } ?? fallbackName
        var seen = Set<String>()
        let extras = variables.filter { variable in
            !managedVariables.contains(variable.name) && seen.insert(variable.name).inserted
        }
        return CustomModelDefinition(
            name: name,
            baseURL: baseURL,
            apiKey: token == keylessToken ? "" : token,
            model: model,
            fastModel: fast == model ? "" : fast,
            extraVariables: extras
        )
    }

    // MARK: - Doğrulama

    /// Kaydedilemeyen tanımın sebebi; `nil` = geçerli. Değerler kabuk metnine
    /// gömüleceği için tırnak, `$`, backtick ve ters bölü REDDEDİLİR.
    public static func problem(with definition: CustomModelDefinition) -> String? {
        let name = definition.name.trimmingCharacters(in: .whitespaces)
        if name.isEmpty { return "Name is required" }
        if !isShellSafe(name) { return "Name can't contain quotes, $, ` or \\" }
        guard let url = URL(string: definition.baseURL), let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https", url.host?.isEmpty == false,
              isShellSafe(definition.baseURL), !definition.baseURL.contains(" ") else {
            return "Server URL must be an http(s) address"
        }
        if definition.model.isEmpty { return "Model is required" }
        if !isToken(definition.model) { return "Model can't contain spaces, quotes, $, ` or \\" }
        if !definition.fastModel.isEmpty, !isToken(definition.fastModel) {
            return "Fast model can't contain spaces, quotes, $, ` or \\"
        }
        if !definition.apiKey.isEmpty, !isToken(definition.apiKey) {
            return "This key can't be used — it contains spaces, quotes, $ or \\"
        }
        return nil
    }

    /// Ada göre dosya adı: `Qwen (local)` → `qwen-local`.
    public static func slug(for name: String) -> String {
        let lowered = name.lowercased().unicodeScalars.map { scalar -> Character in
            CharacterSet.alphanumerics.contains(scalar) && scalar.isASCII ? Character(scalar) : "-"
        }
        let collapsed = String(lowered).split(separator: "-", omittingEmptySubsequences: true).joined(separator: "-")
        return collapsed.isEmpty ? "model" : collapsed
    }

    // MARK: - Yardımcılar

    private static func export(_ name: String, _ value: String) -> String {
        "export \(name)=\"\(value)\""
    }

    private static let unsafeCharacters = CharacterSet(charactersIn: "\"'`$\\\n\r")

    private static func isShellSafe(_ value: String) -> Bool {
        value.rangeOfCharacter(from: unsafeCharacters) == nil
    }

    private static func isToken(_ value: String) -> Bool {
        isShellSafe(value) && value.rangeOfCharacter(from: .whitespaces) == nil
    }

    private static func assignments(in contents: String) -> [CustomModelDefinition.EnvVariable] {
        contents.split(whereSeparator: \.isNewline).compactMap { rawLine in
            var line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("#") else { return nil }
            if line.hasPrefix("export ") { line = String(line.dropFirst("export ".count)) }
            guard let equals = line.firstIndex(of: "=") else { return nil }
            let name = String(line[..<equals]).trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty, name.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" }) else { return nil }
            let value = unquote(String(line[line.index(after: equals)...]).trimmingCharacters(in: .whitespaces))
            return .init(name: name, value: value)
        }
    }

    private static func unquote(_ value: String) -> String {
        guard value.count >= 2, let first = value.first, let last = value.last,
              first == last, first == "\"" || first == "'" else { return value }
        return String(value.dropFirst().dropLast())
    }
}
