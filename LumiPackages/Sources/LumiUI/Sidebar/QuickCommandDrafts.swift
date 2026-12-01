import LumiKit

/// `QuickCommandsOverlay`'in taslak durumu (karar 92/93) — view'dan ayrık,
/// saf bir değer tipi; diske yazma çağıranın (`QuickCommandStore`) işidir.
///
/// Düzenlemeler kaydedilene kadar taslaktır: komutlar arasında gezinmek
/// yarım kalan düzenlemeyi kaybetmez, modal kapanınca taslaklar atılır.
/// Listenin başında projenin tek `Start App` girişi sabit durur — kayıtlı
/// değilse boş bir taslak açılır (karar 93).
struct QuickCommandDrafts: Equatable {
    /// Projenin kayıtlı komutlarının o anki görüntüsü (store'dan okunur).
    struct Saved {
        let commands: [ProjectQuickCommand]

        var startApp: ProjectQuickCommand? { commands.first { $0.role == .startApp } }
        var actions: [ProjectQuickCommand] { commands.filter { $0.role == .action } }

        func command(_ id: String) -> ProjectQuickCommand? {
            commands.first { $0.id == id }
        }
    }

    /// Silmenin çağırana bıraktığı iş.
    enum Removal: Equatable {
        /// Start App temizlendi: kayıtlıysa diskten silinir, ardından
        /// `selectStartApp(in:projectPath:)` boş bir taslakla yeniden seçer.
        case startApp(deleteSaved: Bool)
        /// Action silindi; seçim zaten bir sonrakine geçti.
        case action(deleteSaved: Bool)
    }

    var selectedID: String?
    /// Düzenlenmiş (ya da hiç kaydedilmemiş) komutların taslakları.
    private(set) var drafts: [String: ProjectQuickCommand] = [:]
    /// Kaydedilmemiş yeni action'lar, eklenme sırasıyla.
    private(set) var newIDs: [String] = []
    /// Kayıtlı Start App yoksa bu oturumda açılan boş taslağın kimliği.
    private(set) var startAppDraftID: String?

    // MARK: - Sorgular

    /// Komutun çizilecek hâli: taslak varsa o, yoksa kayıtlı olan.
    func command(_ id: String, in saved: Saved) -> ProjectQuickCommand? {
        drafts[id] ?? saved.command(id)
    }

    func hasChanges(_ id: String, in saved: Saved) -> Bool {
        guard let draft = drafts[id] else { return false }
        guard let stored = saved.command(id) else {
            // Boş Start App taslağı değişiklik değildir — "Not set" der.
            guard draft.role == .startApp else { return true }
            return !draft.script.isEmpty || !draft.request.isEmpty
        }
        return draft != stored
    }

    /// Kayıtlı action'lar (taslaklarıyla) + kaydedilmemiş yeniler.
    func rows(in saved: Saved) -> [ProjectQuickCommand] {
        saved.actions.map { drafts[$0.id] ?? $0 } + newIDs.compactMap { drafts[$0] }
    }

    /// Kayıtlı Start App'in ya da bu oturumun boş taslağının kimliği.
    func startAppID(in saved: Saved) -> String {
        saved.startApp?.id ?? startAppDraftID ?? ""
    }

    // MARK: - Seçim

    /// Önce kayıtlı Start App, yoksa ilk action, o da yoksa boş Start App.
    mutating func selectInitial(in saved: Saved, projectPath: String) {
        if saved.startApp == nil, let first = saved.actions.first {
            selectedID = first.id
        } else {
            selectStartApp(in: saved, projectPath: projectPath)
        }
    }

    mutating func selectStartApp(in saved: Saved, projectPath: String) {
        if let stored = saved.startApp {
            selectedID = stored.id
            return
        }
        if let startAppDraftID, drafts[startAppDraftID] != nil {
            selectedID = startAppDraftID
            return
        }
        let draft = ProjectQuickCommand.startApp(projectPath: projectPath)
        drafts[draft.id] = draft
        startAppDraftID = draft.id
        selectedID = draft.id
    }

    // MARK: - Düzenleme

    mutating func update(_ command: ProjectQuickCommand) {
        drafts[command.id] = command
    }

    mutating func addAction(projectPath: String) {
        let command = ProjectQuickCommand(projectPath: projectPath, name: "", script: "")
        drafts[command.id] = command
        newIDs.append(command.id)
        selectedID = command.id
    }

    mutating func discard(_ id: String) {
        drafts[id] = nil
    }

    /// `submitted` diske yazıldı. Kayıt sırasında kullanıcı yazmaya devam
    /// ettiyse taslak korunur; boşaltılıp kaydedilen Start App silinmiştir
    /// (karar 93) — yerine boş taslak açılır.
    mutating func didSave(_ submitted: ProjectQuickCommand, in saved: Saved, projectPath: String) {
        if drafts[submitted.id] == submitted { drafts[submitted.id] = nil }
        newIDs.removeAll { $0 == submitted.id }
        guard submitted.role == .startApp, saved.command(submitted.id) == nil else { return }
        startAppDraftID = nil
        selectStartApp(in: saved, projectPath: projectPath)
    }

    /// Taslağı düşürür ve seçimi taşır; diske dokunmaz.
    mutating func remove(_ id: String, in saved: Saved) -> Removal {
        let isSaved = saved.command(id) != nil
        let isStartApp = command(id, in: saved)?.role == .startApp
        drafts[id] = nil
        newIDs.removeAll { $0 == id }
        if isStartApp {
            startAppDraftID = nil
            return .startApp(deleteSaved: isSaved)
        }
        selectedID = rows(in: saved).first { $0.id != id }?.id
        return .action(deleteSaved: isSaved)
    }
}
