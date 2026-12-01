import Foundation
import LumiKit
import Testing
@testable import LumiRemote

/// Karar 163: Mac'te sürükle-bırakla değişen proje sırası telefona yeni bir
/// `projects` anlık görüntüsüyle iner (yalnız sıra değişse de).
@MainActor
struct ProjectReorderBroadcastTests {
    @Test func reorderOnlyChangeRebroadcastsProjects() {
        var base = AppConfig.defaults
        base.sidebarProjectPaths = ["/p/a", "/p/b", "/p/c"]
        var reordered = base
        reordered.sidebarProjectPaths = ["/p/c", "/p/a", "/p/b"]

        #expect(RemoteService.projectsInputsChanged(base, reordered))
    }
}
