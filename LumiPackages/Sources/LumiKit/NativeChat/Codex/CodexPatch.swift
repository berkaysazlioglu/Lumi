import Foundation

/// Codex dosya değişiklikleri: `FileChange` öğesinin haritası (birleşik diff,
/// gerçek satır numaralarıyla) ve eski biçimin `*** Begin Patch` zarfı.
enum CodexPatch {
    private static let beginMarker = "*** Begin Patch"
    private static let endMarker = "\n*** End Patch"

    // MARK: - FileChange

    /// `changes`: mutlak yol → `{type: add|update|delete, …}`; yola göre sıralı.
    static func changes(_ map: [String: Any]) -> [TerminalChatFileChange] {
        map.keys.sorted().compactMap { path in
            (map[path] as? [String: Any]).map { change(path: path, $0) }
        }
    }

    private static func change(path: String, _ fields: [String: Any]) -> TerminalChatFileChange {
        let content = fields["content"] as? String
        switch fields["type"] as? String {
        case "add":
            return TerminalChatFileChange(path: path, kind: .added, diff: content.flatMap { whole($0, kind: .addition) })
        case "delete":
            return TerminalChatFileChange(path: path, kind: .deleted, diff: content.flatMap { whole($0, kind: .deletion) })
        default:
            let diff = (fields["unified_diff"] as? String).flatMap(diff(unified:))
            guard let moved = fields["move_path"] as? String, !moved.isEmpty, moved != path else {
                return TerminalChatFileChange(path: path, kind: .edited, diff: diff)
            }
            return TerminalChatFileChange(path: moved, kind: .renamed, previousPath: path, diff: diff)
        }
    }

    // MARK: - Birleşik diff

    static func diff(unified text: String) -> TerminalChatDiff? {
        TerminalChatDiff(hunks: hunks(lines: text.components(separatedBy: "\n"), numbersKnown: true))
    }

    private struct HunkBuilder {
        var old: Int?
        var new: Int?
        var lines: [DiffLine] = []

        mutating func add(_ raw: String) {
            let text = String(raw.dropFirst())
            switch raw.first {
            case "+":
                lines.append(DiffLine(kind: .addition, oldLineNumber: nil, newLineNumber: new, text: text))
                new = new.map { $0 + 1 }
            case "-":
                lines.append(DiffLine(kind: .deletion, oldLineNumber: old, newLineNumber: nil, text: text))
                old = old.map { $0 + 1 }
            case "\\":
                return   // `\ No newline at end of file`
            default:
                lines.append(DiffLine(kind: .context, oldLineNumber: old, newLineNumber: new, text: text))
                old = old.map { $0 + 1 }
                new = new.map { $0 + 1 }
            }
        }
    }

    /// Zarftaki hunk'ların satır numarası yoktur; ilki `@@` başlıksız da olabilir.
    private static func hunks(lines: [String], numbersKnown: Bool) -> [DiffHunk] {
        var result: [DiffHunk] = []
        var current: HunkBuilder? = numbersKnown ? nil : HunkBuilder()
        func close() {
            if let current, !current.lines.isEmpty { result.append(DiffHunk(header: "", lines: current.lines)) }
        }
        for (index, line) in lines.enumerated() {
            if line.hasPrefix("@@") {
                close()
                current = numbersKnown ? starts(of: line).map { HunkBuilder(old: $0.old, new: $0.new) } : HunkBuilder()
            } else if index < lines.count - 1 || !line.isEmpty {
                current?.add(line)
            }
        }
        close()
        return result
    }

    /// `@@ -3,2 +3,3 @@` → (3, 3)
    private static func starts(of header: String) -> (old: Int, new: Int)? {
        let numbers = header.split(separator: " ").prefix(3).compactMap { token -> Int? in
            guard let sign = token.first, sign == "-" || sign == "+" else { return nil }
            return token.dropFirst().split(separator: ",").first.flatMap { Int($0) }
        }
        return numbers.count == 2 ? (numbers[0], numbers[1]) : nil
    }

    private static func whole(_ content: String, kind: DiffLine.Kind) -> TerminalChatDiff? {
        var lines = content.components(separatedBy: "\n")
        if lines.last?.isEmpty == true { lines.removeLast() }
        return TerminalChatDiff(hunks: [DiffHunk(header: "", lines: lines.enumerated().map { index, text in
            DiffLine(
                kind: kind,
                oldLineNumber: kind == .deletion ? index + 1 : nil,
                newLineNumber: kind == .addition ? index + 1 : nil,
                text: text
            )
        })])
    }

    // MARK: - `*** Begin Patch` zarfı (eski biçim)

    private struct Section {
        let kind: TerminalChatFileChange.Kind
        let path: String
        var movedTo: String?
        var body: [String] = []
    }

    private static let fileHeaders: [(prefix: String, kind: TerminalChatFileChange.Kind)] = [
        ("*** Add File: ", .added), ("*** Update File: ", .edited), ("*** Delete File: ", .deleted),
    ]
    private static let moveHeader = "*** Move to: "
    private static let controlPrefixes = ["*** End of File", "*** Environment ID:", beginMarker]

    /// Metindeki zarfın dosyaları; zarf yoksa ya da kapanmamışsa boş.
    static func changes(envelopeIn text: String, cwd: String) -> [TerminalChatFileChange] {
        guard let start = text.range(of: beginMarker),
              let end = text.range(of: endMarker, range: start.upperBound..<text.endIndex) else { return [] }
        var sections: [Section] = []
        for line in text[start.lowerBound..<end.lowerBound].split(separator: "\n", omittingEmptySubsequences: false) {
            let line = line.hasSuffix("\r") ? String(line.dropLast()) : String(line)
            if let header = fileHeaders.first(where: { line.hasPrefix($0.prefix) }) {
                sections.append(Section(kind: header.kind, path: String(line.dropFirst(header.prefix.count))))
            } else if line.hasPrefix(moveHeader), !sections.isEmpty {
                sections[sections.count - 1].movedTo = String(line.dropFirst(moveHeader.count))
            } else if !sections.isEmpty, !controlPrefixes.contains(where: line.hasPrefix) {
                sections[sections.count - 1].body.append(line)
            }
        }
        return sections.map { change($0, cwd: cwd) }
    }

    private static func change(_ section: Section, cwd: String) -> TerminalChatFileChange {
        let path = CodexCommandSummary.absolute(section.path, cwd: cwd)
        switch section.kind {
        case .added:
            return TerminalChatFileChange(path: path, kind: .added, diff: whole(stripped(section.body, "+"), kind: .addition))
        case .deleted:
            return TerminalChatFileChange(path: path, kind: .deleted, diff: whole(stripped(section.body, "-"), kind: .deletion))
        default:
            let diff = TerminalChatDiff(hunks: hunks(lines: section.body, numbersKnown: false))
            guard let moved = section.movedTo else { return TerminalChatFileChange(path: path, kind: .edited, diff: diff) }
            return TerminalChatFileChange(
                path: CodexCommandSummary.absolute(moved, cwd: cwd), kind: .renamed, previousPath: path, diff: diff
            )
        }
    }

    private static func stripped(_ lines: [String], _ sign: Character) -> String {
        lines.map { $0.first == sign ? String($0.dropFirst()) : $0 }.joined(separator: "\n")
    }
}
