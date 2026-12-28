import Foundation

/// Claude'un araç sonucu (karar 214): metin + yapısal hâl (`toolUseResult`) →
/// çıkış kodu, kesilme, değişen dosyalar, arama sonuçları.
enum ClaudeToolResultDecoding {
    private static let exitCodePrefix = "Exit code "
    private static let rejectionPrefix = "The user doesn't want to proceed with this tool use"
    /// Reddin ardından kullanıcının yazdığı cevap.
    private static let feedbackMarker = "the user said:"
    /// Araç koşmadı / yarıda kaldı — hata değildir.
    private static let interruptionPrefixes = [
        rejectionPrefix, "[Tool call interrupted", "[Tool call skipped", "[Request interrupted",
    ]
    private static let errorTags = ["<tool_use_error>", "</tool_use_error>"]
    private static let millisecondsPerSecond = 1_000.0
    static let webHitLimit = 5

    struct Text {
        var output: String
        var exitCode: Int?
        var isInterrupted = false
    }

    /// Çıktının okunacak kısmı: `Exit code 1` satırı ayrı alana, harness'in
    /// ret kalıbı kullanıcının cevabına iner.
    static func text(_ raw: String, isError: Bool, structured: [String: Any]?) -> Text {
        var text = Text(output: raw)
        guard isError else {
            text.isInterrupted = structured?["interrupted"] as? Bool ?? false
            return text
        }
        if interruptionPrefixes.contains(where: raw.hasPrefix) {
            text.isInterrupted = true
            let feedback = raw.range(of: feedbackMarker).map { String(raw[$0.upperBound...]) } ?? ""
            text.output = feedback.trimmingCharacters(in: .whitespacesAndNewlines)
            return text
        }
        for tag in errorTags { text.output = text.output.replacingOccurrences(of: tag, with: "") }
        let lines = text.output.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
        if let first = lines.first, first.hasPrefix(exitCodePrefix), let code = Int(first.dropFirst(exitCodePrefix.count)) {
            text.exitCode = code
            text.output = lines.count > 1 ? String(lines[1]).trimmingCharacters(in: .newlines) : ""
        }
        return text
    }

    /// `Edit` / `Write` tek dosya; `Bash` komutunun değiştirdikleri
    /// `bashEditDiff`'te gelir.
    static func changes(_ structured: [String: Any], diff: TerminalChatDiff?) -> [TerminalChatFileChange] {
        if let files = (structured["bashEditDiff"] as? [String: Any])?["files"] as? [[String: Any]] {
            return files.compactMap(shellChange)
        }
        guard let path = structured["filePath"] as? String, !path.isEmpty,
              structured["structuredPatch"] != nil else { return [] }
        let isNew = structured["type"] as? String == "create"
        guard isNew || diff != nil else { return [] }
        return [TerminalChatFileChange(path: path, kind: isNew ? .added : .edited, diff: diff)]
    }

    private static func shellChange(_ file: [String: Any]) -> TerminalChatFileChange? {
        guard let path = file["filePath"] as? String, !path.isEmpty else { return nil }
        let diff = TerminalChatDiff.result(["structuredPatch": file["hunks"] ?? []])
        // `rm` / `git rm` / `mv`'nin eski yolu: satırları bilinmese de (ikili
        // dosya) dosya gitmiştir — "düzenlendi" diye gösterilmez.
        if file["deleted"] as? Bool == true {
            return TerminalChatFileChange(path: path, kind: .deleted, diff: diff)
        }
        let isNew = file["created"] as? Bool == true
        guard isNew || diff != nil else { return nil }
        return TerminalChatFileChange(path: path, kind: isNew ? .added : .edited, diff: diff)
    }

    /// `WebSearch`: `results` hem bulgu gruplarını hem düz metni taşır.
    static func webHits(_ structured: [String: Any]) -> [TerminalChatWebHit] {
        let groups = structured["results"] as? [Any] ?? []
        let hits = groups.compactMap { ($0 as? [String: Any])?["content"] as? [[String: Any]] }.joined()
        return hits.lazy.compactMap { hit -> TerminalChatWebHit? in
            guard let url = hit["url"] as? String, url.hasPrefix("http") else { return nil }
            let title = (hit["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return TerminalChatWebHit(title: title.isEmpty ? url : title, url: url)
        }.prefix(webHitLimit).map { $0 }
    }

    static func durationMs(_ structured: [String: Any]) -> Int? {
        if let milliseconds = structured["durationMs"] as? Int { return milliseconds }
        return (structured["durationSeconds"] as? Double).map { Int($0 * millisecondsPerSecond) }
    }

    /// `AskUserQuestion` cevapları, soruların sırasıyla; başka sonuçta `nil`.
    static func answers(_ structured: [String: Any]) -> String? {
        guard let answers = structured["answers"] as? [String: Any],
              let questions = structured["questions"] as? [[String: Any]], !answers.isEmpty else { return nil }
        let given = questions.compactMap { question -> String? in
            guard let text = question["question"] as? String, let answer = answers[text] else { return nil }
            let value = (answer as? [String])?.joined(separator: ", ") ?? "\(answer)"
            return questions.count == 1 ? value : "\(text)\n\(value)"
        }
        return given.isEmpty ? nil : given.joined(separator: "\n\n")
    }
}
