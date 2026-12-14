import Foundation
import Security

private struct ErrorWrapper: Decodable {
    struct E: Decodable { let message: String }
    let error: E
}

struct APIError: LocalizedError {
    let status: Int
    let message: String
    var errorDescription: String? { message }
}

enum Keychain {
    private static let service = "com.hafifdombilimsi.dostbagi"

    static func set(_ value: String?, for key: String) {
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                   kSecAttrService as String: service,
                                   kSecAttrAccount as String: key]
        SecItemDelete(base as CFDictionary)
        guard let value = value, let data = value.data(using: .utf8) else { return }
        var add = base
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(add as CFDictionary, nil)
    }

    static func get(_ key: String) -> String? {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: key,
                                    kSecReturnData as String: true,
                                    kSecMatchLimit as String: kSecMatchLimitOne]
        var out: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }
}

/// Sunucuyla konuşan tek nokta. Tünel adresi değiştiyse bir kez yeni adresi bulup tekrar dener.
final class APIClient {
    static let shared = APIClient()

    var token: String? = Keychain.get("token")
    var onUnauthorized: (() -> Void)?

    private let decoder = JSONDecoder()
    private let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 30
        c.timeoutIntervalForResource = 600
        return URLSession(configuration: c)
    }()

    func setToken(_ t: String?) {
        token = t
        Keychain.set(t, for: "token")
    }

    /// Sunucunun verdiği göreli medya yolunu (/media/...) tam adrese çevirir.
    func mediaURL(_ path: String?) -> URL? {
        guard let path = path else { return nil }
        if path.hasPrefix("http") { return URL(string: path) }
        guard let base = ServerLocator.shared.cachedURL else { return nil }
        return URL(string: base.absoluteString + path)
    }

    // MARK: JSON istekleri

    func get<T: Decodable>(_ path: String, query: [String: String] = [:]) async throws -> T {
        try await call("GET", path, query: query, body: nil)
    }

    func post<T: Decodable>(_ path: String, _ body: [String: Any] = [:]) async throws -> T {
        try await call("POST", path, query: [:], body: body)
    }

    func put<T: Decodable>(_ path: String, _ body: [String: Any] = [:]) async throws -> T {
        try await call("PUT", path, query: [:], body: body)
    }

    func patch<T: Decodable>(_ path: String, _ body: [String: Any] = [:]) async throws -> T {
        try await call("PATCH", path, query: [:], body: body)
    }

    @discardableResult
    func delete(_ path: String) async throws -> OKResponse {
        try await call("DELETE", path, query: [:], body: nil)
    }

    func call<T: Decodable>(_ method: String, _ path: String, query: [String: String], body: [String: Any]?) async throws -> T {
        let bodyData = try body.map { try JSONSerialization.data(withJSONObject: $0) }
        return try await perform(retry: true) { base in
            var comps = URLComponents(string: base.absoluteString + path)!
            if !query.isEmpty { comps.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) } }
            var req = URLRequest(url: comps.url!)
            req.httpMethod = method
            if let bodyData = bodyData {
                req.httpBody = bodyData
                req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            }
            return req
        } send: { req in
            try await self.session.data(for: req)
        }
    }

    // MARK: Dosya yükleme (ham gövde)

    func upload<T: Decodable>(_ path: String, query: [String: String], data: Data? = nil, fileURL: URL? = nil, contentType: String) async throws -> T {
        try await perform(retry: true) { base in
            var comps = URLComponents(string: base.absoluteString + path)!
            comps.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
            var req = URLRequest(url: comps.url!)
            req.httpMethod = "POST"
            req.timeoutInterval = 600
            req.setValue(contentType, forHTTPHeaderField: "Content-Type")
            return req
        } send: { req in
            if let fileURL = fileURL {
                return try await self.session.upload(for: req, fromFile: fileURL)
            }
            return try await self.session.upload(for: req, from: data ?? Data())
        }
    }

    // MARK: Ortak akış

    private func perform<T: Decodable>(retry: Bool,
                                       build: (URL) throws -> URLRequest,
                                       send: (URLRequest) async throws -> (Data, URLResponse)) async throws -> T {
        let base = try await ServerLocator.shared.currentURL()
        var req = try build(base)
        if let token = token { req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await send(req)
        } catch {
            // Tünel adresi değişmiş olabilir: yeni adresi bul, bir kez daha dene.
            if retry, let fresh = await ServerLocator.shared.refresh(), fresh != base {
                return try await perform(retry: false, build: build, send: send)
            }
            throw APIError(status: 0, message: "Sunucuya ulaşılamadı. İnternet bağlantını kontrol et.")
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let isJSON = ((response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Type") ?? "").contains("json")
        if !isJSON || status >= 520 {
            if retry, let fresh = await ServerLocator.shared.refresh(), fresh != base {
                return try await perform(retry: false, build: build, send: send)
            }
            throw APIError(status: status, message: "Sunucu şu an yanıt vermiyor (\(status)). Biraz sonra tekrar dene.")
        }
        if status == 401 {
            await MainActor.run { self.onUnauthorized?() }
        }
        guard (200..<300).contains(status) else {
            let message = (try? decoder.decode(ErrorWrapper.self, from: data))?.error.message ?? "Beklenmeyen bir hata oldu (\(status))."
            throw APIError(status: status, message: message)
        }
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            #if DEBUG
            print("Çözümleme hatası \(T.self): \(error)")
            #endif
            throw APIError(status: status, message: "Sunucudan gelen veri okunamadı. Uygulamayı güncellemen gerekebilir.")
        }
    }
}
