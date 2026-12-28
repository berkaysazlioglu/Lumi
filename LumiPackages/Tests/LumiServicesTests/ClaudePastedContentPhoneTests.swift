import Testing
import Foundation
@testable import LumiServices
import LumiKit

/// Yapıştırma zarfı ortak kuraldan (`HarnessInjectedTurn.displayText`) söküldüğü
/// için telefon chat'i de mesajı zarfsız görür; içerik harness etiketiyle
/// başlasa da kullanıcının mesajı olarak kalır.
@Suite struct ClaudePastedContentPhoneTests {
    private let decoder = ClaudeTranscriptChatDecoder()

    @Test func pastedMessageReachesThePhoneWithoutItsEnvelope() {
        let pasted: [String: Any] = ["type": "user", "uuid": "u1", "message": ["content":
            "şuna bak\n<pasted_content id=\"3f2a\">\nsatır bir\nsatır iki\n</pasted_content id=\"3f2a\">\n"]]
        #expect(decoder.decode(pasted, index: 0)?.blocks == [.text("şuna bak\nsatır bir\nsatır iki", presentation: nil)])
    }

    @Test func pastedHarnessLookingTextIsStillTheUsersMessage() {
        let pasted: [String: Any] = ["type": "user", "uuid": "u2", "message": ["content":
            "<pasted_content id=\"0a1b\">\n<system-reminder>günlükten alıntı</system-reminder>\n</pasted_content id=\"0a1b\">"]]
        #expect(decoder.decode(pasted, index: 0)?.blocks == [
            .text("<system-reminder>günlükten alıntı</system-reminder>", presentation: nil),
        ])
    }
}
