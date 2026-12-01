import SwiftUI

/// Settings sekmesinin kimliği ve sırası (Faz 7.3).
///
/// Yeni bir sekme eklemek = `Tabs/` altında bir `SettingsTabContent` dosyası +
/// buraya bir `case` + `descriptor`'da tek satır. Başlık, ikon ve gövde aynı
/// kayıttan okunur; panel kabuğu (`SettingsShell`) ve navigasyon hiç değişmez.
public enum SettingsTab: String, CaseIterable, Identifiable {
    case general
    case agent
    case accounts
    case terminal
    case appearance
    case notifications
    case session
    case usage
    case shortcuts
    case remote
    /// Sürüm, sistem, linkler ve yeni sürüm kontrolü (karar 102). Hep en sonda.
    case about

    public var id: String { rawValue }

    /// Sekmenin TEK kaydı. İkonlar v1 lucide ikonlarının SF Symbol karşılığı.
    var descriptor: SettingsTabDescriptor {
        switch self {
        case .general: .init("General", icon: "folder", GeneralSettingsTab.self)
        case .agent: .init("Agent", icon: "cpu", AgentSettingsTab.self)
        case .accounts: .init("Accounts", icon: "person.crop.circle", AccountsSettingsTab.self)
        case .terminal: .init("Terminal", icon: "terminal", TerminalSettingsTab.self)
        case .appearance: .init("Appearance", icon: "paintpalette", AppearanceSettingsTab.self)
        case .notifications: .init("Notifications", icon: "bell", NotificationsSettingsTab.self)
        case .session: .init("Session", icon: "clock.arrow.circlepath", SessionSettingsTab.self)
        case .usage: .init("Usage", icon: "gauge.with.dots.needle.bottom.50percent", UsageSettingsTab.self)
        case .shortcuts: .init("Shortcuts", icon: "keyboard", ShortcutsSettingsTab.self)
        case .remote: .init("Remote", icon: "iphone.and.arrow.forward", RemoteSettingsTab.self)
        case .about: .init("About", icon: "info.circle", AboutSettingsTab.self)
        }
    }

    var title: String { descriptor.title }
    var icon: String { descriptor.icon }

    /// Sekmenin gövdesi. Her sekme kendi store'unu `@Shell`'den okur, bu yüzden
    /// burada parametre taşınmaz.
    @MainActor
    var content: AnyView { descriptor.makeContent() }
}

/// Bir sekmenin navigasyon kimliği + gövde tipi.
struct SettingsTabDescriptor {
    let title: String
    let icon: String
    let contentType: any SettingsTabContent.Type

    init(_ title: String, icon: String, _ contentType: any SettingsTabContent.Type) {
        self.title = title
        self.icon = icon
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
