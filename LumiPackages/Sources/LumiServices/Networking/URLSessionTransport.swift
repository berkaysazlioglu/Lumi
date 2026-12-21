import Foundation
import LumiKit

/// URLSession'lı HTTP taşıması. Ağ hatası (`URLError`) fırlatır; HTTP hata
/// durumlarını yanıt olarak döner — yorum istemcinindir.
public struct URLSessionTransport: HTTPTransporting {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func send(_ request: URLRequest) async throws -> HTTPResponse {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            return HTTPResponse(status: 0, body: data)
        }
        var headers: [String: String] = [:]
        for (key, value) in http.allHeaderFields {
            if let key = key as? String, let value = value as? String { headers[key] = value }
        }
        return HTTPResponse(status: http.statusCode, body: data, headers: headers)
    }
}
