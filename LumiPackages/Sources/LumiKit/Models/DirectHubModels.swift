import Foundation

// Yerel ağdaki hub'lara adresle bağlanma (karar 216, docs/design/08 "Doğrudan bağlantı").

/// Doğrudan bağlanılan hub'ın adresi: IP, `.local` / DNS adı ya da IPv6 + port.
public struct DirectHubAddress: Sendable, Equatable, Hashable {
    /// Hub dinleyicisinin varsayılan portu; adreste port yazılmazsa bu kullanılır.
    public static let defaultPort: UInt16 = 47600
    static let maxHostLength = 253

    public let host: String
    public let port: UInt16

    public init(host: String, port: UInt16 = DirectHubAddress.defaultPort) {
        self.host = host
        self.port = port
    }

    /// `ip`, `ip:port`, `host[:port]`, `[ipv6]:port` ya da çıplak IPv6. Geçersizse `nil`.
    public init?(_ raw: String) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let host: String, portText: String?
        if text.hasPrefix("[") {
            guard let close = text.firstIndex(of: "]") else { return nil }
            host = String(text[text.index(after: text.startIndex)..<close])
            let rest = text[text.index(after: close)...]
            guard host.contains(":"), rest.isEmpty || rest.hasPrefix(":") else { return nil }
            portText = rest.isEmpty ? nil : String(rest.dropFirst())
        } else if text.filter({ $0 == ":" }).count > 1 {
            // Köşeli parantezsiz IPv6: port yazılamaz, tamamı adrestir.
            host = text
            portText = nil
        } else {
            let parts = text.split(separator: ":", omittingEmptySubsequences: false)
            host = String(parts.first ?? "")
            portText = parts.count == 2 ? String(parts[1]) : nil
        }
        guard Self.isValidHost(host) else { return nil }
        if let portText {
            guard portText.allSatisfy({ $0.isASCII && $0.isNumber }),
                  let port = UInt16(portText), port > 0 else { return nil }
            self.init(host: host.lowercased(), port: port)
        } else {
            self.init(host: host.lowercased())
        }
    }

    /// Virgül, noktalı virgül, boşluk ya da satırla ayrılmış adresler; çözülemeyenler ayrı döner.
    public static func parseList(_ raw: String) -> (addresses: [DirectHubAddress], invalid: [String]) {
        var addresses: [DirectHubAddress] = [], invalid: [String] = []
        for part in raw.components(separatedBy: CharacterSet(charactersIn: ",;").union(.whitespacesAndNewlines))
        where !part.isEmpty {
            guard let address = DirectHubAddress(part) else {
                invalid.append(part)
                continue
            }
            if !addresses.contains(address) { addresses.append(address) }
        }
        return (addresses, invalid)
    }

    /// Kullanıcıya gösterilen ve geri okunabilen biçim; IPv6 köşeli parantezlidir.
    public var description: String {
        host.contains(":") ? "[\(host)]:\(port)" : "\(host):\(port)"
    }

    private static func isValidHost(_ host: String) -> Bool {
        guard !host.isEmpty, host.count <= maxHostLength else { return false }
        if host.contains(":") {
            // `fe80::1%en0` — bölge kimliği adresin parçası değildir.
            let address = host.split(separator: "%", maxSplits: 1).first.map(String.init) ?? ""
            var storage = in6_addr()
            return inet_pton(AF_INET6, address, &storage) == 1
        }
        if host.allSatisfy({ $0.isNumber || $0 == "." }) {
            var storage = in_addr()
            return inet_pton(AF_INET, host, &storage) == 1
        }
        return host.split(separator: ".", omittingEmptySubsequences: false).allSatisfy { label in
            !label.isEmpty && label.count <= 63 && !label.hasPrefix("-") && !label.hasSuffix("-")
                && label.allSatisfy { ($0.isASCII && ($0.isLetter || $0.isNumber)) || $0 == "-" || $0 == "_" }
        }
    }
}

/// Kullanıcının adresle eklediği hub (`remote.json` → `directHubs`).
public struct DirectHub: Sendable, Equatable, Identifiable {
    /// Kurulumda üretilen kalıcı kimlik; hatırlanan şifre Keychain'de bununla durur.
    public let id: String
    public var address: DirectHubAddress
    /// Kullanıcının verdiği ad; boşsa hub'ın bildirdiği ad, o da yoksa adres gösterilir.
    public var customName: String
    /// Hub'ın son bildirdiği ad.
    public var hubName: String
    /// İlk bağlantıda sabitlenen imza anahtarı (base64). Başka anahtar gösteren hub reddedilir.
    public var pinnedKey: String?

    public init(
        id: String = "lan-\(UUID().uuidString.lowercased())", address: DirectHubAddress,
        customName: String = "", hubName: String = "", pinnedKey: String? = nil
    ) {
        self.id = id
        self.address = address
        self.customName = customName
        self.hubName = hubName
        self.pinnedKey = pinnedKey
    }

    public var displayName: String {
        if !customName.isEmpty { return customName }
        return hubName.isEmpty ? address.description : hubName
    }
}

/// Bu Mac'in LAN dinleyicisinin durumu.
public struct RemoteDirectStatus: Sendable, Equatable {
    public enum Issue: Sendable, Equatable {
        case portInUse
        case failed(String)

        public var message: String {
            switch self {
            case .portInUse: return "This port is already in use. Pick another port."
            case .failed(let detail): return "Couldn't listen on this network (\(detail)). Lumi keeps retrying."
            }
        }
    }

    public var isListening: Bool
    public var issue: Issue?
    /// Hub kimliğinin parmak izi: karşı Mac'te görünenle aynı olmalı.
    public var fingerprint: String?

    public init(isListening: Bool = false, issue: Issue? = nil, fingerprint: String? = nil) {
        self.isListening = isListening
        self.issue = issue
        self.fingerprint = fingerprint
    }
}

/// Yerel ağ adresi kuralları: dinleyici yalnız bunlardan bağlantı kabul eder.
public enum LocalNetworkAddress {
    /// Loopback, RFC 1918, link-local, 100.64/10 (Tailscale / CGNAT), IPv6 ULA ve bunların
    /// IPv4-eşlemeli biçimleri. `bytes` ağ sırasında 4 ya da 16 bayttır.
    public static func isLocal(_ bytes: [UInt8]) -> Bool {
        switch bytes.count {
        case 4:
            switch (bytes[0], bytes[1]) {
            case (127, _), (10, _), (192, 168), (169, 254): return true
            case (172, 16...31), (100, 64...127): return true
            default: return false
            }
        case 16:
            if bytes[0..<10].allSatisfy({ $0 == 0 }), bytes[10] == 0xFF, bytes[11] == 0xFF {
                return isLocal(Array(bytes[12...]))
            }
            if bytes[0..<15].allSatisfy({ $0 == 0 }), bytes[15] == 1 { return true }
            return bytes[0] & 0xFE == 0xFC || (bytes[0] == 0xFE && bytes[1] & 0xC0 == 0x80)
        default:
            return false
        }
    }

    /// Bu Mac'in yerel ağdaki IPv4 adresleri (loopback ve link-local hariç).
    public static func current() -> [String] {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0 else { return [] }
        defer { freeifaddrs(head) }
        var found: [String] = []
        var cursor = head
        while let entry = cursor {
            defer { cursor = entry.pointee.ifa_next }
            let flags = Int32(entry.pointee.ifa_flags)
            guard flags & IFF_UP != 0, flags & IFF_LOOPBACK == 0,
                  let address = entry.pointee.ifa_addr, address.pointee.sa_family == UInt8(AF_INET) else { continue }
            let raw = address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr }
            let bytes = withUnsafeBytes(of: raw.s_addr) { Array($0) }
            guard isLocal(bytes), bytes[0] != 169 else { continue }
            let text = bytes.map(String.init).joined(separator: ".")
            if !found.contains(text) { found.append(text) }
        }
        return found
    }
}
