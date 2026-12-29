import LumiKit
import LumiState
import SwiftUI

/// Projects ▸ `Remote` başlığının `+`'ı.
struct RemoteAddHubIconButton: View {
    @State private var isPresented = false

    var body: some View {
        IconButton(systemName: "plus", label: RemoteAddHubForm.title, role: .toggle, isActive: isPresented) {
            isPresented.toggle()
        }
        .remoteAddHubPopover(isPresented: $isPresented)
    }
}

/// Remote route'undaki karşılığı: hub yokken Projects'te `Remote` bölümü çizilmez.
struct RemoteAddHubButton: View {
    @State private var isPresented = false

    var body: some View {
        LumiActionButton(title: RemoteAddHubForm.title) { isPresented = true }
            .remoteAddHubPopover(isPresented: $isPresented)
    }
}

private extension View {
    func remoteAddHubPopover(isPresented: Binding<Bool>) -> some View {
        popover(isPresented: isPresented, arrowEdge: .bottom) {
            RemoteAddHubForm(close: { isPresented.wrappedValue = false })
        }
    }
}

/// Adresle hub ekleme formu (karar 216): bir ya da birden çok adres.
struct RemoteAddHubForm: View {
    static let title = "Add Hub by Address…"

    let close: () -> Void

    @Shell private var shell
    @State private var isAdding = false
    @State private var draft = ""
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.md) {
            LumiTextInput(text: $draft, placeholder: "192.168.1.20, 192.168.1.21", autofocus: true, onSubmit: add)
            Text("Turn on Allow Direct Connections in Remote ▸ This Mac on the other Mac. Separate several addresses with commas.")
                .modifier(RemoteHintStyle())
            if let error {
                Text(error)
                    .font(Theme.Typography.labelMono)
                    .foregroundStyle(Theme.error)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: Theme.Spacing.md) {
                LumiActionButton(title: isAdding ? "Adding…" : "Add", kind: .primary, action: add)
                    .disabled(isAdding || draft.trimmingCharacters(in: .whitespaces).isEmpty)
                LumiActionButton(title: "Cancel", action: close)
            }
        }
        .remotePopoverCard()
        .onExitCommand(perform: close)
    }

    private func add() {
        guard !isAdding else { return }
        isAdding = true
        Task {
            error = await shell.remoteController.addDirectHubs(draft)
            isAdding = false
            guard error == nil else { return }
            // Eklenen hub hemen görünsün.
            if shell.layout.isSidebarRemoteCollapsed { shell.layout.toggleSidebarRemoteCollapsed() }
            close()
        }
    }
}
