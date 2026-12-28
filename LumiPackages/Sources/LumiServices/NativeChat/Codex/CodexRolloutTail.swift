import Foundation
import LumiKit

/// Tek bir Codex thread'inin takibi (karar 214): dosyayı bulur (Codex onu ilk
/// prompt'ta yaratır), baştan okur, sonra eklenenleri verir. Dosya kısalır,
/// değişir ya da thread yeni bir parçaya geçerse baştan okunur.
///
/// Değer tipidir: her adım `ioQueue`'da koşar ve yeni durumu döner — büyük bir
/// rollout'un ilk okuması concurrency havuzunu tutmaz (karar 86, 207).
struct CodexRolloutTail: Sendable {
    /// Aranan dosya için dizin taraması kaç yoklamada bir (500 ms'de ~5 sn).
    private static let searchInterval = 10
    /// Bu kadar boş taramadan sonra seyrelir (~1 dk → ~30 sn'de bir).
    private static let eagerAttempts = 120
    private static let patientSearchInterval = 60
    /// Büyümeyen dosyanın hâlâ thread'in güncel parçası olduğu bu aralıkla sorulur.
    private static let recheckInterval = 10
    private static let maxSegments = 32

    private static let ioQueue = DispatchQueue(label: "com.lumi.codex-rollout", qos: .userInitiated)

    let locator: CodexRolloutLocator
    let threadID: String
    let hint: String?
    let cwd: String

    private var file: URL?
    private var fileNumber: UInt64 = 0
    private var position = CodexRolloutReader.Position()
    private var decoder: CodexRolloutDecoder
    private var attempts = 0
    private var idlePolls = 0
    /// İlk anlık görüntü verildi (dosya yokken boş).
    private var hasReported = false

    init(
        locator: CodexRolloutLocator, threadID: String, hint: String?, cwd: String,
        resumingAt cursor: TerminalChatTranscriptCursor?
    ) {
        self.locator = locator
        self.threadID = threadID
        self.hint = hint
        self.cwd = cwd
        decoder = cursor?.codex?.decoder ?? CodexRolloutDecoder(cwd: cwd)
        guard let cursor, let resumed = cursor.codex else { return }
        file = URL(fileURLWithPath: resumed.path)
        fileNumber = resumed.fileNumber
        position = CodexRolloutReader.Position(offset: cursor.offset, index: cursor.lineIndex)
        hasReported = true
    }

    /// Tek yoklama adımı.
    func advanced() async -> (tail: CodexRolloutTail, update: TerminalChatTranscriptUpdate?) {
        await withCheckedContinuation { continuation in
            Self.ioQueue.async {
                var tail = self
                let update = tail.poll()
                continuation.resume(returning: (tail, update))
            }
        }
    }

    mutating func poll() -> TerminalChatTranscriptUpdate? {
        guard let file else { return search() }
        guard let status = Status(file), status.number == fileNumber, status.size >= position.offset else {
            self.file = nil
            attempts = 0
            return search()
        }
        guard status.size > position.offset else { return recheck(file) }
        idlePolls = 0
        let start = position
        let read = CodexRolloutReader.read(file, sessionID: threadID, from: position, decoder: &decoder)
        position = read.position
        // Yarım satır: kalınan yer değişmedi.
        return position == start ? nil : update(.append(read.records))
    }

    // MARK: - Dosyayı bulma

    private mutating func search() -> TerminalChatTranscriptUpdate? {
        let interval = attempts < Self.eagerAttempts ? Self.searchInterval : Self.patientSearchInterval
        let searchesDirectories = attempts.isMultiple(of: interval)
        attempts += 1
        // Başlığı henüz yazılmamış dosya da "yok" sayılır: üst parçayı o anar.
        if let found = locator.locate(threadID: threadID, hint: hint, searchesDirectories: searchesDirectories),
           let update = open(found) {
            return update
        }
        guard !hasReported else { return nil }
        hasReported = true
        return TerminalChatTranscriptUpdate(event: .snapshot([]), cursor: TerminalChatTranscriptCursor(offset: 0, lineIndex: 0))
    }

    /// Geri sarma thread'i yeni bir dosyaya taşıyabilir.
    private mutating func recheck(_ file: URL) -> TerminalChatTranscriptUpdate? {
        idlePolls += 1
        guard idlePolls.isMultiple(of: Self.recheckInterval),
              let current = locator.locate(threadID: threadID, hint: nil, searchesDirectories: false),
              current.resolvingSymlinksInPath() != file.resolvingSymlinksInPath() else { return nil }
        return open(current)
    }

    // MARK: - Baştan okuma

    private mutating func open(_ found: URL) -> TerminalChatTranscriptUpdate? {
        guard let status = Status(found), let header = CodexRolloutReader.header(of: found) else { return nil }
        file = found
        fileNumber = status.number
        idlePolls = 0
        attempts = 0
        hasReported = true
        decoder = CodexRolloutDecoder(cwd: cwd)
        var records = inheritedRecords(header: header, of: found)
        let read = CodexRolloutReader.read(found, sessionID: threadID, from: .init(), decoder: &decoder)
        position = read.position
        records += read.records
        return update(.snapshot(records))
    }

    private struct Segment {
        let file: URL
        let end: UInt64
    }

    /// Çatallanan / geri sarılan thread'in başı başka dosyalardadır
    /// (`history_base`): en eski parçadan başlayarak okunur.
    private mutating func inheritedRecords(header: [String: Any], of file: URL) -> [TerminalTranscriptRecord] {
        var segments: [Segment] = []
        var seen: Set<String> = [file.path]
        var header: [String: Any]? = header
        var isComplete = true
        while let base = header?["history_base"] as? [String: Any] {
            guard segments.count < Self.maxSegments, let id = base["thread_id"] as? String,
                  let end = (base["end_byte_offset"] as? NSNumber)?.uint64Value,
                  let source = locator.rollout(physicalID: id), seen.insert(source.path).inserted else {
                isComplete = false
                break
            }
            segments.append(Segment(file: source, end: end))
            header = CodexRolloutReader.header(of: source)
        }
        var records = isComplete ? [] : [Self.missingHistory]
        for segment in segments.reversed() {
            records += CodexRolloutReader.read(
                segment.file, sessionID: threadID, from: .init(), upTo: segment.end, decoder: &decoder
            ).records
        }
        return records
    }

    private static let missingHistory = TerminalTranscriptRecord(
        id: "codex-history-missing", role: .system, timestamp: nil,
        parts: [.alert(TerminalChatAlert(tone: .info, text: "Part of this chat's history couldn't be loaded."))]
    )

    private func update(_ event: TerminalChatTranscriptEvent) -> TerminalChatTranscriptUpdate {
        TerminalChatTranscriptUpdate(event: event, cursor: TerminalChatTranscriptCursor(
            offset: position.offset, lineIndex: position.index,
            codex: file.map { CodexRolloutCursor(path: $0.path, fileNumber: fileNumber, decoder: decoder) }
        ))
    }

    private struct Status {
        let size: UInt64
        let number: UInt64

        init?(_ file: URL) {
            guard let attributes = try? FileManager.default.attributesOfItem(atPath: file.path),
                  let size = attributes[.size] as? NSNumber,
                  let number = attributes[.systemFileNumber] as? NSNumber else { return nil }
            self.size = size.uint64Value
            self.number = number.uint64Value
        }
    }
}
