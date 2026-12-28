import Foundation

/// Bir dosya düzenlemesinin chat'te gösterilen farkı (karar 211): araç
/// satırında (transkriptin `structuredPatch`'i) ve izin kartında (henüz
/// uygulanmamış `old_string` → `new_string`).
public struct TerminalChatDiff: Codable, Sendable, Equatable {
    public let hunks: [DiffHunk]
    public let additions: Int
    public let deletions: Int
    /// Sınırı aşan satırlar atıldı.
    public let isTruncated: Bool

    /// Bellekte tutulan / çizilen en fazla satır.
    public static let lineLimit = 300

    public init?(hunks: [DiffHunk]) {
        let lines = hunks.flatMap(\.lines)
        guard lines.contains(where: { $0.kind != .context }) else { return nil }
        additions = lines.filter { $0.kind == .addition }.count
        deletions = lines.filter { $0.kind == .deletion }.count
        isTruncated = lines.count > Self.lineLimit
        var room = Self.lineLimit
        self.hunks = hunks.compactMap { hunk in
            guard room > 0 else { return nil }
            defer { room -= hunk.lines.count }
            return hunk.lines.count <= room ? hunk : DiffHunk(header: hunk.header, lines: Array(hunk.lines.prefix(room)))
        }
    }

    // MARK: - Transkript

    /// `toolUseResult`: düzenlemede `structuredPatch`, yeni dosyada `content`.
    public static func result(_ structured: [String: Any]) -> TerminalChatDiff? {
        if let patch = structured["structuredPatch"] as? [[String: Any]], !patch.isEmpty {
            return TerminalChatDiff(hunks: patch.compactMap(hunk))
        }
        guard structured["type"] as? String == "create", let content = structured["content"] as? String else { return nil }
        return created(content)
    }

    private static func hunk(_ patch: [String: Any]) -> DiffHunk? {
        guard let raw = patch["lines"] as? [String] else { return nil }
        var old = patch["oldStart"] as? Int ?? 1
        var new = patch["newStart"] as? Int ?? 1
        let lines = raw.compactMap { line -> DiffLine? in
            let text = String(line.dropFirst())
            switch line.first {
            case "+":
                defer { new += 1 }
                return DiffLine(kind: .addition, oldLineNumber: nil, newLineNumber: new, text: text)
            case "-":
                defer { old += 1 }
                return DiffLine(kind: .deletion, oldLineNumber: old, newLineNumber: nil, text: text)
            case "\\":
                return nil   // `\ No newline at end of file`
            default:
                defer { old += 1; new += 1 }
                return DiffLine(kind: .context, oldLineNumber: old, newLineNumber: new, text: text)
            }
        }
        return DiffHunk(header: "", lines: lines)
    }

    // MARK: - Uygulanmamış düzenleme

    /// Aracın girdisi (`Edit`, `MultiEdit`, `Write`); tanınmayan girdide `nil`.
    public static func proposed(toolName: String, input: [String: Any]) -> TerminalChatDiff? {
        if toolName == "Write", let content = input["content"] as? String { return created(content) }
        if let edits = input["edits"] as? [[String: Any]] {
            return TerminalChatDiff(hunks: edits.compactMap { replacement($0) })
        }
        return replacement(input).flatMap { TerminalChatDiff(hunks: [$0]) }
    }

    /// Dosyadaki yeri bilinmediği için satır numarası taşımaz.
    private static func replacement(_ edit: [String: Any]) -> DiffHunk? {
        guard let old = edit["old_string"] as? String, let new = edit["new_string"] as? String else { return nil }
        let before = lines(of: old)
        let after = lines(of: new)
        guard before.count + after.count <= lineLimit * 4 else {
            return DiffHunk(header: "", lines: before.map { plain(.deletion, $0) } + after.map { plain(.addition, $0) })
        }
        let changes = after.difference(from: before)
        var removed: Set<Int> = []
        var inserted: Set<Int> = []
        for change in changes {
            switch change {
            case .remove(let offset, _, _): removed.insert(offset)
            case .insert(let offset, _, _): inserted.insert(offset)
            }
        }
        var result: [DiffLine] = []
        var i = 0
        var j = 0
        while i < before.count || j < after.count {
            if i < before.count, removed.contains(i) {
                result.append(plain(.deletion, before[i]))
                i += 1
            } else if j < after.count, inserted.contains(j) {
                result.append(plain(.addition, after[j]))
                j += 1
            } else if i < before.count {
                result.append(plain(.context, before[i]))
                i += 1
                j += 1
            } else {
                break
            }
        }
        return DiffHunk(header: "", lines: result)
    }

    private static func created(_ content: String) -> TerminalChatDiff? {
        TerminalChatDiff(hunks: [DiffHunk(header: "", lines: lines(of: content).enumerated().map { index, text in
            DiffLine(kind: .addition, oldLineNumber: nil, newLineNumber: index + 1, text: text)
        })])
    }

    private static func plain(_ kind: DiffLine.Kind, _ text: String) -> DiffLine {
        DiffLine(kind: kind, oldLineNumber: nil, newLineNumber: nil, text: text)
    }

    /// Sondaki satır sonu boş bir satır sayılmaz.
    private static func lines(of text: String) -> [String] {
        guard !text.isEmpty else { return [] }
        var lines = text.components(separatedBy: "\n")
        if lines.last?.isEmpty == true { lines.removeLast() }
        return lines
    }
}
