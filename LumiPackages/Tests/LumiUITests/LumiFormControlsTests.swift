import Foundation
import XCTest
@testable import LumiUI

/// Settings'in native kontrollerinin yerini alan Lumi kontrolleri:
/// `LumiStepper` (Font Size), `LumiTimePicker` (Session ▸ Time) ve
/// `LumiDropdown`'un seçili satıra kayması + font önizlemesi.
@MainActor
final class LumiFormControlsTests: XCTestCase {
    // MARK: - LumiStepper

    func testStepperStepsWithinTheRange() {
        XCTAssertEqual(LumiStepper.stepped(13, by: 1, in: 10...24), 14)
        XCTAssertEqual(LumiStepper.stepped(13, by: -1, in: 10...24), 12)
    }

    func testStepperClampsAtTheEnds() {
        XCTAssertEqual(LumiStepper.stepped(24, by: 1, in: 10...24), 24)
        XCTAssertEqual(LumiStepper.stepped(10, by: -1, in: 10...24), 10)
        XCTAssertEqual(LumiStepper.stepped(23, by: 5, in: 10...24), 24)
    }

    /// Elle düzenlenmiş config'teki aralık dışı değer ilk adımda aralığa döner.
    func testStepperPullsAnOutOfRangeValueBackIn() {
        XCTAssertEqual(LumiStepper.stepped(40, by: -1, in: 10...24), 24)
        XCTAssertEqual(LumiStepper.stepped(2, by: 1, in: 10...24), 10)
    }

    // MARK: - LumiTimePicker

    func testHoursCoverTheWholeDay() {
        XCTAssertEqual(LumiTimePicker.hourOptions.first, 0)
        XCTAssertEqual(LumiTimePicker.hourOptions.last, 23)
        XCTAssertEqual(LumiTimePicker.hourOptions.count, 24)
    }

    func testMinutesStepByFive() {
        let minutes = LumiTimePicker.minuteOptions(including: 30)
        XCTAssertEqual(minutes, Array(stride(from: 0, to: 60, by: 5)))
    }

    /// Beşin katı olmayan kayıtlı dakika listede kalır — seçim boş görünmez.
    func testOffStepMinuteStaysSelectableInOrder() {
        let minutes = LumiTimePicker.minuteOptions(including: 7)
        XCTAssertTrue(minutes.contains(7))
        XCTAssertEqual(minutes, minutes.sorted())
        XCTAssertEqual(minutes.count, 13)
    }

    func testInvalidMinuteIsNotInjected() {
        XCTAssertEqual(LumiTimePicker.minuteOptions(including: 75).count, 12)
    }

    func testTimeLabelsAreTwoDigits() {
        XCTAssertEqual(LumiTimePicker.twoDigits(7), "07")
        XCTAssertEqual(LumiTimePicker.twoDigits(0), "00")
        XCTAssertEqual(LumiTimePicker.twoDigits(23), "23")
    }

    // MARK: - LumiDropdown

    func testDropdownScrollsToTheSelectedRow() {
        XCTAssertEqual(LumiDropdownSelection.rowIndex(of: 21, in: Array(0...23), visibleLimit: 200), 21)
    }

    func testDropdownDoesNotScrollWhenTheSelectionIsMissingOrBeyondTheVisibleRows() {
        XCTAssertNil(LumiDropdownSelection.rowIndex(of: "x", in: ["a", "b"], visibleLimit: 200))
        XCTAssertNil(LumiDropdownSelection.rowIndex(of: 250, in: Array(0...300), visibleLimit: 200))
    }

    // MARK: - Font ailesi önizlemesi

    func testInstalledFamiliesPreviewInTheirOwnFace() {
        let options = TerminalFontFamilyOptions.make(installed: ["Menlo"], current: "")
        XCTAssertEqual(options.map(\.previewFamily), ["", "Menlo"], "boş aile = gömülü JetBrains Mono")
    }

    /// Kurulu olmayan aile çizilse yedek yüzü gösterirdi — önizlemesi yok.
    func testMissingFamilyHasNoPreview() {
        let options = TerminalFontFamilyOptions.make(installed: ["Menlo"], current: "Gone Mono")
        XCTAssertNil(options.first { $0.value == "Gone Mono" }?.previewFamily)
    }
}
