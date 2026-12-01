import Foundation

/// Kabuğun sistem etkileşimleri. View'lar servisleri asla görmez
/// (design/00 §3): dosya/panel dışı her yan etki composition root'un bağladığı
/// bu closure'lardan geçer.
public struct ShellActions {
    /// Klasör seçici (NSOpenPanel) — Settings ve onboarding.
    public let chooseFolder: @MainActor () async -> String?
    /// (repoPath, göreli yol) → Finder'da göster.
    public let reveal: @MainActor (String, String) -> Void
    /// (repoPath, göreli yol) → çöp kutusuna taşı.
    public let trash: @MainActor (String, String) -> Void
    /// Mutlak proje/workspace yolunu Finder'da göster (karar 51).
    public let revealPath: @MainActor (String) -> Void
    /// http/https linkini sistemdeki varsayılan tarayıcıda aç (karar 57).
    public let openURL: @MainActor (URL) -> Void
    /// Dosyayı sistemin varsayılan uygulamasında aç (karar 57).
    public let openPath: @MainActor (String) -> Void
    /// Dosyayı sistemin varsayılan tarayıcısında aç (karar 116).
    public let openInBrowser: @MainActor (String) -> Void

    public init(
        chooseFolder: @escaping @MainActor () async -> String?,
        reveal: @escaping @MainActor (String, String) -> Void,
        trash: @escaping @MainActor (String, String) -> Void,
        revealPath: @escaping @MainActor (String) -> Void = { _ in },
        openURL: @escaping @MainActor (URL) -> Void = { _ in },
        openPath: @escaping @MainActor (String) -> Void = { _ in },
        openInBrowser: @escaping @MainActor (String) -> Void = { _ in }
    ) {
        self.chooseFolder = chooseFolder
        self.reveal = reveal
        self.trash = trash
        self.revealPath = revealPath
        self.openURL = openURL
        self.openPath = openPath
        self.openInBrowser = openInBrowser
    }
}
