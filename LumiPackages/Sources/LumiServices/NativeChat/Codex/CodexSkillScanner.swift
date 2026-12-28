import Foundation
import LumiKit

/// `$ad` ile çağrılan skill'ler: her biri `SKILL.md` taşıyan bir klasördür.
/// Aynı ad birden çok yerdeyse Codex'inki gibi yakın olan kazanır (proje →
/// kişisel → yerleşik); plugin skill'i `plugin:skill` adını taşır.
struct CodexSkillScanner: Sendable {
    /// Klasörler gruplanabilir (`skills/<grup>/<skill>`).
    private static let maxDepth = 3
    private static let builtInFolder = ".system"

    let home: URL
    let codexHome: URL
    let repo: URL

    func skills() -> [TerminalChatSkill] {
        let personal = codexHome.appendingPathComponent("skills")
        let found = scan(repo.appendingPathComponent(".agents/skills"), .project)
            + scan(repo.appendingPathComponent(".codex/skills"), .project)
            + scan(personal, .personal)
            + scan(home.appendingPathComponent(".agents/skills"), .personal)
            + scan(personal.appendingPathComponent(Self.builtInFolder), .builtIn)
            + pluginSkills()
        var seen: Set<String> = []
        return found.filter { seen.insert($0.name).inserted }
    }

    /// `plugins/cache/<pazar>/<plugin>/<sürüm>/skills/…`; yalnız en yeni sürüm.
    private func pluginSkills() -> [TerminalChatSkill] {
        folders(in: codexHome.appendingPathComponent("plugins/cache")).flatMap { market in
            folders(in: market).flatMap { plugin -> [TerminalChatSkill] in
                let versions = folders(in: plugin)
                guard let newest = versions.max(by: {
                    $0.lastPathComponent.compare($1.lastPathComponent, options: .numeric) == .orderedAscending
                }) else { return [] }
                return scan(newest.appendingPathComponent("skills"), .plugin).map {
                    TerminalChatSkill(name: "\(plugin.lastPathComponent):\($0.name)", summary: $0.summary, scope: .plugin)
                }
            }
        }
    }

    private func scan(_ root: URL, _ scope: TerminalChatSkill.Scope, depth: Int = 1) -> [TerminalChatSkill] {
        folders(in: root).flatMap { folder -> [TerminalChatSkill] in
            if let front = CodexSkillFrontMatter(file: folder.appendingPathComponent("SKILL.md")) {
                return [TerminalChatSkill(
                    name: front.name ?? folder.lastPathComponent, summary: front.description ?? "", scope: scope
                )]
            }
            return depth < Self.maxDepth ? scan(folder, scope, depth: depth + 1) : []
        }
    }

    /// Alt klasörler, ada göre; gizliler (ve `.system`) atlanır.
    private func folders(in directory: URL) -> [URL] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return names.filter { !$0.hasPrefix(".") }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            .map { directory.appendingPathComponent($0, isDirectory: true) }
            .filter { url in
                var isDirectory: ObjCBool = false
                return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue
            }
    }
}

/// `SKILL.md` başındaki `---` bloğunun adı ve açıklaması; tam bir YAML
/// ayrıştırıcı değildir.
struct CodexSkillFrontMatter: Equatable {
    private static let byteLimit = 16 * 1_024
    private static let fence = "---"

    var name: String?
    var description: String?

    init?(file: URL) {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        self.init(text: String(decoding: (try? handle.read(upToCount: Self.byteLimit)) ?? Data(), as: UTF8.self))
    }

    init(text: String) {
        var lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)[...]
        guard lines.first?.trimmingCharacters(in: .whitespacesAndNewlines) == Self.fence else { return }
        lines.removeFirst()
        while let line = lines.popFirst(), line.trimmingCharacters(in: .whitespacesAndNewlines) != Self.fence {
            guard line.first?.isWhitespace == false, let colon = line.firstIndex(of: ":") else { continue }
            let value = Self.value(String(line[line.index(after: colon)...]), following: &lines)
            switch line[..<colon] {
            case "name": name = value.isEmpty ? nil : value
            case "description": description = value.isEmpty ? nil : value
            default: continue
            }
        }
    }

    /// Değer aynı satırda ya da girintili satırlarda (`>`, `|`) olabilir.
    private static func value(_ raw: String, following lines: inout ArraySlice<String>) -> String {
        let inline = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard inline.isEmpty || inline.first == ">" || inline.first == "|" else { return unquoted(inline) }
        var block: [String] = []
        while let next = lines.first, next.isEmpty || next.first?.isWhitespace == true {
            block.append(next.trimmingCharacters(in: .whitespacesAndNewlines))
            lines.removeFirst()
        }
        return block.filter { !$0.isEmpty }.joined(separator: " ")
    }

    private static func unquoted(_ text: String) -> String {
        guard text.count >= 2, let quote = text.first, quote == "\"" || quote == "'", text.last == quote else { return text }
        let inner = String(text.dropFirst().dropLast())
        return quote == "\"" ? inner.replacingOccurrences(of: "\\\"", with: "\"") : inner.replacingOccurrences(of: "''", with: "'")
    }
}
