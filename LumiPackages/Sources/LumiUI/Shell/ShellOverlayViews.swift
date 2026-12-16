import LumiKit
import LumiState
import SwiftUI

/// Overlay descriptor'larının `makeView`'leri parametre almaz (Faz 6.5), bu
/// yüzden her overlay bağlamını Environment'tan okuyan ince bir taşıyıcıya
/// sarılır. Taşıyıcılar `public`tir: kayıt composition root'ta yapılır.

/// Focus mode'da üst kenar hover'ıyla inen top bar. Kayıt defteri CANLI
/// tutulur (karar 71 — `PanelRevealOverlay` ile aynı gerekçe).
public struct FocusModeHeaderOverlay: View {
    let registries: ShellRegistries

    public init(registries: ShellRegistries) {
        self.registries = registries
    }

    public var body: some View {
        FocusModeHeaderReveal(registries: registries)
    }
}

public struct FileViewerOverlay: View {
    @Shell private var shell

    public init() {}

    public var body: some View {
        FileViewerView(store: shell.fileViewer, highlighter: shell.highlighter, markdownParser: shell.markdownParser)
    }
}

/// `Go to Project` seçicisi (karar 55/65). Eskiden top bar tab şeridindeki
/// (+) butonunun popover'ıydı; şerit kalkınca modal overlay'e taşındı. Seçim
/// projeyi gerekirse Projects'e ekleyip son kullanılan checkout'una geçer;
/// hiçbir proje listeden dışlanmaz.
public struct RepoSelectorOverlay: View {
    @Shell private var shell

    public init() {}

    public var body: some View {
        ModalOverlay(onDismiss: { shell.dialogs.isRepoSelectorOpen = false }) {
            Panel(variant: .modal) {
                RepoSelectorView(
                    groups: shell.repos.groupedRepos,
                    // Karar 65: HİÇBİR ŞEY dışlanmaz. Eskiden açık tab'lar
                    // dışlanıyordu, yani açtığın bir repo'ya ⌘O ile geri
                    // dönemiyordun. Artık ⌘O hem ekler hem geçiş yapar.
                    excludedRepoPaths: [],
                    collapsedGroups: Binding(
                        get: { shell.dialogs.collapsedRepoGroups },
                        set: { shell.dialogs.collapsedRepoGroups = $0 }
                    )
                ) { repo in
                    shell.dialogs.isRepoSelectorOpen = false
                    Task { await shell.goToProject(repo) }
                }
            }
        }
    }
}

public struct SettingsOverlay: View {
    public init() {}

    public var body: some View {
        SettingsShell()
    }
}

/// Uygulama içi bildirimler (karar 188): pencerenin SAĞ ÜST köşesinde, top
/// bar'ın altında. Overlay kabuğun tamamını kapladığı için bar payı burada
/// verilir (`PanelRevealOverlay` deseni); focus mode'da bar gizli olduğundan
/// pay sıfırdır.
public struct ToastOverlayHost: View {
    @Shell private var shell

    public init() {}

    public var body: some View {
        // Terminale bağlı toast (bell, karar 145 "Claude finished") terminale
        // GİDER: başka checkout'ta ya da Tasks/Remote'tayken yalnız odak
        // vermek kartı ekrana getirmiyordu.
        ToastOverlay(store: shell.toasts) { terminalID in
            shell.switchToTerminal(terminalID)
        }
        .padding(.top, shell.layout.isFocusMode ? 0 : TopBarMetrics.height + Theme.Stroke.hairline)
    }
}

/// `Update Ready` kartı (karar 118) bir bildirim değil, alt bardaki
/// `Update ready` segmentiyle eşleşen kalıcı karttır: toast'lar sağ üste
/// taşınınca (karar 188) kendi overlay'inde SAĞ ALTTA kaldı. Pencerenin
/// köşesine sabittir — hiçbir panele bağlı değil (sağ yuva açılıp kapanınca
/// yer değiştirmez). Modal açıkken sunulmaz (descriptor'ın `isPresented`'ı).
public struct AppUpdateCardOverlay: View {
    public init() {}

    public var body: some View {
        AppUpdateCard()
            .padding([.horizontal, .bottom], Theme.Spacing.xl)
    }
}

/// Close-tab guard'ı. Kabuğun son native `confirmationDialog`'uydu: sıfır
/// boyutlu bir çapaya takılan sistem sayfası Lumi'nin öteki onaylarından
/// (quit, güncelleme, Close All Sessions, workspace silme) ayrı görünüyordu
/// ve görünürlüğü elle doğrulanması gereken bir risk olarak duruyordu. Artık
/// aynı `ConfirmDialog` (karar 118 kalıbı).
public struct CloseTabDialogOverlay: View {
    @Shell private var shell

    public init() {}

    public var body: some View {
        if let state = shell.dialogs.closeTabDialog {
            ConfirmDialog(
                icon: state.isProject ? "folder.badge.minus" : "xmark.square",
                iconColor: Theme.error,
                title: Self.title(state),
                message: Self.message(state),
                cancel: .init(title: "Cancel") { shell.cancelCloseTab() },
                actions: [
                    .init(title: state.isProject ? "Remove Project" : "Close Tab", kind: .destructive) {
                        shell.confirmCloseTab()
                    },
                ]
            )
        }
    }

    /// Karar 66: aynı dialog iki akışı taşır. Metin proje kaldırmada AÇIKÇA
    /// farklıdır — kaldırma kalıcı listeye dokunur ve projenin TÜM
    /// checkout'larını kapatır; "Close Tab" yazan bir buton bunu gizlerdi.
    static func title(_ state: CloseTabDialogState) -> String {
        state.isProject ? "Remove \(state.repoName) from Projects?" : "Close \(state.repoName)?"
    }

    static func message(_ state: CloseTabDialogState) -> String {
        let count = state.minimizedCount
        let (noun, pronoun) = count == 1 ? ("minimized terminal", "it") : ("minimized terminals", "them")
        let place = state.isProject ? " across this project's checkouts" : ""
        return "\(count) \(noun)\(place) will be closed and anything running in \(pronoun) will be stopped."
    }
}

/// Quit onayı (`.terminateLater` akışı — design/03 §2). Karar 118: native
/// `confirmationDialog` yerine Lumi'nin kendi dialogu.
public struct QuitDialogOverlay: View {
    @Shell private var shell

    public init() {}

    public var body: some View {
        if let count = shell.dialogs.quitDialogTerminalCount {
            ConfirmDialog(
                icon: "power",
                iconColor: Theme.error,
                title: "Quit Lumi?",
                message: Self.message(terminalCount: count),
                note: updateNote,
                cancel: .init(title: "Cancel") { shell.dialogs.resolveQuit(false) },
                actions: [.init(title: "Quit", kind: .destructive) { shell.dialogs.resolveQuit(true) }]
            )
        }
    }

    static func message(terminalCount: Int) -> String {
        let noun = terminalCount == 1 ? "terminal" : "terminals"
        return "Your \(terminalCount) open \(noun) will be closed and anything running in them will be stopped. "
            + "Claude and Codex sessions are resumed the next time you open Lumi."
    }

    /// Karar 118: `Install on Quit` seçiliyse quit'in ardından kurulacağı söylenir.
    private var updateNote: String? {
        guard shell.appUpdate.installTiming == .onQuit,
              let staged = shell.appUpdate.stagedUpdate
        else { return nil }
        return "Lumi \(staged.release.version.description) will be installed after quitting."
    }
}

/// Güncelleme onayı (karar 118): Cancel / Install on Quit / Restart Now.
///
/// Restart kapanıştır — terminaller ölür. Bu yüzden dialog kaç terminalin
/// kapanacağını açıkça söyler ve Restart terminal varken yıkıcı roldedir.
/// `Install on Quit` çalışmayı bölmez: kurulum kullanıcının kendi quit'inde
/// yapılır (yeniden açmadan). Bu yolla gelen quit, quit dialogunu atlar
/// (`DialogRouter.preconfirmQuit`).
public struct InstallUpdateDialogOverlay: View {
    @Shell private var shell

    public init() {}

    public var body: some View {
        if let state = shell.dialogs.installUpdateDialog {
            ConfirmDialog(
                icon: "arrow.down.circle",
                title: "Restart Lumi to install \(state.version)?",
                message: Self.message(terminalCount: state.terminalCount),
                note: state.isScheduledOnQuit
                    ? "The update is set to install the next time you quit Lumi."
                    : "Choose Install on Quit to keep working — the update is installed the next time you quit Lumi.",
                cancel: .init(title: "Cancel") { shell.resolveInstallUpdate(.cancel) },
                actions: [
                    .init(title: state.isScheduledOnQuit ? "Don't Install on Quit" : "Install on Quit") {
                        shell.resolveInstallUpdate(.toggleInstallOnQuit)
                    },
                    .init(title: "Restart Now", kind: state.terminalCount > 0 ? .destructive : .primary) {
                        shell.resolveInstallUpdate(.restartNow)
                    },
                ]
            )
        }
    }

    static func message(terminalCount: Int) -> String {
        var text = "Lumi will quit, install the update and reopen."
        if terminalCount > 0 {
            let noun = terminalCount == 1 ? "terminal" : "terminals"
            text += " Your \(terminalCount) open \(noun) will be closed and anything running in them "
                + "will be stopped. Claude and Codex sessions are resumed after the restart."
        }
        return text
    }
}
