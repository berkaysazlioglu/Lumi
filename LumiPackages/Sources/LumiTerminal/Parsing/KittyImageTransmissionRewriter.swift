import Foundation

/// Kitty grafik protokolüyle DOSYADAN aktarılan büyük PNG'leri, önizleme
/// boyutuna indirilmiş ham RGBA aktarımına çeviren akış dönüştürücüsü (karar 203).
///
/// **Neden var.** Claude Code yapıştırılan / `Read` edilen görseli terminale
/// `ESC _ G … t=f,f=100 ; base64(yol) ESC \` ile, yani tam çözünürlüklü PNG
/// dosyası olarak verir; ekranda 16×8 ya da en çok 40×14 hücre kaplar.
/// SwiftTerm PNG'yi bayt olarak saklar ve görselin göründüğü HER çizimde
/// baştan çözer. Ölçüm (M5 Max): 2880×1800'lük ekran görüntüsü önizlemesi
/// olan terminalin tam çizimi ~50 ms, görselsiz 4 ms — Claude çalışırken
/// saniyede ~10 kez yeniden çizdiği için kare hızı 3–5'e düşüyordu.
///
/// Ham RGBA (`f=32`) aktarımında çözülecek bir şey yoktur; boyut da hücre
/// kutusuna indirildiği için bellek ve çizim küçülür. Görselin kendisi, kimliği
/// ve yerleşimi değişmez — yalnız aktarımın TAŞIYICISI değişir. Dönüştürülemeyen
/// her dizi (PNG olmayan, parçalı, okunamayan dosya, küçük görsel) AYNEN geçer.
///
/// **Akış güvenliği.** Saf bayt dönüştürücüsüdür ve chunk sınırından bağımsızdır:
/// yarım kalan bir kitty dizisi `maxSequenceLength`'e kadar bekletilir, aşarsa
/// (bayt taşıyan büyük aktarım) olduğu gibi bırakılır. Kitty dizisi içermeyen
/// chunk kopyalanmadan döner.
final class KittyImageTransmissionRewriter {
    /// İndirilmiş görselin ham pikselleri (premultiplied RGBA8, satır = width × 4).
    struct RawImage: Equatable {
        let rgba: Data
        let width: Int
        let height: Int
    }

    /// `(yol, sütun, satır)` → indirilmiş görsel; `nil` = dokunma (özgün aktarım geçer).
    typealias Downsample = (_ path: String, _ columns: Int?, _ rows: Int?) -> RawImage?
    /// Ham pikselleri emülatörün okuyup sileceği geçici dosyaya yazar; yol döner.
    typealias WriteTemporary = (_ rgba: Data) -> String?

    /// Dosya aktarımı dizisinin üst sınırı: kontrol + base64 yol + çerçeve.
    static let maxSequenceLength = 16 * 1024

    private static let escape: UInt8 = 0x1B
    private static let apcIntroducer = UInt8(ascii: "_")
    private static let graphicsKey = UInt8(ascii: "G")
    private static let stringTerminator = UInt8(ascii: "\\")
    private static let payloadSeparator = UInt8(ascii: ";")
    /// Yeniden yazılan aktarımın kendi belirlediği alanlar — özgünden taşınmaz.
    private static let rewrittenKeys: Set<Substring> = ["f", "t", "s", "v"]
    /// Varlığı aktarımı dönüştürülemez kılan alanlar: dosyanın bir dilimi
    /// (`S`/`O`), sıkıştırma (`o`), parçalı gönderim (`m`).
    private static let unsupportedKeys: Set<Substring> = ["S", "O", "o", "m"]

    private let downsample: Downsample
    private let writeTemporary: WriteTemporary
    /// Sonu gelmemiş kitty dizisi (ya da başlangıcı olabilecek sondaki ESC).
    private var carry = Data()

    init(downsample: @escaping Downsample, writeTemporary: @escaping WriteTemporary) {
        self.downsample = downsample
        self.writeTemporary = writeTemporary
    }

    /// Chunk'ı dönüştürür. Dönen veri emülatöre gidecek baytlardır; bekletilen
    /// kuyruk bir sonraki çağrıda (ya da `flush`'ta) çıkar.
    func rewrite(_ chunk: Data) -> Data {
        guard !chunk.isEmpty else { return chunk }
        if carry.isEmpty, !Self.mayContainGraphics(chunk) { return chunk }
        let input = carry.isEmpty ? chunk : carry + chunk
        carry = Data()
        return process([UInt8](input))
    }

    /// Bekletilen baytları olduğu gibi verir (terminal kapanışı).
    func flush() -> Data {
        let pending = carry
        carry = Data()
        return pending
    }

    // MARK: - Tarama

    /// Hızlı yol: chunk'ta `ESC _` yok ve son bayt ESC değilse yapılacak iş yoktur.
    private static func mayContainGraphics(_ chunk: Data) -> Bool {
        if chunk.last == escape { return true }
        return chunk.withUnsafeBytes { raw -> Bool in
            guard let base = raw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return false }
            var index = 0
            let count = raw.count
            while index < count, let found = memchr(base + index, Int32(escape), count - index) {
                let position = base.distance(to: found.assumingMemoryBound(to: UInt8.self))
                if position + 1 < count, base[position + 1] == apcIntroducer { return true }
                index = position + 1
            }
            return false
        }
    }

    private func process(_ input: [UInt8]) -> Data {
        var output = Data()
        output.reserveCapacity(input.count)
        /// Henüz çıktıya yazılmamış bölgenin başı.
        var emitted = 0
        var search = 0
        let count = input.count

        while let start = Self.index(of: Self.escape, in: input, from: search) {
            let remaining = count - start
            if remaining < 3 {
                // Dizinin başı olabilir (ESC ya da ESC _): gerisi gelene dek beklet.
                if remaining == 1 || input[start + 1] == Self.apcIntroducer {
                    return hold(input, from: start, emitted: emitted, into: &output)
                }
                search = start + 1
                continue
            }
            guard input[start + 1] == Self.apcIntroducer, input[start + 2] == Self.graphicsKey else {
                search = start + 1
                continue
            }
            switch Self.terminator(in: input, bodyStart: start + 3) {
            case .found(let terminator):
                if let replacement = transform(Array(input[(start + 3) ..< terminator])) {
                    output.append(contentsOf: input[emitted ..< start])
                    output.append(contentsOf: replacement)
                    emitted = terminator + 2
                }
                search = terminator + 2
            case .aborted(let at):
                // Gövdede ST olmayan bir ESC: dizi yarıda kesilmiş; o ESC yeni bir
                // dizinin başı olabilir.
                search = at
            case .incomplete:
                if count - start > Self.maxSequenceLength {
                    // Bayt taşıyan büyük aktarım: dönüştürülmez, bekletilmez.
                    search = start + 3
                } else {
                    return hold(input, from: start, emitted: emitted, into: &output)
                }
            }
        }
        output.append(contentsOf: input[emitted...])
        return output
    }

    private func hold(_ input: [UInt8], from start: Int, emitted: Int, into output: inout Data) -> Data {
        output.append(contentsOf: input[emitted ..< start])
        carry = Data(input[start...])
        return output
    }

    private enum Terminator {
        /// `ESC \`'in ESC'sinin indeksi.
        case found(Int)
        case aborted(at: Int)
        case incomplete
    }

    private static func terminator(in input: [UInt8], bodyStart: Int) -> Terminator {
        guard let escapeIndex = index(of: escape, in: input, from: bodyStart) else { return .incomplete }
        guard escapeIndex + 1 < input.count else { return .incomplete }
        return input[escapeIndex + 1] == stringTerminator ? .found(escapeIndex) : .aborted(at: escapeIndex)
    }

    private static func index(of byte: UInt8, in input: [UInt8], from start: Int) -> Int? {
        guard start < input.count else { return nil }
        return input.withUnsafeBufferPointer { buffer -> Int? in
            guard let base = buffer.baseAddress,
                  let found = memchr(base + start, Int32(byte), input.count - start) else { return nil }
            return base.distance(to: found.assumingMemoryBound(to: UInt8.self))
        }
    }

    // MARK: - Dönüşüm

    /// `kontrol;payload` gövdesinden yeni dizi; dönüştürülemiyorsa `nil`.
    private func transform(_ body: [UInt8]) -> [UInt8]? {
        guard let separator = body.firstIndex(of: Self.payloadSeparator) else { return nil }
        let fields = String(decoding: body[..<separator], as: UTF8.self).split(separator: ",")
        guard let request = Self.fileRequest(fields),
              let path = KittyGraphicsFileParser.decodePath(Array(body[(separator + 1)...])),
              let image = downsample(path, request.columns, request.rows),
              image.rgba.count == image.width * image.height * 4,
              let temporaryPath = writeTemporary(image.rgba) else { return nil }

        let kept = fields.filter { field in
            guard let key = field.split(separator: "=", maxSplits: 1).first else { return false }
            return !Self.rewrittenKeys.contains(key)
        }
        // `t=t`: emülatör dosyayı okuyunca siler (kitty'nin geçici dosya ortamı).
        let control = (kept.map(String.init) + ["f=32", "s=\(image.width)", "v=\(image.height)", "t=t"])
            .joined(separator: ",")
        var sequence: [UInt8] = [Self.escape, Self.apcIntroducer, Self.graphicsKey]
        sequence += Array(control.utf8)
        sequence.append(Self.payloadSeparator)
        sequence += Array(Data(temporaryPath.utf8).base64EncodedString().utf8)
        sequence += [Self.escape, Self.stringTerminator]
        return sequence
    }

    /// Kontrol bölümü dönüştürülebilir bir PNG dosya aktarımı mı: eylem aktarım
    /// (`a=T` / `a=t`, yoksa `t`), ortam kalıcı dosya (`t=f`), biçim PNG (`f=100`).
    private static func fileRequest(_ fields: [Substring]) -> (columns: Int?, rows: Int?)? {
        var action: Substring = "t"
        var medium: Substring = "d"
        var format: Substring = "32"
        var columns: Int?
        var rows: Int?
        for field in fields {
            let pair = field.split(separator: "=", maxSplits: 1)
            guard pair.count == 2 else { continue }
            if unsupportedKeys.contains(pair[0]), pair[1] != "0" { return nil }
            switch pair[0] {
            case "a": action = pair[1]
            case "t": medium = pair[1]
            case "f": format = pair[1]
            case "c": columns = Int(pair[1])
            case "r": rows = Int(pair[1])
            default: continue
            }
        }
        guard action == "T" || action == "t", medium == "f", format == "100" else { return nil }
        return (columns, rows)
    }
}
