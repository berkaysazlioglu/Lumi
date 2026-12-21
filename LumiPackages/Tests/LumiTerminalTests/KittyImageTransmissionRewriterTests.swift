import AppKit
import Foundation
import SwiftTerm
import XCTest
@testable import LumiTerminal

/// Karar 203: büyük PNG dosya aktarımı önizleme boyutunda ham RGBA aktarımına
/// çevrilir; dönüştürülemeyen her bayt aynen geçer ve akış chunk sınırından
/// bağımsızdır.
final class KittyImageTransmissionRewriterTests: XCTestCase {
    private typealias RawImage = KittyImageTransmissionRewriter.RawImage

    private final class Calls {
        var downsampled: [(path: String, columns: Int?, rows: Int?)] = []
        var written: [Data] = []
    }

    private let image = RawImage(rgba: Data(repeating: 7, count: 2 * 3 * 4), width: 2, height: 3)

    private func makeRewriter(
        _ calls: Calls = Calls(), image: RawImage? = nil, temporaryPath: String? = "/tmp/lumi-tty-graphics-protocol-x.rgba"
    ) -> KittyImageTransmissionRewriter {
        let result = image ?? self.image
        return KittyImageTransmissionRewriter(
            downsample: { path, columns, rows in
                calls.downsampled.append((path, columns, rows))
                return path.hasSuffix("missing.png") ? nil : result
            },
            writeTemporary: { data in
                calls.written.append(data)
                return temporaryPath
            }
        )
    }

    private func transfer(_ control: String, path: String = "/tmp/shot.png") -> Data {
        Data("\u{1B}_G\(control);\(Data(path.utf8).base64EncodedString())\u{1B}\\".utf8)
    }

    private var rewritten: Data {
        let payload = Data("/tmp/lumi-tty-graphics-protocol-x.rgba".utf8).base64EncodedString()
        return Data("\u{1B}_Ga=T,U=1,i=42,c=16,r=8,q=2,f=32,s=2,v=3,t=t;\(payload)\u{1B}\\".utf8)
    }

    private let pngTransfer = "a=T,U=1,i=42,f=100,t=f,c=16,r=8,q=2"

    // MARK: - Dönüşüm

    func testPNGFileTransferBecomesRawTemporaryFileTransfer() {
        let calls = Calls()
        let rewriter = makeRewriter(calls)

        let output = rewriter.rewrite(Data("before ".utf8) + transfer(pngTransfer) + Data(" after".utf8))

        XCTAssertEqual(output, Data("before ".utf8) + rewritten + Data(" after".utf8))
        XCTAssertEqual(calls.downsampled.first?.path, "/tmp/shot.png")
        XCTAssertEqual(calls.downsampled.first?.columns, 16)
        XCTAssertEqual(calls.downsampled.first?.rows, 8)
        XCTAssertEqual(calls.written, [image.rgba])
    }

    func testEveryChunkSplitProducesTheSameStream() {
        let stream = Data("ls\r\n\u{1B}[31mred\u{1B}[0m ".utf8) + transfer(pngTransfer) + Data("\u{1B}[2Kdone\u{1B}".utf8)
        let whole = makeRewriter()
        let expected = whole.rewrite(stream) + whole.flush()

        for split in 1 ..< stream.count {
            let rewriter = makeRewriter()
            var output = rewriter.rewrite(stream.prefix(split))
            output += rewriter.rewrite(stream.suffix(from: split))
            output += rewriter.flush()
            XCTAssertEqual(output, expected, "bölme noktası \(split)")
        }
        XCTAssertTrue(expected.range(of: rewritten) != nil)
    }

    func testByteAtATimeFeedMatchesWholeFeed() {
        let stream = transfer(pngTransfer) + Data("x".utf8) + transfer(pngTransfer)
        let rewriter = makeRewriter()
        var output = Data()
        for byte in stream { output += rewriter.rewrite(Data([byte])) }
        output += rewriter.flush()
        XCTAssertEqual(output, rewritten + Data("x".utf8) + rewritten)
    }

    // MARK: - Aynen geçenler

    func testSequencesThatCannotBeConvertedPassThroughUnchanged() {
        let untouched: [Data] = [
            transfer("a=T,i=1,f=32,t=f,s=2,v=3"),                 // PNG değil
            transfer("a=T,i=1,f=100,t=t"),                        // zaten geçici dosya
            transfer("a=T,i=1,f=100,t=f,m=1"),                    // parçalı
            transfer("a=T,i=1,f=100,t=f,S=10,O=5"),               // dosya dilimi
            transfer("a=T,i=1,f=100,t=f,o=z"),                    // sıkıştırılmış
            transfer("a=q,i=1,f=100,t=f"),                        // sorgu
            transfer("a=T,i=1,f=100,t=f", path: "/tmp/missing.png"), // indirilemeyen
            Data("\u{1B}_Ga=d,d=I,i=3\u{1B}\\".utf8),              // payload'sız (silme)
            Data("\u{1B}_Xbaşka bir APC\u{1B}\\".utf8),
            Data("\u{1B}]0;başlık\u{07}\u{1B}[1;31mmetin\u{1B}[0m\r\n".utf8),
        ]
        for sequence in untouched {
            let rewriter = makeRewriter()
            XCTAssertEqual(rewriter.rewrite(sequence) + rewriter.flush(), sequence, String(decoding: sequence, as: UTF8.self))
        }
    }

    func testWriteFailureKeepsTheOriginalTransfer() {
        let rewriter = makeRewriter(temporaryPath: nil)
        XCTAssertEqual(rewriter.rewrite(transfer(pngTransfer)), transfer(pngTransfer))
    }

    func testMalformedDownsampleResultKeepsTheOriginalTransfer() {
        let rewriter = makeRewriter(image: RawImage(rgba: Data(count: 5), width: 2, height: 3))
        XCTAssertEqual(rewriter.rewrite(transfer(pngTransfer)), transfer(pngTransfer))
    }

    /// Bayt taşıyan (`t=d`) büyük aktarım bekletilmez: sınırı aşınca akar.
    func testLargeInlineTransferIsNotHeldBack() {
        let rewriter = makeRewriter()
        let head = Data("\u{1B}_Ga=T,i=9,f=100;".utf8) + Data(repeating: UInt8(ascii: "A"), count: 4096)
        XCTAssertEqual(rewriter.rewrite(head), Data(), "kısa yarım dizi beklenir")

        let body = Data(repeating: UInt8(ascii: "B"), count: KittyImageTransmissionRewriter.maxSequenceLength)
        let flushed = rewriter.rewrite(body)
        XCTAssertEqual(flushed, head + body, "sınır aşılınca bekleyen her şey aynen çıkar")

        let tail = Data("CC\u{1B}\\ok".utf8)
        XCTAssertEqual(rewriter.rewrite(tail), tail)
    }

    func testPlainOutputIsReturnedWithoutCopyOrDelay() {
        let rewriter = makeRewriter()
        let chunk = Data("plain output \u{1B}[32mwith colors\u{1B}[0m\r\n".utf8)
        XCTAssertEqual(rewriter.rewrite(chunk), chunk)
        XCTAssertEqual(rewriter.flush(), Data())
    }

    func testTrailingEscapeIsHeldUntilTheNextChunkDecides() {
        let rewriter = makeRewriter()
        XCTAssertEqual(rewriter.rewrite(Data("abc\u{1B}".utf8)), Data("abc".utf8))
        XCTAssertEqual(rewriter.rewrite(Data("[0mdef".utf8)), Data("\u{1B}[0mdef".utf8))
    }

    func testFlushReleasesAnUnfinishedSequence() {
        let rewriter = makeRewriter()
        let partial = Data("\u{1B}_Ga=T,i=1,f=100,t=f;abc".utf8)
        XCTAssertEqual(rewriter.rewrite(partial), Data())
        XCTAssertEqual(rewriter.flush(), partial)
        XCTAssertEqual(rewriter.flush(), Data())
    }

    func testAbortedSequenceRestartsAtTheInterruptingEscape() {
        let rewriter = makeRewriter()
        let stream = Data("\u{1B}_Ga=T,i=1,f=100,t=f;abc".utf8) + transfer(pngTransfer)
        let output = rewriter.rewrite(stream) + rewriter.flush()
        XCTAssertEqual(output, Data("\u{1B}_Ga=T,i=1,f=100,t=f;abc".utf8) + rewritten)
    }

    func testRandomBytesRoundTripWhenNothingIsConvertible() {
        var generator = SystemRandomNumberGenerator()
        for _ in 0 ..< 200 {
            let length = Int.random(in: 1 ... 400, using: &generator)
            // ESC, `_`, `G`, `\` ve `;` yoğun: durum makinesinin her dalı zorlanır.
            let alphabet: [UInt8] = [0x1B, 0x5F, 0x47, 0x5C, 0x3B, 0x61, 0x3D, 0x2C, 0x0A]
            let stream = Data((0 ..< length).map { _ in alphabet.randomElement(using: &generator)! })
            let rewriter = makeRewriter(image: RawImage(rgba: Data(), width: 1, height: 1)) // her dönüşüm geçersiz
            var output = Data()
            var offset = 0
            while offset < stream.count {
                let step = Int.random(in: 1 ... 17, using: &generator)
                output += rewriter.rewrite(stream.subdata(in: offset ..< min(stream.count, offset + step)))
                offset += step
            }
            output += rewriter.flush()
            XCTAssertEqual(output, stream)
        }
    }
}

/// Gerçek PNG + gerçek SwiftTerm: indirilmiş aktarım emülatörde görsel olarak belirir.
@MainActor
final class KittyImageDownsampleIntegrationTests: XCTestCase {
    private func makePNG(width: Int, height: Int) throws -> URL {
        let rep = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: width * 4, bitsPerPixel: 32
        ))
        let data = try XCTUnwrap(rep.bitmapData)
        for index in 0 ..< width * height {
            data[index * 4] = 220
            data[index * 4 + 1] = UInt8(index % 251)
            data[index * 4 + 2] = 40
            data[index * 4 + 3] = 255
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("lumi-kitty-test-\(UUID().uuidString).png")
        try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: url)
        return url
    }

    func testLargePNGIsDownsampledToTheCellBoxKeepingAspectRatio() throws {
        let url = try makePNG(width: 2000, height: 1000)
        defer { try? FileManager.default.removeItem(at: url) }
        let downsampler = KittyImageDownsampler()

        let image = try XCTUnwrap(downsampler.image(path: url.path, columns: 16, rows: 8))

        XCTAssertEqual(image.width, 16 * KittyImageDownsampler.pixelsPerColumn)
        XCTAssertEqual(image.height, image.width / 2, "en-boy oranı korunur")
        XCTAssertEqual(image.rgba.count, image.width * image.height * 4)
        XCTAssertEqual(downsampler.image(path: url.path, columns: 16, rows: 8), image, "ikinci istek önbellekten")
    }

    func testSmallPNGThatAlreadyFitsIsLeftAlone() throws {
        let url = try makePNG(width: 32, height: 32)
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertNil(KittyImageDownsampler().image(path: url.path, columns: 16, rows: 8))
        XCTAssertNil(KittyImageDownsampler().image(path: "/nonexistent/x.png", columns: 16, rows: 8))
    }

    func testRewrittenTransferRendersInTheEmulatorAndConsumesTheTemporaryFile() throws {
        let url = try makePNG(width: 1600, height: 1000)
        defer { try? FileManager.default.removeItem(at: url) }
        var temporaryPaths: [String] = []
        let downsampler = KittyImageDownsampler()
        let rewriter = KittyImageTransmissionRewriter(
            downsample: { downsampler.image(path: $0, columns: $1, rows: $2) },
            writeTemporary: { data in
                let path = KittyImageDownsampler.writeTemporary(data)
                if let path { temporaryPaths.append(path) }
                return path
            }
        )
        let view = DropAwareTerminalView(
            frame: NSRect(x: 0, y: 0, width: 800, height: 500), font: .monospacedSystemFont(ofSize: 13, weight: .regular)
        )
        let window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView?.addSubview(view)

        let diacritics: [UInt32] = [0x0305, 0x030D, 0x030E, 0x0310, 0x0312, 0x033D, 0x033E, 0x033F, 0x0346, 0x034A, 0x034B, 0x034C, 0x0350, 0x0351, 0x0352, 0x0357]
        var stream = "\u{1B}_Ga=T,U=1,i=66051,f=100,t=f,c=16,r=8,q=2;\(Data(url.path.utf8).base64EncodedString())\u{1B}\\"
        for row in 0 ..< 8 {
            stream += "\u{1B}[38;2;1;2;3m"
            for column in 0 ..< 16 {
                stream += String(try XCTUnwrap(UnicodeScalar(0x10EEEE)))
                stream += String(try XCTUnwrap(UnicodeScalar(diacritics[row])))
                stream += String(try XCTUnwrap(UnicodeScalar(diacritics[column])))
            }
            stream += "\u{1B}[39m\r\n"
        }
        let emulatorBytes = rewriter.rewrite(Data(stream.utf8))
        XCTAssertNotEqual(emulatorBytes, Data(stream.utf8), "aktarım dönüştürülmeli")
        XCTAssertEqual(temporaryPaths.count, 1)
        view.feed(byteArray: ArraySlice([UInt8](emulatorBytes)))

        XCTAssertFalse(FileManager.default.fileExists(atPath: temporaryPaths[0]), "emülatör geçici dosyayı okuyup siler")
        let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.getTerminal().updateFullScreen()
        view.cacheDisplay(in: view.bounds, to: rep)
        // Görsel kutuya en-boy oranıyla oturur (kenar bantları boş kalabilir):
        // yerleşim bölgesinde görselin kırmızı ağırlıklı piksellerinden aranır.
        var reddest: CGFloat = 0
        for y in stride(from: 0, to: min(rep.pixelsHigh, 320), by: 4) {
            for x in stride(from: 0, to: min(rep.pixelsWide, 320), by: 4) {
                guard let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                if color.redComponent > 0.6, color.blueComponent < 0.4 { reddest = max(reddest, color.redComponent) }
            }
        }
        XCTAssertGreaterThan(reddest, 0.6, "görselin kırmızı ağırlıklı pikselleri çizilmeli")
    }
}
