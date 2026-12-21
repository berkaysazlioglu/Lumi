import Foundation
import LumiKit

/// `git` porcelain çıktılarının SAF parse'ı (refactor 3.10): I/O yok, state yok
/// — tamamı birim test edilebilir.
public enum GitPorcelainParser {
    // MARK: - branch --list --no-color

    public static func parseBranches(_ raw: String) -> [GitBranch] {
        raw.split(separator: "\n").compactMap { line in
            guard line.count > 2 else { return nil }
            let isCurrent = line.hasPrefix("* ")
            let name = String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty, !name.hasPrefix("(") else { return nil } // detached HEAD satırı
            return GitBranch(name: name, isCurrent: isCurrent)
        }
    }

    // MARK: - for-each-ref → default branch

    public static func defaultBranch(from names: Set<String>) -> String? {
        if names.contains("main") { return "main" }
        if names.contains("master") { return "master" }
        return nil
    }

    public static func defaultBranch(fromRefOutput raw: String) -> String? {
        let names = Set(raw.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) })
        return defaultBranch(from: names)
    }

    // MARK: - log --pretty=format:%H<US>%h<US>%an<US>%aI<US>%s

    public static func parseCommits(_ raw: String) -> [GitCommit] {
        let dateParser = ISO8601DateFormatter()
        return raw.split(separator: "\n").compactMap { line in
            let parts = line.split(
                separator: "\u{1f}", maxSplits: 4, omittingEmptySubsequences: false
            )
            guard parts.count == 5 else { return nil }
            return GitCommit(
                hash: String(parts[0]),
                shortHash: String(parts[1]),
                message: String(parts[4]),
                author: String(parts[2]),
                date: dateParser.date(from: String(parts[3])) ?? Date(timeIntervalSince1970: 0)
            )
        }
    }

    // MARK: - log -z --decorate=full (graph history, karar 40)

    /// Kayıt ayracı NUL (`-z`), alan ayracı US (`%x1f`):
    /// `%H %h %an %aI %P %D %s`.
    ///
    /// `--decorate=full` altında `%D` ref'leri TAM adla verir
    /// (`HEAD -> refs/heads/main, refs/remotes/origin/main, tag: refs/tags/v1`);
    /// kısa biçim de (`--decorate=short` / bayraksız) kabul edilir, çünkü
    /// kullanıcının `log.decorate` config'i çıktıyı kısaltabilir.
    public static func parseHistory(_ raw: String) -> [GitCommit] {
        let dateParser = ISO8601DateFormatter()
        return raw.split(separator: "\0", omittingEmptySubsequences: true).compactMap { record in
            // 8. alan (`%b` gövde) sonradan eklendi; 7 alanlı kayıt da geçerli.
            let parts = record.split(
                separator: "\u{1f}", maxSplits: 7, omittingEmptySubsequences: false
            )
            guard parts.count == 7 || parts.count == 8 else { return nil }
            let hash = String(parts[0]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !hash.isEmpty else { return nil }
            let parents = parts[4]
                .split(separator: " ", omittingEmptySubsequences: true)
                .map(String.init)
            return GitCommit(
                hash: hash,
                shortHash: String(parts[1]),
                message: String(parts[6]),
                body: parts.count == 8 ? String(parts[7]).trimmingCharacters(in: .whitespacesAndNewlines) : "",
                author: String(parts[2]),
                date: dateParser.date(from: String(parts[3])) ?? Date(timeIntervalSince1970: 0),
                parentHashes: parents,
                references: parseRefs(String(parts[5]))
            )
        }
    }

    /// `rev-parse <rev> … --symbolic-full-name <rev>` çıktısı: ilk satır
    /// hash, ikinci satır ad. İkisinden biri boşsa nil.
    public static func parseRevisionAndName(_ raw: String) -> (hash: String, name: String)? {
        let lines = raw.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard lines.count >= 2 else { return nil }
        return (lines[0], lines[1])
    }

    /// `rev-parse HEAD @{upstream} --symbolic-full-name HEAD --abbrev-ref @{upstream}`
    /// çıktısı: HEAD hash'i, upstream hash'i, HEAD'in tam adı, upstream'in kısa adı.
    public static func parseHeadAndUpstream(
        _ raw: String
    ) -> (headHash: String, upstreamHash: String, headName: String, upstreamName: String)? {
        let lines = raw.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard lines.count == 4 else { return nil }
        return (lines[0], lines[1], lines[2], lines[3])
    }

    /// `%D` dekorasyon listesi → `GitRef`ler.
    ///
    /// Ayraç ", " (virgül + boşluk): git ref adları boşluk içeremez, bu yüzden
    /// ad içindeki bir virgül ayraçla karışmaz.
    public static func parseRefs(_ raw: String) -> [GitRef] {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return [] }
        return trimmed
            .components(separatedBy: ", ")
            .compactMap { parseRef($0.trimmingCharacters(in: .whitespaces)) }
            .sorted(by: refOrder)
    }

    private static func parseRef(_ raw: String) -> GitRef? {
        guard !raw.isEmpty else { return nil }
        if let arrow = raw.range(of: " -> ") {
            let target = String(raw[arrow.upperBound...])
            return GitRef(name: shortBranchName(target), kind: .localBranch, isCurrent: true)
        }
        if raw == "HEAD" {
            // Detached HEAD: işaret ettiği branch yok.
            return GitRef(name: "HEAD", kind: .head, isCurrent: true)
        }
        if raw.hasPrefix("tag: ") {
            let name = String(raw.dropFirst("tag: ".count))
            return GitRef(name: shortTagName(name), kind: .tag)
        }
        if raw.hasPrefix("refs/tags/") {
            return GitRef(name: shortTagName(raw), kind: .tag)
        }
        if raw.hasPrefix("refs/remotes/") {
            let name = String(raw.dropFirst("refs/remotes/".count))
            // `origin/HEAD` sembolik bir işaretçi; kendi rozetini hak etmiyor.
            guard !name.hasSuffix("/HEAD") else { return nil }
            return GitRef(name: name, kind: .remoteBranch)
        }
        if raw.hasPrefix("refs/heads/") {
            return GitRef(name: String(raw.dropFirst("refs/heads/".count)), kind: .localBranch)
        }
        // Kısa biçim (`--decorate=short`): "origin/main" uzak, gerisi yereldir.
        guard !raw.hasSuffix("/HEAD") else { return nil }
        return GitRef(name: raw, kind: raw.contains("/") ? .remoteBranch : .localBranch)
    }

    private static func shortBranchName(_ raw: String) -> String {
        raw.hasPrefix("refs/heads/") ? String(raw.dropFirst("refs/heads/".count)) : raw
    }

    private static func shortTagName(_ raw: String) -> String {
        raw.hasPrefix("refs/tags/") ? String(raw.dropFirst("refs/tags/".count)) : raw
    }

    /// Rozet sırası: checkout edilmiş ref → yerel branch → uzak branch → tag.
    private static func refOrder(_ lhs: GitRef, _ rhs: GitRef) -> Bool {
        func rank(_ ref: GitRef) -> Int {
            if ref.isCurrent { return 0 }
            switch ref.kind {
            case .head: return 0
            case .localBranch: return 1
            case .remoteBranch: return 2
            case .tag: return 3
            }
        }
        let (left, right) = (rank(lhs), rank(rhs))
        return left == right ? lhs.name < rhs.name : left < right
    }

    // MARK: - rev-list --left-right --count HEAD...@{u}  →  "ahead\tbehind"

    public static func parseAheadBehind(_ raw: String) -> (ahead: Int, behind: Int)? {
        let parts = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: { $0 == "\t" || $0 == " " }).compactMap { Int($0) }
        guard parts.count == 2 else { return nil }
        return (parts[0], parts[1])
    }

    // MARK: - diff --shortstat  →  " 3 files changed, 12 insertions(+), 4 deletions(-)"

    /// Eksik parça 0 sayılır (yalnız ekleme varsa "deletions" yazılmaz).
    public static func parseShortStat(_ raw: String) -> (insertions: Int, deletions: Int) {
        func value(before marker: String) -> Int {
            guard let range = raw.range(of: marker) else { return 0 }
            let prefix = raw[..<range.lowerBound]
            let digits = prefix.reversed().drop { $0 == " " }.prefix { $0.isNumber }
            return Int(String(digits.reversed())) ?? 0
        }
        return (value(before: " insertion"), value(before: " deletion"))
    }

    // MARK: - status --porcelain

    public static func parseStatus(_ raw: String) -> [GitFileChange] {
        raw.split(separator: "\n").compactMap { parseStatusLine(String($0)) }
    }

    /// NUL framing preserves Unicode, newlines, quotes and literal " -> " in paths.
    ///
    /// `prefix` (karar 202): checkout git kökünün ALT dizinindeyse `status`
    /// yolları yine köke göre basar; `rev-parse --show-prefix` çıktısı sökülür ki
    /// yollar checkout'a göreli olsun (Explorer rozetleri, `git add`, diff).
    /// Ön ekin dışına düşen girdi atlanır.
    public static func parseStatusZeroTerminated(_ raw: String, prefix: String = "") -> [GitFileChange] {
        let entries = raw.split(separator: "\0", omittingEmptySubsequences: false)
        var index = 0
        var result: [GitFileChange] = []
        while index < entries.count {
            let entry = entries[index]
            index += 1
            guard entry.count >= 4 else { continue }
            let codes = Array(entry.prefix(2))
            // Rename/copy girdisini ikinci bir NUL alanı izler: kaynak yol.
            var source: String?
            if codes.contains("R") || codes.contains("C"), index < entries.count {
                source = String(entries[index])
                index += 1
            }
            guard let path = relative(String(entry.dropFirst(3)), to: prefix) else { continue }
            let status: FileChangeStatus
            if codes.contains("?") { status = .untracked }
            else if codes.contains("R") || codes.contains("C") { status = .renamed }
            else if codes.contains("D") { status = .deleted }
            else if codes.contains("A") { status = .added }
            else { status = .modified }
            result.append(GitFileChange(
                path: path,
                status: status,
                // Kopyanın kaynağı değişmez; yalnız yeniden adlandırmanınki silinir.
                originalPath: codes.contains("R") ? source.flatMap { relative($0, to: prefix) } : nil,
                isConflicted: isUnmerged(codes)
            ))
        }
        return result
    }

    /// Git'in çözülmemiş girdi kodları: taraflardan biri `U`, ya da `AA` / `DD`.
    static func isUnmerged(_ codes: [Character]) -> Bool {
        codes.contains("U") || codes == ["A", "A"] || codes == ["D", "D"]
    }

    static func relative(_ path: String, to prefix: String) -> String? {
        guard !prefix.isEmpty else { return path }
        guard path.hasPrefix(prefix) else { return nil }
        return String(path.dropFirst(prefix.count))
    }

    /// Porcelain v1 satırı → sadeleştirilmiş statü: index+worktree
    /// kodları tek statüye iner; rename'de `to` path'i alınır.
    public static func parseStatusLine(_ line: String) -> GitFileChange? {
        guard line.count >= 4 else { return nil }
        let indexStatus = line[line.startIndex]
        let worktreeStatus = line[line.index(after: line.startIndex)]
        var path = String(line.dropFirst(3))
        if let arrow = path.range(of: " -> ") {
            path = String(path[arrow.upperBound...])
        }
        if path.hasPrefix("\""), path.hasSuffix("\""), path.count >= 2 {
            path = String(path.dropFirst().dropLast())
                .replacingOccurrences(of: "\\\"", with: "\"")
                .replacingOccurrences(of: "\\\\", with: "\\")
        }

        let status: FileChangeStatus
        if indexStatus == "?" {
            status = .untracked
        } else if indexStatus == "R" || worktreeStatus == "R" {
            status = .renamed
        } else if indexStatus == "D" || worktreeStatus == "D" {
            status = .deleted
        } else if indexStatus == "A" {
            status = .added
        } else {
            status = .modified
        }
        return GitFileChange(path: path, status: status)
    }

    // MARK: - diff-tree --name-status -z

    /// `-z` biçimi: `<statü>\0<yol>\0`; rename/copy'de `<statü>\0<kaynak>\0<hedef>\0`.
    /// NUL çerçevesi yolları tırnaksız verir — `-z`'siz çıktıda ASCII dışı ad
    /// `"\303\247..."` diye kaçışlanıyor, liste o kaçışlı adı gösteriyor ve
    /// dosyanın diff'i açılamıyordu (karar 202).
    public static func parseDiffTreeZeroTerminated(_ raw: String) -> [CommitFile] {
        let fields = raw.split(separator: "\0", omittingEmptySubsequences: false)
        var index = 0
        var result: [CommitFile] = []
        while index + 1 < fields.count {
            guard let statusChar = fields[index].first else { break }
            let isPair = statusChar == "R" || statusChar == "C"
            let pathIndex = index + (isPair ? 2 : 1)
            // Sondaki NUL boş bir alan bırakır; yarım kalmış girdi yol sayılmaz.
            guard pathIndex < fields.count, !fields[pathIndex].isEmpty else { break }
            let status: FileChangeStatus
            switch statusChar {
            case "A": status = .added
            case "D": status = .deleted
            case "R", "C": status = .renamed
            default: status = .modified
            }
            result.append(CommitFile(path: String(fields[pathIndex]), status: status))
            index = pathIndex + 1
        }
        return result
    }
}
