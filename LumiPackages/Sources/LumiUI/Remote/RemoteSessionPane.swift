import LumiKit
import LumiState
import SwiftUI

/// Uzak terminalin başlığı + gövdesi: Claude terminalinde chat (varsayılan) ya da ayna,
/// diğerlerinde ayna (karar 143 ek).
struct RemoteSessionPane: View {
    let ref: RemoteSessionRef
    let controller: RemoteControllerStore
    let mirrors: any RemoteTerminalMirrorMaking

    @Shell private var shell
    /// Arttıkça ayna aboneliği yeniden kurulur (hub tarafında terminal yeniden boyutlandıysa taze snapshot).
    @State private var reloadToken = 0

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(Theme.border).frame(height: Theme.Stroke.hairline)
            ZStack {
                switch mode {
                case .chat:
                    if let full = controller.fullChat(ref) {
                        RemoteFullChatView(ref: ref, hub: full.hub, id: full.id, controller: controller)
                    } else {
                        // Tam chat'i bilmeyen eski hub (karar 215).
                        RemoteChatView(chat: controller.chatSession(ref), style: RemoteChatStyle(family: fontFamily))
                    }
                case .terminal:
                    RemoteMirrorBody(
                        ref: ref, controller: controller, mirrors: mirrors,
                        fontFamily: fontFamily, fontLigatures: shell.settings.current.terminalFontLigatures
                    )
                        .id(reloadToken)
                }
                if controller.linkState(ref.hubId) != .connected {
                    EmptyStatePlaceholder(controller.linkState(ref.hubId).explanation, density: .full)
                        .background(Theme.bgDeep.opacity(Self.overlayOpacity))
                }
            }
        }
        // Tam chat, terminal hub'da doğduktan bir an sonra tanınabilir.
        .onChange(of: controller.fullChat(ref) != nil && mode == .chat, initial: true) { _, isShown in showChat(isShown) }
        .onDisappear { showChat(false) }
    }

    /// Chat'in ekranı okuması için terminalin akışı açık tutulur; görünüm gidince bırakılır.
    /// Panel yalnız KENDİ terminalini bırakır: terminal değişirken yeni panelin
    /// göstermesi eskisinin gidişinden önce koşabilir.
    private func showChat(_ isShown: Bool) {
        guard let full = controller.fullChat(ref) else { return }
        if isShown {
            full.hub.show(full.id)
        } else {
            full.hub.hide(full.id)
        }
    }

    private var session: RemoteSessionInfo? {
        controller.snapshots[ref.hubId]?.session(ref.sessionId)
    }

    private var mode: RemoteSessionViewMode { controller.viewMode(ref) }

    private var fontFamily: String { shell.settings.current.terminalFontFamily }

    private var header: some View {
        HStack(spacing: Theme.Spacing.md) {
            if let session {
                AgentActivityIcon(state: session.activityState)
                TerminalIdentityIcon(provider: session.provider)
            }
            Text(breadcrumb)
                .font(Theme.Typography.mono(.body, weight: .semibold))
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: Theme.Spacing.md)
            if session?.provider == .claude || controller.fullChat(ref) != nil {
                SegmentedModeSwitch(
                    options: [RemoteSessionViewMode.chat, .terminal],
                    selection: Binding(get: { mode }, set: { controller.setViewMode($0, for: ref) }),
                    title: { $0 == .chat ? "Chat" : "Terminal" },
                    help: { $0 == .chat
                        ? "The agent's conversation, as in a local chat"
                        : "The hub's raw terminal (menus, trust prompts, /model)" },
                    accessibilityLabel: "View")
                    .frame(width: Self.switchWidth)
            }
            if mode == .terminal {
                IconButton(systemName: "arrow.clockwise", label: "Reload the mirror", side: Self.buttonSide) {
                    reloadToken &+= 1
                }
            }
            IconButton(systemName: "xmark", label: "Close this terminal on the hub", side: Self.buttonSide,
                       role: .destructive) {
                Task { await controller.closeSession(ref) }
            }
        }
        .font(Theme.Typography.ui(.label))
        .foregroundStyle(Theme.textSecondary)
        .padding(.horizontal, Theme.Spacing.xl)
        .frame(height: Theme.Row.control + Theme.Spacing.sm)
        .background(Theme.bgSurface)
    }

    private var breadcrumb: String {
        let hub = controller.hub(ref.hubId)?.name ?? "Hub"
        guard let session else { return hub }
        return [hub, session.repoName, session.displayTitle].filter { !$0.isEmpty }.joined(separator: " / ")
    }

    private static let overlayOpacity = 0.85
    private static var switchWidth: CGFloat { Theme.scaled(150) }
    /// Başlığın ikon butonları yoğun satır yüksekliğinde kare (hover zemini ikonu rahat sarar).
    private static var buttonSide: CGFloat { Theme.Row.compact }
}

/// Ham PTY aynası. Görev iptal edilince (pane kapandı / yeniden yükleme / görünüm değişti)
/// akış biter ve hub'a `unsubscribe` gider.
private struct RemoteMirrorBody: View {
    let ref: RemoteSessionRef
    let controller: RemoteControllerStore
    let mirrors: any RemoteTerminalMirrorMaking
    let fontFamily: String
    let fontLigatures: Bool

    @State private var mirror: (any RemoteTerminalMirroring)?

    var body: some View {
        ZStack {
            if let mirror { RemoteMirrorHost(mirror: mirror) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear(perform: makeMirror)
        .task { await stream() }
    }

    private func makeMirror() {
        guard mirror == nil else { return }
        let made = mirrors.makeMirror()
        made.setFont(LumiFonts.terminal(
            family: fontFamily, size: Theme.Typography.Size.base.scaledPoints, ligatures: fontLigatures
        ))
        let controller = controller, ref = ref
        made.onInput = { data in controller.sendInput(ref, data: data) }
        made.onPasteImage = { data in controller.pasteImage(ref, rawImage: data) }
        made.onGridRequest = { grid in controller.requestGrid(ref, grid: grid) }
        mirror = made
    }

    private func stream() async {
        makeMirror()
        for await chunk in controller.terminalOutput(ref) {
            mirror?.apply(chunk)
            if chunk.isSnapshot { mirror?.focus() }
        }
    }
}

/// `RemoteTerminalMirroring.view`'ını SwiftUI'ye taşır.
private struct RemoteMirrorHost: NSViewRepresentable {
    let mirror: any RemoteTerminalMirroring

    func makeNSView(context: Context) -> NSView { mirror.view }
    func updateNSView(_ nsView: NSView, context: Context) {}
}
