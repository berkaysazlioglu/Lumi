import AppKit
import LumiKit
import XCTest
@testable import LumiUI

/// ⌘V menüden geçer: metin alanı Paste öğesini pasif sayarsa `paste` hiç çağrılmaz.
/// `NSTextView` yalnız görsel taşıyan panoda (ekran görüntüsü) öğeyi pasif sayar.
@MainActor
final class ComposerPasteTests: XCTestCase {
    private var pasteboard: NSPasteboard!
    private var textView: ComposerNSTextView!
    private var images: [PasteboardImages.Item] = []
    private var files: [URL] = []

    override func setUp() async throws {
        _ = NSApplication.shared
        pasteboard = NSPasteboard.withUniqueName()
        textView = ComposerScrollView(maxLines: 4).textView
        textView.pasteboard = pasteboard
        textView.onImages = { [weak self] in self?.images += $0 }
        textView.onFiles = { [weak self] in self?.files += $0 }
    }

    override func tearDown() async throws {
        pasteboard.releaseGlobally()
        (pasteboard, textView) = (nil, nil)
    }

    /// Edit ▸ Paste'in gerçek yolu: menü öğeyi doğrular, açıksa eylemi yollar.
    private func pressPaste() -> Bool {
        let menu = NSMenu()
        let item = NSMenuItem(title: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        item.target = textView
        menu.addItem(item)
        menu.update()
        guard item.isEnabled else { return false }
        menu.performActionForItem(at: 0)
        return true
    }

    private static func png() throws -> Data {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        return try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
    }

    func testAScreenshotIsPastedAsAnAttachment() throws {
        let data = try Self.png()
        for type in [NSPasteboard.PasteboardType.png, .tiff] {
            images = []
            pasteboard.clearContents()
            pasteboard.setData(data, forType: type)
            XCTAssertTrue(pressPaste(), "\(type.rawValue): Paste pasif kaldı")
            XCTAssertEqual(images, [.data(data)], type.rawValue)
        }
    }

    func testACopiedFileIsPastedAsAFile() {
        pasteboard.clearContents()
        pasteboard.writeObjects([URL(fileURLWithPath: "/tmp/not.pdf") as NSURL])
        XCTAssertTrue(pressPaste())
        XCTAssertEqual(files.map(\.path), ["/tmp/not.pdf"])
    }

    /// Doğrulama sistem panosuna değil kutunun panosuna bakar: boşsa öğe pasiftir,
    /// metinde her zamanki gibi açıktır.
    func testValidationFollowsThePasteboard() {
        pasteboard.clearContents()
        XCTAssertFalse(pressPaste())
        pasteboard.setString("metin", forType: .string)
        XCTAssertTrue(pressPaste())
        XCTAssertEqual(images, [])
    }

    /// Ek almayan kutuda (sade hub chat'i) kural AppKit'inkidir.
    func testWithoutAttachmentSupportNothingIsClaimed() throws {
        (textView.onImages, textView.onFiles) = (nil, nil)
        pasteboard.clearContents()
        pasteboard.setData(try Self.png(), forType: .png)
        XCTAssertFalse(pressPaste())
    }
}
