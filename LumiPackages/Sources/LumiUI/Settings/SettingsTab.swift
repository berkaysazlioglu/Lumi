import SwiftUI

/// Settings sekmesinin kimliği ve sırası (Faz 7.3).
///
/// Yeni bir sekme eklemek = `Tabs/` altında bir `SettingsTabContent` dosyası +
/// buraya bir `case` + `descriptor`'da tek satır. Başlık, ikon ve gövde aynı
/// kayıttan okunur; panel kabuğu (`SettingsShell`) ve navigasyon hiç değişmez.
///
/// Sıra navigasyondaki sıradır (karar 187): sekmeler gruplarının içinde bu
/// sırayla dizilir.
public enum SettingsTab: String, CaseIterable, Identifiable {
    case general
    case accounts
    case remote
    case agent
    case session
    case usage
    case terminal
    case chat
    case appearance
    case notifications
    case shortcuts
    /// Sürüm, sistem, linkler ve yeni sürüm kontrolü (karar 102). Hep en sonda.
    case about

    public var id: String { rawValue }

    /// Sekmenin TEK kaydı. İkonlar v1 lucide ikonlarının SF Symbol karşılığı.
    var descriptor: SettingsTabDescriptor {
        switch self {
        case .general: .init("General", icon: "folder", group: .setUp, GeneralSettingsTab.self)
        case .accounts: .init("Accounts", icon: "person.crop.circle", group: .setUp, AccountsSettingsTab.self)
        case .remote: .init("Remote", icon: "iphone.and.arrow.forward", group: .setUp, RemoteSettingsTab.self)
        case .agent: .init("Agent", icon: "cpu", group: .agents, AgentSettingsTab.self)
        case .session: .init("Session", icon: "clock.arrow.circlepath", group: .agents, SessionSettingsTab.self)
        case .usage:
            .init("Usage", icon: "gauge.with.dots.needle.bottom.50percent", group: .agents, UsageSettingsTab.self)
        case .terminal: .init("Terminal", icon: "terminal", group: .interface, TerminalSettingsTab.self)
        case .chat: .init("Chat", icon: "bubble.left.and.text.bubble.right", group: .interface, ChatSettingsTab.self)
        case .appearance: .init("Appearance", icon: "paintpalette", group: .interface, AppearanceSettingsTab.self)
        case .notifications: .init("Notifications", icon: "bell", group: .interface, NotificationsSettingsTab.self)
        case .shortcuts: .init("Shortcuts", icon: "keyboard", group: .interface, ShortcutsSettingsTab.self)
        case .about: .init("About", icon: "info.circle", group: .footer, AboutSettingsTab.self)
        }
    }

    var title: String { descriptor.title }
    var icon: String { descriptor.icon }
    var group: SettingsTabGroup { descriptor.group }

    /// Sekmenin gövdesi. Her sekme kendi store'unu `@Shell`'den okur, bu yüzden
    /// burada parametre taşınmaz.
    @MainActor
    var content: AnyView { descriptor.makeContent() }
}

/// Navigasyonun başlıklı grupları (karar 187, Orca paritesi). Grupların
/// sırası navigasyondaki sıradır; `footer` başlıksızdır ve navigasyonun
/// dibine sabitlenir (About).
enum SettingsTabGroup: CaseIterable {
    case setUp
    case agents
    case interface
    case footer

    /// Navigasyonda büyük harfle çizilen başlık; `nil` → başlıksız grup.
    var title: String? {
        switch self {
        case .setUp: "Set Up"
        case .agents: "Agents"
        case .interface: "Interface"
        case .footer: nil
        }
    }

    /// Grubun sekmeleri, `SettingsTab.allCases` sırasıyla.
    var tabs: [SettingsTab] { SettingsTab.allCases.filter { $0.group == self } }
}

/// Bir sekmenin navigasyon kimliği + grubu + gövde tipi.
struct SettingsTabDescriptor {
    let title: String
    let icon: String
    let group: SettingsTabGroup
    let contentType: any SettingsTabContent.Type

    init(_ title: String, icon: String, group: SettingsTabGroup, _ contentType: any SettingsTabContent.Type) {
        self.title = title
        self.icon = icon
        self.group = group
        self.contentType = contentType
    }

    /// Descriptor'ın `makeView`'ı — `AnyView` yalnız burada (karar 33).
    @MainActor
    func makeContent() -> AnyView {
        AnyView(contentType.init())
    }
}

/// Bir sekme gövdesinin sözleşmesi: parametresiz kurulur (bağlamı
/// `@Shell`'den okur) ve hangi sekmeye ait olduğunu bilir.
///
/// `SettingsTabDescriptor` gövdeyi bu sözleşmeyle kurar; `tab`, kayıt ile
/// gövdenin ayrışmadığını test edilebilir kılar (`SettingsTabTests`).
@MainActor
protocol SettingsTabContent: View {
    static var tab: SettingsTab { get }
    init()
}
