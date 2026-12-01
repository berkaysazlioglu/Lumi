import Foundation

/// Source Control sekmesinin bölümü (Git ve Plastic ortak). Ham değer
/// `ui-state.json`'daki additive `sourceControlSection` anahtarıdır.
public enum SourceControlSection: String, CaseIterable, Sendable {
    case changes
    case history

    public var title: String {
        switch self {
        case .changes: "Changes"
        case .history: "History"
        }
    }
}

/// Source Control'ün bölüm seçimi ve Changes daraltması — sağ panel
/// sekmesiyle (karar 72) aynı gerekçeyle yerleşim durumudur: view
/// `@State`'indeyken sekme değişince, panel kapanıp açılınca (auto-reveal
/// dahil) ve her açılışta sıfırlanıyordu.
///
/// Intent'ler idempotenttir: değişmeyen değer ne gözlemcileri uyandırır ne
/// diske yazılır.
public extension LayoutStore {
    func setSourceControlSection(_ section: SourceControlSection) {
        guard section != sourceControlSection else { return }
        sourceControlSection = section
        hasSourceControlSectionKey = true
        persist()
    }

    func setSourceControlChangesCollapsed(_ collapsed: Bool) {
        guard collapsed != isSourceControlChangesCollapsed else { return }
        isSourceControlChangesCollapsed = collapsed
        hasSourceControlChangesCollapsedKey = true
        persist()
    }

    func toggleSourceControlChangesCollapsed() {
        setSourceControlChangesCollapsed(!isSourceControlChangesCollapsed)
    }
}
