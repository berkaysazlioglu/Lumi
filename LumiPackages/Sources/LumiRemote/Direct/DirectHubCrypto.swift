import CryptoKit
import Foundation

/// Yerel ağ kanalının el sıkışması ve şifrelemesi (karar 216).
///
/// Her bağlantıda iki taraf geçici X25519 anahtarı üretir; hub, iki mesajı da kapsayan
/// özeti kalıcı Ed25519 anahtarıyla imzalar. Oturum anahtarları ortak sırdan HKDF ile
/// yön başına ayrı türetilir, çerçeveler ChaCha20-Poly1305 ile artan sayaçla mühürlenir.
/// Eski trafiği kaydeden, hub'ın kalıcı anahtarını sonradan ele geçirse de çözemez.
enum DirectHubCrypto {
    static let protocolName = "lumi-direct-v1"
    static let publicKeyLength = 32
    static let signatureLength = 64

    enum Failure: Error, Equatable {
        case malformed
        case badSignature
        /// Hub sabitlenen kimlikten farklı bir anahtar gösterdi.
        case keyChanged
    }

    /// Controller → hub: ad + geçici açık anahtar.
    static func clientHello(_ ephemeral: Curve25519.KeyAgreement.PrivateKey) -> Data {
        Data(protocolName.utf8) + ephemeral.publicKey.rawRepresentation
    }

    /// Hub tarafı: istemci mesajını doğrular, cevabı ve oturum anahtarlarını üretir.
    static func accept(
        clientHello: Data, identity: Curve25519.Signing.PrivateKey
    ) throws -> (reply: Data, keys: SessionKeys) {
        let name = Data(protocolName.utf8)
        guard clientHello.count == name.count + publicKeyLength, clientHello.starts(with: name) else {
            throw Failure.malformed
        }
        let clientKey = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: clientHello.suffix(publicKeyLength))
        let ephemeral = Curve25519.KeyAgreement.PrivateKey()
        let head = ephemeral.publicKey.rawRepresentation + identity.publicKey.rawRepresentation
        let transcript = digest(clientHello, head)
        let signature = try identity.signature(for: transcript)
        let secret = try ephemeral.sharedSecretFromKeyAgreement(with: clientKey)
        return (head + signature, SessionKeys(secret: secret, transcript: transcript, isHub: true))
    }

    /// Controller tarafı: imzayı ve (varsa) sabitlenen anahtarı doğrular.
    static func finish(
        clientHello: Data, ephemeral: Curve25519.KeyAgreement.PrivateKey, reply: Data, pinnedKey: Data?
    ) throws -> (hubKey: Data, keys: SessionKeys) {
        guard reply.count == publicKeyLength * 2 + signatureLength else { throw Failure.malformed }
        let bytes = Data(reply)
        let head = bytes.prefix(publicKeyLength * 2)
        let hubEphemeral = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: head.prefix(publicKeyLength))
        let hubKey = Data(head.suffix(publicKeyLength))
        let transcript = digest(clientHello, Data(head))
        guard try Curve25519.Signing.PublicKey(rawRepresentation: hubKey)
            .isValidSignature(bytes.suffix(signatureLength), for: transcript) else { throw Failure.badSignature }
        if let pinnedKey, pinnedKey != hubKey { throw Failure.keyChanged }
        let secret = try ephemeral.sharedSecretFromKeyAgreement(with: hubEphemeral)
        return (hubKey, SessionKeys(secret: secret, transcript: transcript, isHub: false))
    }

    /// Kullanıcının iki Mac'te karşılaştırdığı kısa kimlik (`A1B2-C3D4-…`, 80 bit).
    static func fingerprint(_ publicKey: Data) -> String {
        let hex = SHA256.hash(data: publicKey).prefix(10).map { String(format: "%02X", $0) }.joined()
        return stride(from: 0, to: hex.count, by: 4).map { offset in
            let start = hex.index(hex.startIndex, offsetBy: offset)
            return String(hex[start..<hex.index(start, offsetBy: 4)])
        }.joined(separator: "-")
    }

    private static func digest(_ clientHello: Data, _ head: Data) -> Data {
        Data(SHA256.hash(data: Data(protocolName.utf8) + clientHello + head))
    }

    struct SessionKeys {
        var sealer: Sealer
        var opener: Opener

        fileprivate init(secret: SharedSecret, transcript: Data, isHub: Bool) {
            func key(_ direction: String) -> SymmetricKey {
                secret.hkdfDerivedSymmetricKey(
                    using: SHA256.self, salt: transcript,
                    sharedInfo: Data("\(protocolName) \(direction)".utf8), outputByteCount: 32)
            }
            let toHub = key("controller-to-hub"), toController = key("hub-to-controller")
            sealer = Sealer(key: isHub ? toController : toHub)
            opener = Opener(key: isHub ? toHub : toController)
        }
    }

    /// Sayaç nonce'tur: aynı anahtarla iki çerçeve asla aynı nonce'u kullanmaz; atlanan,
    /// yinelenen ya da sırası değişen çerçeve açılmaz.
    struct Sealer {
        fileprivate let key: SymmetricKey
        private var counter: UInt64 = 0

        fileprivate init(key: SymmetricKey) { self.key = key }

        mutating func seal(_ plain: Data) throws -> Data {
            let box = try ChaChaPoly.seal(plain, using: key, nonce: nonce(counter))
            counter += 1
            return box.ciphertext + box.tag
        }
    }

    struct Opener {
        fileprivate let key: SymmetricKey
        private var counter: UInt64 = 0

        fileprivate init(key: SymmetricKey) { self.key = key }

        mutating func open(_ sealed: Data) throws -> Data {
            guard sealed.count >= overhead else { throw Failure.malformed }
            let box = try ChaChaPoly.SealedBox(
                nonce: nonce(counter), ciphertext: sealed.dropLast(overhead), tag: sealed.suffix(overhead))
            let plain = try ChaChaPoly.open(box, using: key)
            counter += 1
            return plain
        }
    }

    /// Poly1305 etiketi.
    static let overhead = 16

    private static func nonce(_ counter: UInt64) throws -> ChaChaPoly.Nonce {
        try ChaChaPoly.Nonce(data: Data(count: 4) + withUnsafeBytes(of: counter.littleEndian) { Data($0) })
    }
}
