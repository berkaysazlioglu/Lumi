import Foundation
import XCTest
@testable import LumiState

/// Kartın rakam tuşlarının uykusu: kart yazarken belirirse klavye karta geçer;
/// yazı sürdükçe — karta düşüp atılan tuşlar dahil — rakam ve ↩ basmaz.
final class TerminalChatPromptKeyGuardTests: XCTestCase {
    private let typed = Date(timeIntervalSinceReferenceDate: 1_000)

    private func at(_ seconds: TimeInterval) -> Date { typed.addingTimeInterval(seconds) }

    /// "fix the 3 failing tests in step 1": kart "fix the"de belirdi, yazı üç
    /// saniyeden uzun sürdü. Eskiden uyku yalnız mesaj kutusuna yazılan son
    /// tuştan sayılıyor ve cümledeki `1` izni onaylıyordu.
    func testKeysDroppedOnTheCardKeepTheDigitsAsleep() {
        var keys = TerminalChatPromptKeyGuard()
        for second in stride(from: 0.5, through: 5, by: 0.5) { keys.noteStray(now: at(second)) }
        XCTAssertFalse(keys.allows(isRepeat: false, lastTypedAt: typed, now: at(5.2)), "yazı sürüyor: rakam basmaz")
        XCTAssertFalse(keys.allows(isRepeat: false, lastTypedAt: typed, now: at(7.9)))
        XCTAssertTrue(keys.allows(isRepeat: false, lastTypedAt: typed, now: at(8.2)), "son tuştan 3 sn sonra uyanır")
    }

    /// Reddedilen rakam uykuyu yenilemez: yenileseydi saniyede bir basan kullanıcı
    /// süreyi her basışta baştan başlatır ve klavyeden hiç onaylayamazdı.
    func testARefusedDigitDoesNotRestartTheSleep() {
        let keys = TerminalChatPromptKeyGuard()
        for second in [2.0, 2.5, 2.9] {
            XCTAssertFalse(keys.allows(isRepeat: false, lastTypedAt: typed, now: at(second)), "\(second). saniyede uykuda")
        }
        XCTAssertTrue(keys.allows(isRepeat: false, lastTypedAt: typed, now: at(3)), "son yazı tuşundan 3 sn sonra onaylar")
    }

    /// Araya giren harf yine yeniler: rakam ancak SON harften 3 sn sonra basar.
    func testOnlyTypingKeysRestartTheSleep() {
        var keys = TerminalChatPromptKeyGuard()
        XCTAssertFalse(keys.allows(isRepeat: false, lastTypedAt: typed, now: at(2)))
        keys.noteStray(now: at(2.5))
        XCTAssertFalse(keys.allows(isRepeat: false, lastTypedAt: typed, now: at(3.5)), "karta düşen harften beri 3 sn geçmedi")
        XCTAssertTrue(keys.allows(isRepeat: false, lastTypedAt: typed, now: at(5.5)))
    }

    /// İmleci gezdirmek için basılan ok yazının parçasıdır: uykuyu kaldırmaz.
    func testNavigationDuringTypingDoesNotWakeTheDigits() {
        var keys = TerminalChatPromptKeyGuard()
        keys.navigate(lastTypedAt: typed, now: at(1))
        XCTAssertFalse(keys.allows(isRepeat: false, lastTypedAt: typed, now: at(1.1)), "eskiden ok tuşu uykuyu hemen kaldırıyordu")

        keys.noteStray(now: at(2))
        keys.navigate(lastTypedAt: typed, now: at(4))
        XCTAssertFalse(keys.allows(isRepeat: false, lastTypedAt: typed, now: at(4.1)), "karta düşen harften beri 3 sn geçmedi")
    }

    /// Bilinçli klavye gezinmesi çalışır: ok uykuyu uzatmaz, uyku bitince ↩ basar.
    func testNavigationDoesNotExtendTheSleepAndWakesOnceItIsOver() {
        var keys = TerminalChatPromptKeyGuard()
        keys.navigate(lastTypedAt: typed, now: at(1))
        keys.navigate(lastTypedAt: typed, now: at(2.8))
        XCTAssertTrue(keys.allows(isRepeat: false, lastTypedAt: typed, now: at(3)), "oklar uykuyu yenilemez")

        keys.navigate(lastTypedAt: typed, now: at(3.5))
        keys.noteStray(now: at(3.4))
        XCTAssertTrue(keys.allows(isRepeat: false, lastTypedAt: typed, now: at(3.6)), "uyku bittikten sonraki ok karta dönüştür")
    }

    func testClickWakesImmediatelyAndRepeatsNeverPress() {
        var keys = TerminalChatPromptKeyGuard()
        keys.noteStray(now: at(1))
        keys.engage(now: at(1.2))
        XCTAssertTrue(keys.allows(isRepeat: false, lastTypedAt: typed, now: at(1.3)), "karta tık hemen uyandırır")
        XCTAssertFalse(keys.allows(isRepeat: true, lastTypedAt: nil, now: at(9)), "basılı tutulan tuş basmaz")
    }
}
