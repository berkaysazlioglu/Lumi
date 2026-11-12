import SwiftUI
import XCTest
@testable import LumiUI

/// Karar 152: chat aramasının metin içi vurgusu.
final class MarkdownTextHighlightTests: XCTestCase {
    private func highlightedText(_ text: String, needle: String, options: String.CompareOptions = [.caseInsensitive]) -> [String] {
        let result = MarkdownTextHighlight(needle: needle, options: options).apply(to: AttributedString(text))
        return result.runs.filter { $0.backgroundColor != nil }.map { String(result[$0.range].characters) }
    }

    func testEveryOccurrenceIsHighlighted() {
        XCTAssertEqual(highlightedText("Hata: hata yok, HATA var", needle: "hata"), ["Hata", "hata", "HATA"])
    }

    func testCaseSensitiveSearchHighlightsExactCaseOnly() {
        XCTAssertEqual(highlightedText("Hata hata", needle: "hata", options: []), ["hata"])
    }

    func testNoMatchLeavesTextUntouched() {
        let text = AttributedString("merhaba")
        XCTAssertEqual(MarkdownTextHighlight(needle: "x", options: []).apply(to: text), text)
    }

    func testMultiScalarCharactersKeepOffsetsAligned() {
        XCTAssertEqual(highlightedText("👨‍👩‍👧 iğne 🇹🇷 iğne", needle: "iğne"), ["iğne", "iğne"])
    }
}
