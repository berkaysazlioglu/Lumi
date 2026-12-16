import Foundation

/// Transkript kayıtlarından chat satırlarına saf dönüşüm (karar 192).
///
/// - Kullanıcı metni/görseli → sağdaki balon (yer tutucular kırpılır).
/// - Asistan metni → soldaki markdown.
/// - Ardışık araç çağrıları (araya asistan metni ya da kullanıcı mesajı
///   girmedikçe; araç sonucu taşıyan user kayıtları grubu bölmez) → TEK araç
///   satırı. Sonuçlar `tool_use_id` ile çağrıya bağlanır: hata bayrağı ve
///   görseller çağrıya iner. `Read`'in okuduğu görselin özgün dosyası
///   (`file_path`) görselin ilk adayıdır.
public enum TerminalChatTimeline {
    private static let blockSeparator = "\n\n"

    public static func entries(from records: [TerminalTranscriptRecord]) -> [TerminalChatEntry] {
        var builder = Builder()
        for record in records {
            switch record.role {
            case .assistant: builder.addAssistant(record)
            case .user: builder.addUser(record)
            }
        }
        return builder.entries.map(\.entry)
    }

    /// Satırlar inşa edilirken değişebilir (araç grubu büyür, sonuç gelir);
    /// bu yüzden ara modelde tutulur.
    private enum Draft {
        case message(TerminalChatEntry)
        case tools(id: String, timestamp: Date?, calls: [TerminalChatToolCall])

        var entry: TerminalChatEntry {
            switch self {
            case .message(let entry):
                return entry
            case let .tools(id, timestamp, calls):
                return TerminalChatEntry(
                    id: id, author: .assistant, text: "", timestamp: timestamp, kind: .tools,
                    images: calls.flatMap(\.images), tools: calls
                )
            }
        }
    }

    private struct Builder {
        var entries: [Draft] = []
        /// Açık araç grubunun `entries` indeksi.
        var openGroup: Int?
        /// `tool_use.id` → (grup indeksi, çağrı indeksi).
        var callIndex: [String: (group: Int, call: Int)] = [:]
        /// Kullanılmış mesaj kimlikleri (aynı kayıtta metin + araç + metin).
        var messageIDs: Set<String> = []

        mutating func addAssistant(_ record: TerminalTranscriptRecord) {
            var texts: [String] = []
            for part in record.parts {
                switch part {
                case .text(let text):
                    texts.append(text)
                case .toolUse(let call):
                    flushAssistantText(&texts, record: record)
                    append(call, record: record)
                case .image, .toolResult:
                    continue
                }
            }
            flushAssistantText(&texts, record: record)
        }

        mutating func addUser(_ record: TerminalTranscriptRecord) {
            var texts: [String] = []
            var images: [TerminalChatImage] = []
            for part in record.parts {
                switch part {
                case .text(let text): texts.append(text)
                case .image(let image): images.append(image)
                case let .toolResult(toolUseID, isError, resultImages):
                    attachResult(toolUseID: toolUseID, isError: isError, images: resultImages)
                case .toolUse: continue
                }
            }
            guard !texts.isEmpty || !images.isEmpty else { return }
            openGroup = nil
            messageIDs.insert(record.id)
            let original = texts.joined(separator: TerminalChatTimeline.blockSeparator)
            let display = TerminalChatImagePlaceholders.display(
                text: original, imageNumbers: Set(images.compactMap(\.pasteNumber))
            )
            entries.append(.message(TerminalChatEntry(
                id: record.id, author: .user, text: display.text, timestamp: record.timestamp,
                copyText: original, images: images, inlineImageNumbers: display.inlineNumbers
            )))
        }

        private mutating func flushAssistantText(_ texts: inout [String], record: TerminalTranscriptRecord) {
            guard !texts.isEmpty else { return }
            openGroup = nil
            let entryID = messageIDs.contains(record.id) ? "\(record.id)#\(entries.count)" : record.id
            messageIDs.insert(entryID)
            entries.append(.message(TerminalChatEntry(
                id: entryID, author: .assistant,
                text: texts.joined(separator: TerminalChatTimeline.blockSeparator), timestamp: record.timestamp
            )))
            texts = []
        }

        private mutating func append(_ call: TerminalChatToolCall, record: TerminalTranscriptRecord) {
            if let group = openGroup, case .tools(let id, let timestamp, var calls) = entries[group] {
                callIndex[call.id] = (group, calls.count)
                calls.append(call)
                entries[group] = .tools(id: id, timestamp: timestamp, calls: calls)
                return
            }
            openGroup = entries.count
            callIndex[call.id] = (entries.count, 0)
            entries.append(.tools(id: "tools:" + record.id, timestamp: record.timestamp, calls: [call]))
        }

        private mutating func attachResult(toolUseID: String, isError: Bool, images: [TerminalChatImage]) {
            guard let location = callIndex[toolUseID],
                  case .tools(let id, let timestamp, var calls) = entries[location.group] else { return }
            var call = calls[location.call]
            call.isError = isError
            call.images = TerminalChatTimeline.preferOriginalFile(images, of: call)
            calls[location.call] = call
            entries[location.group] = .tools(id: id, timestamp: timestamp, calls: calls)
        }
    }

    /// `Read` bir görsel dosyasını okuduysa ilk görselin özgün dosyası odur.
    static func preferOriginalFile(_ images: [TerminalChatImage], of call: TerminalChatToolCall) -> [TerminalChatImage] {
        guard let path = call.filePath, TerminalChatToolSummary.isImagePath(path), let first = images.first else {
            return images
        }
        return [first.with(candidatePaths: [path] + first.candidatePaths)] + images.dropFirst()
    }
}
