import Foundation
import LumiKit

/// Etiket kümesi ve haiku ile etiketleme (karar 152).
///
/// Küme kullanıcınındır: haiku bir küme önerebilir ama hangi etiketlerin
/// kalacağına — ve oyuna/projeye özel etiketlere — kullanıcı karar verir.
/// Etiketleme her zaman o kümeden seçer ve yalnız filtrede görünen kayıtlara
/// uygulanır; böylece tek bir projenin prompt'ları ayrıca etiketlenebilir.
extension PromptLibraryStore {
    /// Tek `claude -p` çağrısındaki prompt sayısı.
    public static let tagBatchSize = 40
    /// Aynı anda koşan çağrı sayısı.
    public static let tagConcurrency = 3
    /// Etiket önerisi için haiku'ya gösterilen örnek sayısı.
    public static let suggestionSampleCount = 150
    /// Etiketleyiciye giden metnin üst sınırı (servis ayrıca kısaltır).
    private static let tagInputCharacters = 600

    private typealias BatchResult = Result<[String: [String]], any Error>

    // MARK: - Küme

    /// Düzenleyicinin taslağını kaydeder. Adı değişen etiket kayıtlarda da
    /// yeniden adlandırılır; kümeden çıkan etiket kayıtlardan silinir ve hiç
    /// etiketi kalmayan kayıt "etiketlenmemiş"e döner.
    public func saveTags(_ draft: [PromptTag]) {
        let updated = PromptTagRules.sanitized(draft)
        let previous = settings.tags
        guard updated != previous else { return }
        let updatedByID = Dictionary(updated.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var renamed: [String: String] = [:]
        var removed = Set<String>()
        for tag in previous {
            if let current = updatedByID[tag.id] {
                if current.name != tag.name { renamed[tag.name] = current.name }
            } else {
                removed.insert(tag.name)
            }
        }
        settings.tags = updated
        persistSettings()
        guard !renamed.isEmpty || !removed.isEmpty else { return }

        let affected = records
            .filter { $0.tags?.contains { renamed[$0] != nil || removed.contains($0) } == true }
            .map(\.id)
        update(affected) { record in
            var tags: [String] = []
            for tag in record.tags ?? [] where !removed.contains(tag) {
                let name = renamed[tag] ?? tag
                if !tags.contains(name) { tags.append(name) }
            }
            record.tags = tags.isEmpty ? nil : tags
        }
        if case .tag(let name) = filter.tag {
            if removed.contains(name) {
                filter.tag = .any
            } else if let current = renamed[name] {
                filter.tag = .tag(current)
            }
        }
    }

    /// Filtrede görünen prompt'lardan (yoksa tümünden) eşit aralıklı bir örnek
    /// alıp haiku'dan 5–15 etiketlik bir küme ister. Taslak döner; kaydetmez.
    public func suggestTags(focus: String) async throws -> [PromptTag] {
        await load()
        let pool = visible.isEmpty ? records : visible
        let step = max(1, pool.count / Self.suggestionSampleCount)
        let samples = stride(from: 0, to: pool.count, by: step)
            .prefix(Self.suggestionSampleCount)
            .map { String(pool[$0].text.prefix(Self.tagInputCharacters)) }
        let suggested = try await tagger.suggestTags(samples: samples, focus: focus)
        // Aynı adlı mevcut etiket kimliğini korur: kaydedilince o etiketin
        // atamaları silinmez.
        let existing = Dictionary(
            settings.tags.map { ($0.name.lowercased(), $0.id) }, uniquingKeysWith: { first, _ in first }
        )
        return suggested.map {
            PromptTag(id: existing[$0.name.lowercased()] ?? $0.id, name: $0.name, detail: $0.detail)
        }
    }

    // MARK: - Etiketleme

    public var isTagging: Bool { tagging != nil }

    /// Filtrede görünen, hiç etiketlenmemiş prompt'ları etiketler.
    public func tagUntagged() {
        startTagging(visible.filter { $0.tags == nil })
    }

    /// Filtrede görünen bütün prompt'ları baştan etiketler (küme değiştiyse).
    public func retagVisible() {
        startTagging(visible)
    }

    public func cancelTagging() {
        taggingTask?.cancel()
    }

    private func startTagging(_ targets: [PromptRecord]) {
        guard taggingTask == nil else { return }
        let tags = settings.tags
        guard !tags.isEmpty else {
            // Etiketlenecek küme yok: önce onu kurdur.
            isTagEditorPresented = true
            return
        }
        guard !targets.isEmpty else {
            toasts.show(.info, title: "Prompts", message: "Nothing to tag in the current filter.")
            return
        }
        let inputs = targets.map { PromptTagInput(id: $0.id, text: String($0.text.prefix(Self.tagInputCharacters))) }
        let batches = stride(from: 0, to: inputs.count, by: Self.tagBatchSize).map {
            Array(inputs[$0..<min($0 + Self.tagBatchSize, inputs.count)])
        }
        tagging = TaggingProgress(done: 0, total: inputs.count)
        taggingTask = Task { [weak self, tagger] in
            var failure: (any Error)?
            await withTaskGroup(of: BatchResult.self) { group in
                var remaining = batches.makeIterator()
                func addNext(to group: inout TaskGroup<BatchResult>) {
                    guard let batch = remaining.next() else { return }
                    group.addTask {
                        do {
                            return .success(try await tagger.assignTags(to: batch, tags: tags))
                        } catch {
                            return .failure(error)
                        }
                    }
                }
                for _ in 0..<Self.tagConcurrency { addNext(to: &group) }
                for await result in group {
                    guard let self, !Task.isCancelled else { break }
                    switch result {
                    case .success(let assignment):
                        self.applyTags(assignment)
                        addNext(to: &group)
                    case .failure(let error):
                        // İlk hata (CLI yok, kota, oturum) sonrakiler için de geçerlidir.
                        failure = error
                    }
                    if failure != nil { break }
                }
                group.cancelAll()
            }
            self?.finishTagging(failure: failure, wasCancelled: Task.isCancelled)
        }
    }

    private func applyTags(_ assignment: [String: [String]]) {
        update(assignment.keys) { record in
            record.tags = assignment[record.id]
        }
        tagging?.done += assignment.count
    }

    private func finishTagging(failure: (any Error)?, wasCancelled: Bool) {
        let done = tagging?.done ?? 0
        tagging = nil
        taggingTask = nil
        if let failure {
            let detail = (failure as? LumiError)?.localizedDescription ?? failure.localizedDescription
            toasts.show(.error, title: "Prompts", message: done > 0 ? "\(detail) (\(done) tagged before the error)" : detail)
        } else if wasCancelled {
            toasts.show(.info, title: "Prompts", message: "Tagging stopped — \(done) prompts tagged.")
        } else {
            toasts.show(.success, title: "Prompts", message: "Tagged \(done) prompts.")
        }
    }
}
