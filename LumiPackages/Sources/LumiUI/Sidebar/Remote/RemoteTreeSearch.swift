import Foundation
import LumiKit
import LumiState

/// Projects panelinin arama kutusunun uzak ağaçtaki karşılığı. Kural yerel ağacınkidir:
/// içinde eşleşme olan proje (ya da `Other` dizini) bütünüyle kalır.
struct RemoteTreeSearch: Equatable {
    let query: String

    init(_ text: String) {
        query = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    var isActive: Bool { !query.isEmpty }

    func includes(_ hub: RemoteHubInfo, snapshot: RemoteHubSnapshot?) -> Bool {
        guard isActive, !matches(hub.name) else { return true }
        guard let snapshot else { return false }
        let filtered = filtered(snapshot, of: hub)
        return !filtered.projects.isEmpty || !filtered.others.isEmpty
    }

    /// Hub'ın adı eşleşiyorsa ağacın tamamı.
    func filtered(_ snapshot: RemoteHubSnapshot, of hub: RemoteHubInfo) -> RemoteHubSnapshot {
        guard isActive, !matches(hub.name) else { return snapshot }
        var result = snapshot
        result.projects = snapshot.projects.filter { project in
            matches(project.name) || project.checkouts.contains { checkout in
                matches(project.title(of: checkout)) || matches(checkout.branch) || hasAgent(checkout.agentIds, in: snapshot)
            }
        }
        result.others = snapshot.others.filter { matches($0.label) || hasAgent($0.agentIds, in: snapshot) }
        return result
    }

    private func hasAgent(_ ids: [String], in snapshot: RemoteHubSnapshot) -> Bool {
        snapshot.sessions(of: ids).contains { matches($0.displayTitle) }
    }

    private func matches(_ text: String?) -> Bool {
        text?.lowercased().contains(query) == true
    }
}

extension RemoteControllerStore {
    /// Arama kapalıyken anlık görüntüler okunmaz: çağıran görünüm hub akışıyla uyanmasın.
    func hubs(matching search: RemoteTreeSearch) -> [RemoteHubInfo] {
        guard search.isActive else { return hubs }
        return hubs.filter { search.includes($0, snapshot: snapshots[$0.id]) }
    }
}
