import Foundation
import LumiKit

/// Projects ▸ `Remote` bölümünün daraltma durumu — karar 150'nin yerel kümeleriyle
/// aynı gerekçe: yerleşim durumudur, panel yeniden kurulunca ve açılışta korunur.
/// Varsayılan her şey açıktır; birden çok hub aynı anda açık kalabilir.
public struct RemoteSidebarCollapse: Equatable, Sendable {
    public internal(set) var isSectionCollapsed = false
    /// Ağacı kapatılmış hub'ların kimlikleri.
    public internal(set) var hubs: Set<String> = []
    /// `RemoteSidebarKey.project` / `.other` anahtarları.
    public internal(set) var projects: Set<String> = []
    /// `RemoteSidebarKey.agentList` anahtarları.
    public internal(set) var agentLists: Set<String> = []

    public init() {}

    init(state: UIState) {
        isSectionCollapsed = state.sidebarRemoteCollapsed == true
        hubs = Set(state.collapsedRemoteHubs ?? [])
        projects = Set(state.collapsedRemoteProjects ?? [])
        agentLists = Set(state.collapsedRemoteAgentLists ?? [])
    }

    /// Anahtar diskte yokken varsayılan değer yazılmaz (karar 9); bir kez yazıldıktan
    /// sonra boş / `false` da yazılır — merge eski değeri diskte bırakmasın (karar 135).
    func write(to state: inout UIState) {
        if isSectionCollapsed || state.sidebarRemoteCollapsed != nil {
            state.sidebarRemoteCollapsed = isSectionCollapsed
        }
        Self.write(hubs, to: &state.collapsedRemoteHubs)
        Self.write(projects, to: &state.collapsedRemoteProjects)
        Self.write(agentLists, to: &state.collapsedRemoteAgentLists)
    }

    private static func write(_ keys: Set<String>, to field: inout [String]?) {
        guard !keys.isEmpty || field != nil else { return }
        field = keys.sorted()
    }
}

public extension LayoutStore {
    // MARK: - Bölüm

    var isSidebarRemoteCollapsed: Bool { remoteSidebar.isSectionCollapsed }

    func toggleSidebarRemoteCollapsed() {
        updateRemoteSidebar { $0.isSectionCollapsed.toggle() }
    }

    // MARK: - Hub

    func isRemoteHubCollapsed(_ hubId: String) -> Bool {
        remoteSidebar.hubs.contains(hubId)
    }

    func setRemoteHubCollapsed(_ hubId: String, _ collapsed: Bool) {
        updateRemoteSidebar { $0.hubs = collapsed ? $0.hubs.union([hubId]) : $0.hubs.subtracting([hubId]) }
    }

    func toggleRemoteHubCollapsed(_ hubId: String) {
        setRemoteHubCollapsed(hubId, !isRemoteHubCollapsed(hubId))
    }

    // MARK: - Proje, ajan listesi, Other

    func isRemoteProjectCollapsed(hubId: String, path: String) -> Bool {
        remoteSidebar.projects.contains(RemoteSidebarKey.project(hubId: hubId, path: path))
    }

    func toggleRemoteProjectCollapsed(hubId: String, path: String) {
        toggleRemoteKey(RemoteSidebarKey.project(hubId: hubId, path: path), in: \.projects)
    }

    func isRemoteAgentListCollapsed(hubId: String, path: String) -> Bool {
        remoteSidebar.agentLists.contains(RemoteSidebarKey.agentList(hubId: hubId, checkoutPath: path))
    }

    func toggleRemoteAgentListCollapsed(hubId: String, path: String) {
        toggleRemoteKey(RemoteSidebarKey.agentList(hubId: hubId, checkoutPath: path), in: \.agentLists)
    }

    func isRemoteOtherCollapsed(hubId: String) -> Bool {
        remoteSidebar.projects.contains(RemoteSidebarKey.other(hubId: hubId))
    }

    func toggleRemoteOtherCollapsed(hubId: String) {
        toggleRemoteKey(RemoteSidebarKey.other(hubId: hubId), in: \.projects)
    }

    // MARK: - Temizlik

    /// Hub listeden kaldırıldı: kimliği bir daha gelmez, anahtarları diskte birikmesin.
    func forgetRemoteHub(_ hubId: String) {
        updateRemoteSidebar { collapse in
            collapse.hubs = collapse.hubs.subtracting([hubId])
            collapse.projects = collapse.projects.filter { !RemoteSidebarKey.belongs($0, to: hubId) }
            collapse.agentLists = collapse.agentLists.filter { !RemoteSidebarKey.belongs($0, to: hubId) }
        }
    }

    private func toggleRemoteKey(_ key: String, in keys: WritableKeyPath<RemoteSidebarCollapse, Set<String>>) {
        updateRemoteSidebar { $0[keyPath: keys] = $0[keyPath: keys].symmetricDifference([key]) }
    }

    /// Değişmeyen değer ne gözlemcileri uyandırır ne diske yazılır.
    private func updateRemoteSidebar(_ change: (inout RemoteSidebarCollapse) -> Void) {
        var next = remoteSidebar
        change(&next)
        guard next != remoteSidebar else { return }
        remoteSidebar = next
        persist()
    }
}
