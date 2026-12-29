import Foundation

// Mac'ten Mac'e remote'un controller tarafı (docs/design/08-mac-remote.md).
// Tel biçimi LumiRemote'taki `RemoteControllerWire`'da çözülür; bu tipler UI'ın gördüğü hâlidir.

/// Relay directory'sindeki bir hub.
public struct RemoteHubInfo: Sendable, Equatable, Identifiable {
    public let id: String
    public var name: String
    public var isOnline: Bool
    public var lastSeenAt: Date?
    public var controllerCount: Int
    /// Adresle eklenen hub'ın adresi (karar 216); sunucudan görülen hub'da `nil`.
    public var address: String?
    /// Sabitlenen kimliğin parmak izi (yalnız adresle eklenen hub).
    public var fingerprint: String?

    public var isDirect: Bool { address != nil }

    public init(id: String, name: String, isOnline: Bool, lastSeenAt: Date? = nil, controllerCount: Int = 0,
                address: String? = nil, fingerprint: String? = nil) {
        self.id = id
        self.name = name
        self.isOnline = isOnline
        self.lastSeenAt = lastSeenAt
        self.controllerCount = controllerCount
        self.address = address
        self.fingerprint = fingerprint
    }
}

/// Hub'daki bir terminal (telefonun `sessions` öğesi).
public struct RemoteSessionInfo: Sendable, Equatable, Identifiable {
    public let id: String
    public var title: String?
    public var repoName: String
    /// `TerminalStatus.rawValue` (`working`, `idle`, `waiting`…).
    public var status: String
    public var provider: AgentProvider?
    public var awaitingDecision: Bool
    public var lastActivityAt: Date?
    /// Hub tam chat'i sunuyor (karar 215); eski hub'da `nil`.
    public var chat: RemoteChatDescriptor?

    public init(
        id: String, title: String? = nil, repoName: String, status: String,
        provider: AgentProvider? = nil, awaitingDecision: Bool = false, lastActivityAt: Date? = nil,
        chat: RemoteChatDescriptor? = nil
    ) {
        self.id = id
        self.title = title
        self.repoName = repoName
        self.status = status
        self.provider = provider
        self.awaitingDecision = awaitingDecision
        self.lastActivityAt = lastActivityAt
        self.chat = chat
    }
}

/// Hub'ın Projects ağacındaki bir checkout (kök / workspace / worktree).
public struct RemoteCheckoutNode: Sendable, Equatable, Identifiable {
    public var id: String { path }
    public let path: String
    public var title: String
    public var kind: String
    public var branch: String?
    public var agentIds: [String]

    /// Projenin kendi kökü (workspace / worktree değil).
    public var isOriginal: Bool { kind == ProjectCheckoutNode.Kind.original.rawValue }

    public init(path: String, title: String, kind: String, branch: String? = nil, agentIds: [String] = []) {
        self.path = path
        self.title = title
        self.kind = kind
        self.branch = branch
        self.agentIds = agentIds
    }
}

public struct RemoteProjectNode: Sendable, Equatable, Identifiable {
    public var id: String { path }
    public let path: String
    public var name: String
    public var checkouts: [RemoteCheckoutNode]
    /// Proje kimlik rengi (karar 120, `ProjectColor.rawValue`) ve ikonu (`sf:…` / `emoji:…`).
    public var color: String?
    public var icon: String?
    /// Kök checkout'a verilen başlık (karar 120); verilmemişse `nil`.
    public var rootTitle: String?

    public init(
        path: String, name: String, checkouts: [RemoteCheckoutNode],
        color: String? = nil, icon: String? = nil, rootTitle: String? = nil
    ) {
        self.path = path
        self.name = name
        self.checkouts = checkouts
        self.color = color
        self.icon = icon
        self.rootTitle = rootTitle
    }

    /// Checkout'un gösterilecek başlığı. Hub kökün başlığını `appearance`'ta ayrı
    /// yollar; ağaçtaki `title` kökte her zaman varsayılandır.
    public func title(of checkout: RemoteCheckoutNode) -> String {
        guard checkout.isOriginal, let rootTitle, !rootTitle.isEmpty else { return checkout.title }
        return rootTitle
    }
}

/// Projects ▸ Other — projesiz terminaller dizinlerine göre (karar 108).
public struct RemoteOtherGroup: Sendable, Equatable, Identifiable {
    public var id: String { path }
    public let path: String
    public var label: String
    public var agentIds: [String]

    public init(path: String, label: String, agentIds: [String]) {
        self.path = path
        self.label = label
        self.agentIds = agentIds
    }
}

/// Bağlı bir hub'ın son bilinen hâli.
public struct RemoteHubSnapshot: Sendable, Equatable {
    public var sessions: [RemoteSessionInfo]
    public var projects: [RemoteProjectNode]
    public var others: [RemoteOtherGroup]

    public init(sessions: [RemoteSessionInfo] = [], projects: [RemoteProjectNode] = [], others: [RemoteOtherGroup] = []) {
        self.sessions = sessions
        self.projects = projects
        self.others = others
    }

    public func session(_ id: String) -> RemoteSessionInfo? {
        sessions.first { $0.id == id }
    }

    /// Terminalin durduğu checkout'un yolu (Projects ağacından); serbest terminalde nil.
    public func checkoutPath(of sessionId: String) -> String? {
        projects.lazy.flatMap(\.checkouts).first { $0.agentIds.contains(sessionId) }?.path
    }
}

/// Bir hub'a bağlantının durumu.
public enum RemoteHubLinkState: Sendable, Equatable {
    case disconnected
    /// Şifre doğrulanıyor / bağlanılıyor.
    case connecting
    case connected
    /// Hub şifreyi reddetti (`wrong_password`, `locked`…) — otomatik yeniden denenmez.
    case rejected(reason: String)
    /// Hub çevrimdışı; yeniden çevrimiçi olunca kendiliğinden bağlanılır.
    case waitingForHub

    public var isConnected: Bool { self == .connected }
}

/// Uzak terminal aynasına giden parça: `isSnapshot` ise emülatör baştan kurulur (scrollback).
public struct RemoteTerminalChunk: Sendable, Equatable {
    public let data: Data
    public let cols: Int?
    public let rows: Int?
    public let isSnapshot: Bool

    public init(data: Data, cols: Int? = nil, rows: Int? = nil, isSnapshot: Bool) {
        self.data = data
        self.cols = cols
        self.rows = rows
        self.isSnapshot = isSnapshot
    }
}

/// Hub'da açılacak terminalin türü.
public enum RemoteSessionKind: Sendable, Equatable {
    /// Claude (isteğe bağlı model kısayoluyla, karar 121/133).
    case claude(model: ClaudeModelAlias?)
    /// Düz shell.
    case shell
}

/// Uzak terminalin okunmuş hâli: Claude terminalinde yapılandırılmış transcript,
/// diğerlerinde ekranın (scrollback dahil) düz metni.
public enum RemoteTerminalReading: Sendable, Equatable {
    case transcript([ChatMessage])
    case screen(String)
}

/// Uzak Claude terminalinin chat akışının bir olayı — telefonun chat hattıyla aynı
/// frame'ler (karar 88/104/105/130): `chat`, `chat_append`, `chat_status`, `prompt`.
public enum RemoteChatEvent: Sendable, Equatable {
    /// Tam liste; `hasEarlier` ise frame bütçesi yüzünden eski mesajlar düştü.
    case snapshot([ChatMessage], hasEarlier: Bool)
    /// Kuyruğa gelen mesajlar (kimliğe göre güncellenir). `afterId` varsa fark
    /// aboneliğinin cevabıdır: listede o kimlikten sonrası bunlarla değişir.
    case append([ChatMessage], afterId: String?)
    case status(ChatTurnStatus)
    case prompt(ChatPrompt)
}

/// İzin / soru kartının cevabı.
public enum RemotePromptAnswer: Sendable, Equatable {
    /// Onay kartında seçilen seçenek.
    case option(String)
    /// Soru kartında soru başına seçilen indeksler + serbest metin.
    case selections([RemotePromptSelection])
}

public struct RemotePromptSelection: Sendable, Equatable {
    public var indices: [Int]
    public var other: String?

    public init(indices: [Int], other: String? = nil) {
        self.indices = indices
        self.other = other
    }
}

public enum RemoteControllerEvent: Sendable, Equatable {
    case directoryStateChanged(RemoteConnectionState)
    /// Sunucu directory soketini kalıcı olarak reddetti; `nil` sorun giderildi (karar 146).
    case directoryIssueChanged(RemoteServerIssue?)
    case hubsChanged([RemoteHubInfo])
    case linkChanged(hubId: String, RemoteHubLinkState)
    case snapshotChanged(hubId: String, RemoteHubSnapshot)
}

public enum RemoteControllerError: Error, Equatable, Sendable {
    case notConnected
    case timedOut
    case failed(String)
    /// Metin yapıştırıldı ama Enter'dan önce ajan izin / soru menüsü açtı; Enter
    /// menüyü cevaplardı, basılmadı (karar 221).
    case decisionPending
}

/// Uzak terminale yapıştırılan görsel — relay'in frame sınırına sığacak şekilde kodlanmış.
public struct RemotePastedImage: Sendable, Equatable {
    public let data: Data
    /// `png` ya da `jpg`.
    public let ext: String

    public init(data: Data, ext: String) {
        self.data = data
        self.ext = ext
    }
}
