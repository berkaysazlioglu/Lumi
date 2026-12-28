import LumiKit
import SwiftUI

/// Chat örtüsünün en üstüne konan basış algılayıcısı: karta basılınca
/// `TerminalEventMonitor` terminalin kimliğini buradan okur ve kart seçilir.
/// Olayları tüketmez — tık, sürükleme, tekerlek ve bırakma altındaki görünüme
/// gider (`TerminalPressSensorView`).
struct TerminalChatPressSensor: NSViewRepresentable {
    let terminalID: TerminalID

    func makeNSView(context: Context) -> TerminalPressSensorView {
        let view = TerminalPressSensorView()
        view.terminalID = terminalID
        return view
    }

    func updateNSView(_ view: TerminalPressSensorView, context: Context) {
        view.terminalID = terminalID
    }
}
