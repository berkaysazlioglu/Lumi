import Foundation

/// Ham HTTP yanıtı — istemci durum kodunu ve gövdeyi kendisi yorumlar.
public struct HTTPResponse: Sendable {
    public let status: Int
    public let body: Data
    public let headers: [String: String]

    public init(status: Int, body: Data, headers: [String: String] = [:]) {
        self.status = status
        self.body = body
        self.headers = headers
    }

    public func header(_ name: String) -> String? {
        headers.first { $0.key.caseInsensitiveCompare(name) == .orderedSame }?.value
    }
}

/// HTTP dikişi: canlıda URLSession, testlerde scriptli fake. Ağ hatası
/// fırlatır; HTTP hata durumları FIRLATMAZ, yanıt olarak döner. Kullananlar:
/// oturum sunucusu (karar 138) ve Ollama (karar 178/184).
public protocol HTTPTransporting: Sendable {
    func send(_ request: URLRequest) async throws -> HTTPResponse
}
