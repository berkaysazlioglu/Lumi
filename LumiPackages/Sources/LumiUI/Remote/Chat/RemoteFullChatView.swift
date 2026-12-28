import LumiKit
import LumiState
import SwiftUI

/// Hub'daki terminalin chat'i: yerel karttakiyle aynı `TerminalChatView` (karar 215).
struct RemoteFullChatView: View {
    let ref: RemoteSessionRef
    let hub: RemoteHubChat
    let id: TerminalID
    let controller: RemoteControllerStore

    @Shell private var shell
    /// Görünüm başına bir kez kurulur: her çizimde yenisi bütün sohbeti uyandırırdı.
    @State private var context: ShellContext?

    var body: some View {
        ZStack {
            if let context, let meta = hub.terminals.meta(for: id) {
                TerminalChatView(meta: meta, store: hub.chat)
                    .environment(\.shell, context)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.Chat.background)
        .onAppear {
            guard context == nil else { return }
            let (controller, ref) = (controller, ref)
            context = shell.forRemoteChat(hub, actions: RemoteChatShellActions(
                hubName: controller.hub(ref.hubId)?.name ?? "the hub",
                fork: { _ in Task { await controller.forkChat(ref) } }))
        }
    }
}
