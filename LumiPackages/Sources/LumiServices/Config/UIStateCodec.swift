import Foundation
import LumiKit

/// `~/.lumi/ui-state.json` kök nesnesi ↔ `UIState`.
///
/// Legacy/bilinmeyen anahtarlar (`gridColumns`, `activeView`) overlay'e GİRMEZ;
/// `ConfigService`'in ham-dict merge'i onları diskte aynen bırakır (karar 9).
enum UIStateCodec {
    static func decode(_ dict: [String: Any]?) -> UIState {
        var state = UIState.defaults
        guard let dict else { return state }

        if let value = dict["openTabs"] as? [Any] {
            state.openTabs = value.compactMap { $0 as? String }
        }
        if let value = dict["activeTab"] as? String {
            state.activeTab = value
        }
        if let value = JSONValue.bool(dict["leftSidebarOpen"]) {
            state.leftSidebarOpen = value
        }
        if let value = JSONValue.bool(dict["rightSidebarOpen"]) {
            state.rightSidebarOpen = value
        }
        if let layouts = dict["projectGridLayouts"] as? [String: Any] {
            state.projectGridLayouts = layouts.compactMapValues {
                GridLayoutCodec.decode($0 as? [String: Any])
            }
        }
        state.windowBounds = WindowBoundsCodec.decode(dict["windowBounds"] as? [String: Any])
        if let value = JSONValue.bool(dict["windowMaximized"]) {
            state.windowMaximized = value
        }
        // Karar 23/79 (additive): açılışta tüketilecek ajan resume kayıtları.
        if let raw = dict["resumeSessions"] as? [[String: Any]] {
            state.resumeSessions = raw.compactMap(ResumeSessionCodec.decode)
        }
        // K34 (additive): repo-dışı route kimliği. Yoksa nil → activeTab otoritedir.
        if let value = dict["activeRoute"] as? String {
            state.activeRoute = value
        }
        // K34 (additive): panel yerleşimi iki anahtardan okunur. `panelLayout`
        // yoksa nil kalır → LayoutStore eski bool'lardan migrate eder.
        state.panelLayout = PanelLayoutCodec.decode(
            dict["panelLayout"] as? [String: Any],
            visibleSlots: dict["visibleSlots"],
            fallbackLeftOpen: state.leftSidebarOpen,
            fallbackRightOpen: state.rightSidebarOpen
        )
        state.legacyGridColumns = GridLayoutCodec.decodeLegacyColumns(dict["gridColumns"])
        // Karar 61 (additive): arayüz ölçeği. Yoksa nil → %100.
        if let value = JSONValue.double(dict["uiScale"]) {
            state.uiScale = value
        }
        // Karar 63 (additive): arayüz yazı tipi. Yoksa/bozuksa nil → `.system`.
        if let raw = dict["uiFontFamily"] as? String {
            state.uiFontFamily = UIFontFamily(rawValue: raw)
        }
        // Karar 65 (additive): proje → son checkout. Yalnız String/String
        // çiftleri alınır; bozuk girdiler sessizce atılır (karar 9: okuma
        // asla düşmez, eksik alan varsayılana iner).
        if let raw = dict["lastCheckouts"] as? [String: Any] {
            state.lastCheckouts = raw.compactMapValues { $0 as? String }
        }
        // karar 72 (additive): sağ panelin seçili sekmesi. Yoksa nil → Explorer.
        if let raw = dict["projectToolsTab"] as? String {
            state.projectToolsTab = raw
        }
        // Karar 123 (additive): orchestrator Codex thread'i. Yoksa nil → yeni konuşma.
        if let raw = dict["orchestratorCodexThreadID"] as? String, !raw.isEmpty {
            state.orchestratorCodexThreadID = raw
        }
        // Karar 124 (additive): Monitor bölmesi daraltılmış mı. Yoksa nil → açık.
        if let collapsed = JSONValue.bool(dict["orchestratorActivityCollapsed"]) {
            state.orchestratorActivityCollapsed = collapsed
        }
        // Karar 114 (additive): izlenen oturumlar. Yalnız dolu String'ler alınır.
        if let raw = dict["orchestratorWatchedSessions"] as? [Any] {
            state.orchestratorWatchedSessions = raw.compactMap { $0 as? String }.filter { !$0.isEmpty }
        }
        // Karar 137 (additive): task ↔ ajan bağlantıları; bozuk girdi atılır.
        if let raw = dict["taskLinks"] as? [Any] {
            state.taskLinks = raw.compactMap(TaskLinkCodec.decode)
        }
        // Karar 103 (additive): All Terminals yerleşimi ve kart sırası. Yoksa/
        // bozuksa varsayılan; sıradaki String olmayan girdiler atılır.
        state.allTerminalsGridLayout = GridLayoutCodec.decode(dict["allTerminalsGridLayout"] as? [String: Any])
        if let raw = dict["allTerminalsOrder"] as? [Any] {
            state.allTerminalsOrder = raw.compactMap { $0 as? String }
        }
        // Karar 108 (additive): serbest terminal konumları. String olmayan
        // girdiler atılır; üst sınır okumada da uygulanır.
        if let raw = dict["recentLooseLocations"] as? [Any] {
            state.recentLooseLocations = Array(
                raw.compactMap { $0 as? String }.prefix(LooseTerminalLocations.recentLimit)
            )
        }
        // Karar 135 (additive): Custom View'lar ve yerleşimleri.
        if let raw = dict["customViews"] as? [Any] {
            state.customViews = CustomViewCodec.decode(raw)
        }
        if let raw = dict["customViewGridLayouts"] as? [String: Any] {
            state.customViewGridLayouts = raw.compactMapValues { GridLayoutCodec.decode($0 as? [String: Any]) }
        }
        // Karar 150 (additive): Projects panelinin daraltma durumu. Bozuk
        // girdiler atılır; anahtar yoksa nil → her şey açık.
        if let raw = dict["collapsedSidebarProjects"] as? [Any] {
            state.collapsedSidebarProjects = raw.compactMap { $0 as? String }
        }
        if let raw = dict["collapsedSidebarAgentLists"] as? [Any] {
            state.collapsedSidebarAgentLists = raw.compactMap { $0 as? String }
        }
        // Karar 151 (additive): sol üst bölümün satır sırası. Bilinmeyen
        // anahtarları LumiState düşürür; burada yalnız tip süzülür.
        if let raw = dict["sidebarNavigationOrder"] as? [Any] {
            state.sidebarNavigationOrder = raw.compactMap { $0 as? String }
        }
        // Karar 150 eki (additive): Projects ▸ `Other` daraltması. Yoksa nil → açık.
        if let collapsed = JSONValue.bool(dict["sidebarOtherCollapsed"]) {
            state.sidebarOtherCollapsed = collapsed
        }
        // Tasks durum kataloğu (additive): Board kolon daraltmaları.
        if let raw = dict["taskCollapsedColumns"] as? [String: Any] {
            state.taskCollapsedColumns = raw.compactMapValues(JSONValue.bool)
        }
        return state
    }

    static func overlay(_ state: UIState) -> [String: Any] {
        var overlay: [String: Any] = [
            // activeTab nil → açıkça null yazılır (gerçek dosya paritesi)
            "activeTab": state.activeTab ?? NSNull(),
            // K34 (additive): repo tab'ındayken null yazılır — koşullu yazım
            // bir önceki route'u diskte bayat bırakırdı (resumeSessions ile
            // aynı gerekçe). Legacy `activeView` anahtarına DOKUNULMAZ.
            "activeRoute": state.activeRoute ?? NSNull(),
            "openTabs": state.openTabs,
            "leftSidebarOpen": state.leftSidebarOpen,
            "rightSidebarOpen": state.rightSidebarOpen,
            "projectGridLayouts": state.projectGridLayouts.mapValues(GridLayoutCodec.overlay),
            // Karar 23: HER yazımda overlay'e girer — koşullu yazılsaydı merge
            // tüketilmiş (boşaltılmış) listeyi diskte bayat bırakırdı.
            "resumeSessions": state.resumeSessions.map(ResumeSessionCodec.overlay),
        ]
        // Opsiyoneller yalnız DOLU iken yazılır; nil'i `null` diye yazmak eski
        // dosyalarda olmayan bir anahtar üretirdi (karar 9).
        if let bounds = state.windowBounds {
            overlay["windowBounds"] = WindowBoundsCodec.overlay(bounds)
        }
        if let maximized = state.windowMaximized {
            overlay["windowMaximized"] = maximized
        }
        // K34 (additive): iki yeni anahtar birlikte yazılır. `leftSidebarOpen`/
        // `rightSidebarOpen` yukarıda ZATEN `visibleSlots`'un projeksiyonu olarak
        // yazıldı (karar 9) — eski Electron sürümü aynı dosyayı okumaya devam eder.
        if let layout = state.panelLayout {
            overlay["panelLayout"] = PanelLayoutCodec.overlay(layout)
            overlay["visibleSlots"] = PanelLayoutCodec.visibleSlotsOverlay(layout)
        }
        // Karar 61 (additive): yalnız DOLU iken yazılır — %100'de eski
        // dosyalarda olmayan bir anahtar üretilmez (karar 9).
        if let scale = state.uiScale {
            overlay["uiScale"] = scale
        }
        // Karar 63 (additive): yalnız DOLU iken yazılır — varsayılan yüzde eski
        // dosyalarda olmayan bir anahtar üretilmez (karar 9).
        if let family = state.uiFontFamily {
            overlay["uiFontFamily"] = family.rawValue
        }
        // Karar 65 (additive): yalnız DOLU iken yazılır.
        if !state.lastCheckouts.isEmpty {
            overlay["lastCheckouts"] = state.lastCheckouts
        }
        // karar 72 (additive): yalnız DOLU iken yazılır — varsayılan sekmede
        // eski dosyalarda olmayan bir anahtar üretilmez (karar 9).
        if let tab = state.projectToolsTab {
            overlay["projectToolsTab"] = tab
        }
        // Karar 123 (additive): yalnız DOLU iken yazılır (karar 9).
        if let threadID = state.orchestratorCodexThreadID {
            overlay["orchestratorCodexThreadID"] = threadID
        }
        // Karar 124 (additive): hiç dokunulmadıysa yazılmaz (karar 9); bir kez
        // yazıldıktan sonra açık hâli `false` olarak yazılır.
        if let collapsed = state.orchestratorActivityCollapsed {
            overlay["orchestratorActivityCollapsed"] = collapsed
        }
        // nil → yazılmaz; boş liste YAZILIR (merge bayat listeyi diskte bırakmasın).
        if let watched = state.orchestratorWatchedSessions {
            overlay["orchestratorWatchedSessions"] = watched
        }
        if let links = state.taskLinks {
            overlay["taskLinks"] = links.map(TaskLinkCodec.overlay)
        }
        // Karar 103 (additive): ikisi de yalnız DOLU iken yazılır. Sıra boşalınca
        // diskte kalan eski liste zararsızdır: resume listesi (her yazımda
        // yazılır) boştur, eşleşecek oturum doğmaz; ilk dolu yazım onu ezer.
        if let layout = state.allTerminalsGridLayout {
            overlay["allTerminalsGridLayout"] = GridLayoutCodec.overlay(layout)
        }
        if !state.allTerminalsOrder.isEmpty {
            overlay["allTerminalsOrder"] = state.allTerminalsOrder
        }
        // Karar 108 (additive): yalnız DOLU iken yazılır.
        if !state.recentLooseLocations.isEmpty {
            overlay["recentLooseLocations"] = state.recentLooseLocations
        }
        // Karar 135 (additive): anahtar bir kez yazıldıktan sonra boş hâli de
        // yazılır (nil → hiç yazılmaz): merge son silinen view'ı diskte bırakmasın.
        if let views = state.customViews {
            overlay["customViews"] = views.map(CustomViewCodec.overlay)
        }
        if let layouts = state.customViewGridLayouts {
            overlay["customViewGridLayouts"] = layouts.mapValues(GridLayoutCodec.overlay)
        }
        // Karar 150 (additive): karar 135 ile aynı nil/boş kuralı.
        if let paths = state.collapsedSidebarProjects {
            overlay["collapsedSidebarProjects"] = paths
        }
        if let paths = state.collapsedSidebarAgentLists {
            overlay["collapsedSidebarAgentLists"] = paths
        }
        // Karar 151 (additive): hiç sıralanmadıysa anahtar yazılmaz.
        if let order = state.sidebarNavigationOrder {
            overlay["sidebarNavigationOrder"] = order
        }
        // Karar 150 eki (additive): hiç dokunulmadıysa yazılmaz; sonra
        // `false` da yazılır.
        if let collapsed = state.sidebarOtherCollapsed {
            overlay["sidebarOtherCollapsed"] = collapsed
        }
        if let columns = state.taskCollapsedColumns {
            overlay["taskCollapsedColumns"] = columns
        }
        // legacyGridColumns YAZILMAZ: yalnız okuma yönlü migration girdisi;
        // ham `gridColumns` anahtarı merge'le diskte aynen kalır.
        return overlay
    }
}

/// `ui-state.json` → `panelLayout` + `visibleSlots` ↔ `PanelLayout` (K34).
///
/// İki ayrı anahtar kullanılır çünkü görünürlük eski `leftSidebarOpen`/
/// `rightSidebarOpen` bool'larıyla AYNI bilgidir ve tek başına okunabilir
/// kalmalıdır; yerleşim (slot içerikleri + genişlikler) ise yalnız Lumi
/// native'in bildiği additive bir yapıdır.
enum PanelLayoutCodec {
    static func decode(
        _ dict: [String: Any]?,
        visibleSlots: Any?,
        fallbackLeftOpen: Bool,
        fallbackRightOpen: Bool
    ) -> PanelLayout? {
        guard let dict else { return nil }
        let defaults = PanelLayout.defaults
        var slots = defaults.slots
        if let raw = dict["slots"] as? [String: Any] {
            for slot in PanelSlot.allCases {
                guard let ids = raw[slot.rawValue] as? [Any] else { continue }
                slots[slot] = ids.compactMap { ($0 as? String).map(PanelItemID.init(rawValue:)) }
            }
        }
        var widths = defaults.widths
        if let raw = dict["widths"] as? [String: Any] {
            for slot in PanelSlot.allCases {
                guard let value = JSONValue.double(raw[slot.rawValue]) else { continue }
                // K42: sağ yuvadaki eski sabit default yeni default'a taşınır.
                if slot == .right, value == PanelLayout.legacyProjectPanelWidth { continue }
                widths[slot] = value
            }
        }
        // Karar 44 (additive, yalnız Lumi native): anahtar yoksa boş küme.
        let autoReveal = Set(
            ((dict["autoReveal"] as? [Any]) ?? [])
                .compactMap { ($0 as? String).flatMap(PanelSlot.init(rawValue:)) }
        )
        let visible: Set<PanelSlot>
        if let names = visibleSlots as? [Any] {
            visible = Set(names.compactMap { ($0 as? String).flatMap(PanelSlot.init(rawValue:)) })
        } else {
            // Yerleşim var ama görünürlük anahtarı yok → eski bool'lar otoritedir.
            visible = PanelLayout
                .migrating(leftOpen: fallbackLeftOpen, rightOpen: fallbackRightOpen)
                .visibleSlots
        }
        return PanelLayout(
            slots: slots,
            visibleSlots: visible,
            widths: widths,
            autoRevealSlots: autoReveal,
            // Karar 124 (additive): anahtar yoksa varsayılan açık.
            exclusiveRightPanels: JSONValue.bool(dict["exclusiveRight"]) ?? true
        )
    }

    static func overlay(_ layout: PanelLayout) -> [String: Any] {
        var slots: [String: Any] = [:]
        var widths: [String: Any] = [:]
        for slot in PanelSlot.allCases {
            slots[slot.rawValue] = layout.items(in: slot).map(\.rawValue)
            widths[slot.rawValue] = JSONNumber.integral(layout.width(for: slot))
        }
        // Karar 44: `visibleSlots` gibi deterministik sırayla (allCases).
        let autoReveal = PanelSlot.allCases.filter(layout.isAutoReveal).map(\.rawValue)
        var dict: [String: Any] = ["slots": slots, "widths": widths, "autoReveal": autoReveal]
        // Karar 124: varsayılan (açık) değer diske yazılmaz.
        if !layout.exclusiveRightPanels { dict["exclusiveRight"] = false }
        return dict
    }

    /// Deterministik sıra: `.sortedKeys` yalnız sözlükleri sıralar, diziyi değil.
    static func visibleSlotsOverlay(_ layout: PanelLayout) -> [String] {
        PanelSlot.allCases.filter(layout.isVisible).map(\.rawValue)
    }
}

/// Tam sayı değerler Electron gibi "580" yazılsın, "580.0" değil (karar 9).
enum JSONNumber {
    static func integral(_ value: Double) -> Any {
        value.truncatingRemainder(dividingBy: 1) == 0 ? Int(value) : value
    }
}

/// `ui-state.json` → `projectGridLayouts[*]` ↔ `GridLayout`.
enum GridLayoutCodec {
    static func decode(_ dict: [String: Any]?) -> GridLayout? {
        guard let dict,
              let modeRaw = dict["mode"] as? String,
              let count = JSONValue.int(dict["count"]) else {
            return nil
        }
        // Emekli `rows` modu → auto + fit migrasyonu (eski/v1 dosyaları).
        if modeRaw == "rows" {
            return GridLayout(mode: .auto, count: count, heightMode: .fit)
        }
        guard let mode = GridLayout.Mode(rawValue: modeRaw) else { return nil }
        // heightMode yoksa eski algılanan davranış: auto/columns scroll'du.
        let heightMode = (dict["heightMode"] as? String)
            .flatMap(GridLayout.HeightMode.init(rawValue:)) ?? .scroll
        let heightRatio = (dict["heightRatio"] as? String)
            .flatMap(GridLayout.HeightRatio.init(rawValue:)) ?? .half
        return GridLayout(mode: mode, count: count, heightMode: heightMode, heightRatio: heightRatio)
    }

    static func overlay(_ layout: GridLayout) -> [String: Any] {
        // mode/count korunur (karar 9), heightMode/heightRatio eklenir (additive).
        [
            "mode": layout.mode.rawValue,
            "count": layout.count,
            "heightMode": layout.heightMode.rawValue,
            "heightRatio": layout.heightRatio.rawValue,
        ]
    }

    /// Legacy global `gridColumns`: `"auto"` | sayı → migration girdisi.
    /// Yalnız OKUNUR; karşılığı overlay'de yoktur.
    static func decodeLegacyColumns(_ value: Any?) -> GridLayout? {
        guard let value else { return nil }
        if let text = value as? String {
            return text == "auto" ? GridLayout(mode: .auto, count: 2) : nil
        }
        guard let count = JSONValue.int(value) else { return nil }
        return GridLayout(mode: .columns, count: min(max(count, 2), 5))
    }
}

/// `ui-state.json` → `windowBounds` ↔ `WindowBounds`.
enum WindowBoundsCodec {
    static func decode(_ dict: [String: Any]?) -> WindowBounds? {
        guard let dict,
              let x = JSONValue.double(dict["x"]),
              let y = JSONValue.double(dict["y"]),
              let width = JSONValue.double(dict["width"]),
              let height = JSONValue.double(dict["height"]) else {
            return nil
        }
        return WindowBounds(x: x, y: y, width: width, height: height)
    }

    static func overlay(_ bounds: WindowBounds) -> [String: Any] {
        [
            "x": JSONNumber.integral(bounds.x),
            "y": JSONNumber.integral(bounds.y),
            "width": JSONNumber.integral(bounds.width),
            "height": JSONNumber.integral(bounds.height),
        ]
    }
}

/// `ui-state.json` → `resumeSessions[*]` ↔ `ResumeSession` (karar 23).
enum ResumeSessionCodec {
    static func decode(_ dict: [String: Any]?) -> ResumeSession? {
        guard let dict,
              let repoPath = dict["repoPath"] as? String,
              let sessionID = dict["sessionID"] as? String,
              isSafeSessionID(sessionID) else {
            return nil
        }
        // Provider alanı karar 79 öncesinde yoktu; eksik kayıt Claude'dur.
        let provider: AgentProvider
        if let rawProvider = dict["provider"] as? String {
            guard let decoded = AgentProvider(rawValue: rawProvider) else { return nil }
            provider = decoded
        } else {
            provider = .claude
        }
        guard provider == .claude || provider == .codex else { return nil }
        return ResumeSession(
            repoPath: repoPath,
            sessionID: sessionID,
            provider: provider,
            codexHome: dict["codexHome"] as? String,
            // Karar 141: additive anahtar; String olmayan girdi düşer.
            arguments: provider == .claude ? ((dict["arguments"] as? [Any])?.compactMap { $0 as? String } ?? []) : []
        )
    }

    static func overlay(_ session: ResumeSession) -> [String: Any] {
        var result: [String: Any] = [
            "repoPath": session.repoPath,
            "sessionID": session.sessionID,
            "provider": session.provider.rawValue,
        ]
        result["codexHome"] = session.codexHome
        if !session.arguments.isEmpty { result["arguments"] = session.arguments }
        return result
    }

    private static func isSafeSessionID(_ value: String) -> Bool {
        value.range(of: #"^[A-Za-z0-9][A-Za-z0-9._:-]{0,511}$"#, options: .regularExpression) != nil
    }
}

/// Karar 135: `ui-state.json` → `customViews[*]` ↔ `CustomViewState`.
/// Kimliği boş/tekrarlı ya da adı olmayan girdi atılır; sıradaki String
/// olmayan girdiler düşer.
enum CustomViewCodec {
    static func decode(_ raw: [Any]) -> [CustomViewState] {
        var seen = Set<String>()
        return raw.compactMap { item -> CustomViewState? in
            guard let dict = item as? [String: Any],
                  let id = dict["id"] as? String, !id.isEmpty, seen.insert(id).inserted,
                  let name = (dict["name"] as? String).flatMap(CustomViewName.sanitized)
            else { return nil }
            let order = (dict["order"] as? [Any])?.compactMap { $0 as? String } ?? []
            return CustomViewState(id: id, name: name, order: order)
        }
    }

    static func overlay(_ view: CustomViewState) -> [String: Any] {
        ["id": view.id, "name": view.name, "order": view.order]
    }
}
