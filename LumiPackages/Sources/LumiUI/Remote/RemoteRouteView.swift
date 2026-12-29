import LumiKit
import LumiState
import SwiftUI

/// Remote route'u (docs/design/08): üstte sayfa anahtarı, altında seçili sayfa.
/// Hub'lar ve terminalleri Projects ▸ `Remote` bölümündedir; oradan seçilen terminal
/// `Terminal` sayfasında açılır.
public struct RemoteRouteView: View {
    let remote: RemoteStore
    @Bindable var controller: RemoteControllerStore
    let mirrors: any RemoteTerminalMirrorMaking

    public init(remote: RemoteStore, controller: RemoteControllerStore, mirrors: any RemoteTerminalMirrorMaking) {
        self.remote = remote
        self.controller = controller
        self.mirrors = mirrors
    }

    public var body: some View {
        VStack(spacing: 0) {
            RemotePageBar(page: $controller.page, directory: directoryStatus)
            Rectangle()
                .fill(Theme.border)
                .frame(height: Theme.Stroke.hairline)
            page
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Theme.bgDeep)
    }

    @ViewBuilder
    private var page: some View {
        switch controller.page {
        case .mobile:
            RemotePageScroll {
                LumiSectionTitle(
                    title: "Mobile",
                    description: "Connect from your phone: scan the QR code in the Lumi mobile app. The same settings are also in Settings ▸ Remote.")
                RemoteMobilePane(remote: remote)
            }
        case .thisMac:
            RemotePageScroll {
                LumiSectionTitle(
                    title: "This Mac",
                    description: "Share this Mac with other Macs, through your server or directly on the local network.")
                VStack(alignment: .leading, spacing: Theme.Spacing.xxl) {
                    RemoteServerSection(remote: remote, directoryIssue: controller.directoryIssue)
                    RemoteOtherMacsSection()
                    RemoteThisMacSection(remote: remote)
                }
            }
        case .terminal:
            if let ref = controller.selectedSession {
                RemoteSessionPane(ref: ref, controller: controller, mirrors: mirrors)
                    .id(ref)
            } else {
                EmptyStatePlaceholder(emptyText, density: .full) {
                    if controller.hubs.isEmpty { RemoteAddHubButton() }
                }
                .padding(Theme.Spacing.xxl)
            }
        }
    }

    private var directoryStatus: RemoteDirectoryStatus? {
        RemoteDirectoryStatus(
            hasServer: remote.hasServer, state: controller.directoryState, issue: controller.directoryIssue)
    }

    private var emptyText: String {
        Self.emptyText(hubs: controller.hubs, links: controller.links, hasServer: remote.hasServer, directory: directoryStatus)
    }

    /// Terminal seçilmemişken sıradaki adımı söyler.
    static func emptyText(
        hubs: [RemoteHubInfo], links: [String: RemoteHubLinkState], hasServer: Bool, directory: RemoteDirectoryStatus?
    ) -> String {
        if hubs.contains(where: { links[$0.id] == .connected }) {
            return "Pick a terminal under Remote in the Projects panel to open it here."
        }
        if !hubs.isEmpty { return "Connect to a hub under Remote in the Projects panel, then pick a terminal." }
        guard hasServer else {
            return "Connect to a server in This Mac, or add a hub on your network by its address."
        }
        return directory?.detail ?? "No other Mac is sharing on this server yet."
    }
}

/// Route'un ince üst şeridi: sayfa anahtarı ve sunucu bağlantısının durumu.
private struct RemotePageBar: View {
    @Binding var page: RemotePage
    let directory: RemoteDirectoryStatus?

    var body: some View {
        HStack(spacing: Theme.Spacing.md) {
            SegmentedModeSwitch(
                options: [RemotePage.terminal, .thisMac, .mobile],
                selection: $page,
                title: Self.title(of:),
                accessibilityLabel: "Remote page")
                .frame(maxWidth: Self.switchWidth)
            Spacer(minLength: 0)
            // Dar orta alanda sıkışan anahtardır; durum okunur kalır.
            if let directory { status(directory).fixedSize() }
        }
        .padding(.horizontal, Theme.Spacing.xl)
        .padding(.vertical, Theme.Spacing.xs)
        .background(Theme.bgSurface)
    }

    private func status(_ directory: RemoteDirectoryStatus) -> some View {
        HStack(spacing: Theme.Spacing.sm) {
            if directory.isBusy { LumiSpinner(size: .caption, label: directory.label) }
            Text(directory.label)
                .font(Theme.Typography.captionMono)
                .foregroundStyle(directory.isRefused ? Theme.error : Theme.textSecondary)
        }
        .help(directory.detail)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(directory.detail)
    }

    private static func title(of page: RemotePage) -> String {
        switch page {
        case .terminal: "Terminal"
        case .thisMac: "This Mac"
        case .mobile: "Mobile"
        }
    }

    private static var switchWidth: CGFloat { Theme.scaled(260) }
}

/// Sunucudaki hub listesinin bağlantısı; söylenecek bir şey yokken `nil`.
struct RemoteDirectoryStatus: Equatable {
    let label: String
    /// Tam cümle: ipucu, VoiceOver ve boş terminal sayfası.
    let detail: String
    var isBusy = false
    var isRefused = false

    init?(hasServer: Bool, state: RemoteConnectionState, issue: RemoteServerIssue?) {
        guard hasServer else { return nil }
        if let issue {
            label = "Server refused"
            detail = issue.message
            isRefused = true
            return
        }
        switch state {
        case .connected:
            return nil
        case .connecting:
            label = "Server connecting…"
            detail = "Connecting to the relay…"
            isBusy = true
        case .disconnected:
            label = "Server offline"
            detail = "Not connected to the relay."
        }
    }
}

/// `This Mac` sayfasından hub'lara giden yol: liste Projects panelindedir ve hub yokken
/// orada bölüm çizilmez.
private struct RemoteOtherMacsSection: View {
    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.md) {
            RemoteSectionHeader(title: "Other Macs")
            Text("Macs that share on your server, and the ones you add by address, are listed under Remote in the Projects panel.")
                .modifier(RemoteHintStyle())
            RemoteAddHubButton()
        }
    }
}

/// Ayar sayfalarının ortak kaydırma + okunabilir genişlik kabı.
private struct RemotePageScroll<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.lg) {
                content()
            }
            .frame(maxWidth: Self.readableWidth, alignment: .leading)
            .padding(Theme.Spacing.xxl)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private static var readableWidth: CGFloat { Theme.scaled(560) }
}
