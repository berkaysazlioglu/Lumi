import LumiKit
import Testing

// Adresle eklenen hub'lar (karar 216).
struct DirectHubModelsTests {
    @Test(arguments: [
        ("192.168.1.20", "192.168.1.20", DirectHubAddress.defaultPort),
        (" 10.0.0.5:5000 ", "10.0.0.5", 5000),
        ("Build-Mac.local", "build-mac.local", DirectHubAddress.defaultPort),
        ("build:80", "build", 80),
        ("fd00::1", "fd00::1", DirectHubAddress.defaultPort),
        ("[fe80::1%en0]:47601", "fe80::1%en0", 47601),
        ("[::1]", "::1", DirectHubAddress.defaultPort),
    ])
    func parsesAddresses(raw: String, host: String, port: UInt16) throws {
        let address = try #require(DirectHubAddress(raw))
        #expect(address == DirectHubAddress(host: host, port: port))
        #expect(DirectHubAddress(address.description) == address)
    }

    @Test(arguments: [
        "", "192.168.1", "192.168.1.300", "1.2.3.4:0", "1.2.3.4:70000", "1.2.3.4:", "http://x", "a b", "-x", "[1.2.3.4]:5",
        "[fd00::1", "[fd00::1]5", "fd00:::1", "mac..local", "1.2.3.4:+5",
    ])
    func rejectsMalformedAddresses(raw: String) {
        #expect(DirectHubAddress(raw) == nil)
    }

    @Test func parsesListsAndReportsWhatItCannotRead() {
        let result = DirectHubAddress.parseList("192.168.1.20, 192.168.1.21:5000\nmac.local;192.168.1.20  999.1.1.1")
        #expect(result.addresses.map(\.description) == ["192.168.1.20:47600", "192.168.1.21:5000", "mac.local:47600"])
        #expect(result.invalid == ["999.1.1.1"])
    }

    @Test func onlyLocalNetworksAreAccepted() {
        let mapped: [UInt8] = Array(repeating: 0, count: 10) + [0xFF, 0xFF]
        for local: [UInt8] in [[127, 0, 0, 1], [10, 1, 1, 1], [172, 16, 0, 1], [172, 31, 9, 9], [192, 168, 1, 1], [169, 254, 1, 1],
                               [100, 64, 0, 1], [100, 127, 0, 1], mapped + [192, 168, 1, 1],
                               Array(repeating: 0, count: 15) + [1], [0xFD] + Array(repeating: 0, count: 15),
                               [0xFE, 0x80] + Array(repeating: 0, count: 14)] {
            #expect(LocalNetworkAddress.isLocal(local), "\(local)")
        }
        for remote: [UInt8] in [[8, 8, 8, 8], [172, 32, 0, 1], [192, 169, 0, 1], [100, 128, 0, 1], [0, 0, 0, 0], mapped + [8, 8, 8, 8],
                                [0x20, 0x01] + Array(repeating: 0, count: 14), []] {
            #expect(!LocalNetworkAddress.isLocal(remote), "\(remote)")
        }
    }
}
