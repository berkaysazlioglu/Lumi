import LumiKit
import LumiState
import SwiftUI

/// Remote ▸ Mobile ▸ `Regenerate Token` onayı (karar 22).
///
/// Yeni token eski QR kodunu hemen geçersiz kılar: eşleşmiş telefonlar
/// bağlantıyı kaybeder ve yeni kodu taramadan geri gelemez. Buton bunu tek
/// tıkla yapıyordu. Settings ▸ Remote'tan açılınca Settings'in üstünde,
/// Remote route'undan açılınca kabuğun üstünde çizilir.
public struct RegenerateMobileTokenDialogOverlay: View {
    @Shell private var shell

    public init() {}

    public var body: some View {
        if shell.dialogs.isPresenting(.regenerateMobileToken) {
            ConfirmDialog(
                icon: "qrcode",
                iconColor: Theme.error,
                title: Self.title,
                message: Self.message,
                note: Self.note,
                cancel: .init(title: "Cancel", perform: shell.cancelRegenerateMobileToken),
                actions: [.init(title: "Regenerate", kind: .destructive, perform: shell.confirmRegenerateMobileToken)]
            )
        }
    }

    static let title = "Regenerate Pairing Token?"
    static let message = "The current QR code stops working right away. Every phone paired with this Mac "
        + "is disconnected and can't reconnect until it scans the new code."
    static let note = "Use this if the code was shared by mistake or a phone you no longer trust is paired."
}

#if DEBUG
#Preview("RegenerateMobileTokenDialog") {
    let shell = ShellContext.preview()
    shell.dialogs.present(.regenerateMobileToken)
    return RegenerateMobileTokenDialogOverlay().environment(shell).frame(width: 800, height: 500)
}
#endif
