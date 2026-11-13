import Foundation

/// Prompt listesinin filtresi (karar 152): arama + proje + model + etiket.
/// Saf değer — store `visible` listesini bununla süzer.
public struct PromptFilter: Sendable, Equatable {
    public enum TagSelection: Sendable, Equatable, Hashable {
        case any
        /// Hiç etiketi olmayanlar (etiketlenmemiş ya da hiçbir etiket uymamış).
        case untagged
        case tag(String)
    }

    public var query: String
    public var project: String?
    /// `PromptRecord.modelLabel` değeri.
    public var model: String?
    public var tag: TagSelection

    public init(query: String = "", project: String? = nil, model: String? = nil, tag: TagSelection = .any) {
        self.query = query
        self.project = project
        self.model = model
        self.tag = tag
    }

    public var isActive: Bool {
        !trimmedQuery.isEmpty || project != nil || model != nil || tag != .any
    }

    private var trimmedQuery: String { query.trimmingCharacters(in: .whitespaces) }

    public func matches(_ record: PromptRecord) -> Bool {
        if let project, record.project != project { return false }
        if let model, record.modelLabel != model { return false }
        switch tag {
        case .any: break
        case .untagged: if !(record.tags ?? []).isEmpty { return false }
        case .tag(let name): if record.tags?.contains(name) != true { return false }
        }
        let needle = trimmedQuery
        guard !needle.isEmpty else { return true }
        return record.text.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }

    public func apply(to records: [PromptRecord]) -> [PromptRecord] {
        isActive ? records.filter(matches) : records
    }
}
