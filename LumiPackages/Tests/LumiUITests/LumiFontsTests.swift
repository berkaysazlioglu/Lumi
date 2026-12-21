import AppKit
import XCTest
@testable import LumiUI

/// `LumiFonts.mono(family:size:)` çözümleme + fallback davranışı.
final class LumiFontsTests: XCTestCase {

    func testEmptyFamilyResolvesToBundledMono() {
        let font = LumiFonts.mono(family: "", size: 13)
        let bundled = LumiFonts.mono(size: 13)
        XCTAssertEqual(font.fontName, bundled.fontName,
                       "Boş aile bundle'daki JetBrains Mono'ya (veya sistem fallback'ine) çözülmeli")
        XCTAssertEqual(font.pointSize, 13)
    }

    func testWhitespaceFamilyTreatedAsEmpty() {
        let font = LumiFonts.mono(family: "   ", size: 14)
        let bundled = LumiFonts.mono(size: 14)
        XCTAssertEqual(font.fontName, bundled.fontName)
    }

    func testKnownMonospaceFamilyResolves() {
        // Menlo her macOS'ta mevcut bir sabit-genişlikli ailedir
        let font = LumiFonts.mono(family: "Menlo", size: 15)
        XCTAssertTrue(font.familyName?.contains("Menlo") ?? false,
                      "Menlo ailesine çözülmeli, çözülen: \(font.familyName ?? "nil")")
        XCTAssertEqual(font.pointSize, 15)
    }

    func testUnknownFamilyFallsBackToBundledMono() {
        let font = LumiFonts.mono(family: "ThisFontDefinitelyDoesNotExist12345", size: 12)
        let bundled = LumiFonts.mono(size: 12)
        XCTAssertEqual(font.fontName, bundled.fontName,
                       "Bilinmeyen aile JetBrains Mono fallback'ine düşmeli (sistem default'una değil)")
    }

    // MARK: - Ligatürler (karar 206)

    private func glyphs(_ text: String, font: NSFont) -> [CGGlyph] {
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font]))
        return (CTLineGetGlyphRuns(line) as? [CTRun] ?? []).flatMap { run -> [CGGlyph] in
            var buffer = [CGGlyph](repeating: 0, count: CTRunGetGlyphCount(run))
            CTRunGetGlyphs(run, CFRange(location: 0, length: 0), &buffer)
            return buffer
        }
    }

    private func width(_ text: String, font: NSFont) -> Double {
        CTLineGetTypographicBounds(
            CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font])), nil, nil, nil
        )
    }

    func testLigaturesOffShapesSequencesAsSeparateGlyphs() throws {
        LumiFonts.registerBundledFonts()
        let joined = LumiFonts.terminal(family: "", size: 13, ligatures: true)
        try XCTSkipUnless(joined.fontName == LumiFonts.regularName, "bundle fontu yüklenemedi")
        let plain = LumiFonts.terminal(family: "", size: 13, ligatures: false)

        // Açıkken `->` bağlamsal ikameyle başka gliflere döner; kapalıyken her
        // karakter tek başına şekillendiği gliftir.
        XCTAssertNotEqual(glyphs("->", font: joined), glyphs("-", font: joined) + glyphs(">", font: joined))
        XCTAssertEqual(glyphs("->", font: plain), glyphs("-", font: plain) + glyphs(">", font: plain))
        XCTAssertEqual(glyphs("!=", font: plain), glyphs("!", font: plain) + glyphs("=", font: plain))
    }

    func testLigaturesOffKeepsFaceSizeAndCellWidth() {
        LumiFonts.registerBundledFonts()
        let joined = LumiFonts.terminal(family: "", size: 13, ligatures: true)
        let plain = LumiFonts.terminal(family: "", size: 13, ligatures: false)

        XCTAssertEqual(plain.fontName, joined.fontName)
        XCTAssertEqual(plain.pointSize, 13)
        XCTAssertEqual(width("MMMMMMMMMM", font: plain), width("MMMMMMMMMM", font: joined), accuracy: 0.001)
        XCTAssertEqual(width("-> != =>", font: plain), width("-> != =>", font: joined), accuracy: 0.001)
    }

    /// SwiftTerm kalın / italik yüzleri `NSFontManager.convert` ile, ızgara
    /// sığdırması boyutu `withSize` ile türetir: ayar ikisinde de kalmalı.
    func testLigatureSettingSurvivesDerivedFaces() {
        LumiFonts.registerBundledFonts()
        let plain = LumiFonts.terminal(family: "", size: 13, ligatures: false)
        let bold = NSFontManager.shared.convert(plain, toHaveTrait: [.boldFontMask])
        let resized = plain.withSize(17)

        XCTAssertEqual(glyphs("->", font: bold), glyphs("-", font: bold) + glyphs(">", font: bold))
        XCTAssertEqual(glyphs("->", font: resized), glyphs("-", font: resized) + glyphs(">", font: resized))
        XCTAssertEqual(resized.pointSize, 17)
    }

    func testLigaturesOnLeavesTheFontUntouched() {
        let font = LumiFonts.terminal(family: "Menlo", size: 12, ligatures: true)
        XCTAssertNil(font.fontDescriptor.fontAttributes[.featureSettings])
        XCTAssertEqual(font.fontName, LumiFonts.mono(family: "Menlo", size: 12).fontName)
    }

    func testAvailableMonospaceFamiliesAreFixedPitch() {
        let families = LumiFonts.availableMonospaceFamilies
        XCTAssertFalse(families.isEmpty, "En az bir monospace aile beklenir (Menlo vb.)")
        // Örnek doğrulama: dönen her aileden bir font fixed-pitch olmalı
        for family in families.prefix(5) {
            let font = NSFont(name: family, size: 12)
            if let font {
                XCTAssertTrue(font.isFixedPitch, "'\(family)' fixed-pitch olmalı")
            }
        }
    }
}
