import Foundation
import CryptoKit

enum AppConfig {
    /// Sunucu, güncel adresini bu ntfy.sh konusuna Ed25519 ile imzalayarak yazar.
    static let discoveryTopic = "dostbagi-a5e9b9b7de2cd9927d68c6f6"
    /// Sunucudaki server/data/discovery-key.json içindeki açık anahtar (gizli değildir).
    static let discoveryPublicKey = "VexkBoTKseKAB6aThgJw9sm3GPalFcOlw1x3jMWOB7U="
}

/// Sunucunun güncel adresini bulur. Ücretsiz Cloudflare tünelinin adresi her yeniden başlatmada değişir;
/// sunucu yeni adresi imzalayıp duyurur, uygulama imzayı doğrulayıp kendiliğinden yeni adrese geçer.
final class ServerLocator {
    static let shared = ServerLocator()

    private let cacheKey = "server.cachedURL"
    private let overrideKey = "server.overrideURL"

    var manualOverride: String? {
        get { UserDefaults.standard.string(forKey: overrideKey) }
        set {
            let trimmed = newValue?.trimmingCharacters(in: .whitespacesAndNewlines)
            UserDefaults.standard.set((trimmed?.isEmpty ?? true) ? nil : trimmed, forKey: overrideKey)
        }
    }

    var cachedURL: URL? {
        if let o = manualOverride, let u = URL(string: o) { return u }
        guard let s = UserDefaults.standard.string(forKey: cacheKey) else { return nil }
        return URL(string: s)
    }

    func currentURL() async throws -> URL {
        if let u = cachedURL { return u }
        if let u = await refresh() { return u }
        throw APIError(status: 0, message: "Sunucuya ulaşılamadı. İnternet bağlantını kontrol et.")
    }

    /// ntfy.sh üzerindeki son geçerli imzalı duyuruyu okur.
    @discardableResult
    func refresh() async -> URL? {
        if let o = manualOverride, let u = URL(string: o) { return u }
        guard let url = URL(string: "https://ntfy.sh/\(AppConfig.discoveryTopic)/json?poll=1&since=all") else { return nil }
        do {
            var req = URLRequest(url: url)
            req.timeoutInterval = 15
            let (data, _) = try await URLSession.shared.data(for: req)
            guard let text = String(data: data, encoding: .utf8) else { return nil }
            var best: (url: String, t: Int64)?
            for line in text.split(separator: "\n") {
                guard let lineData = String(line).data(using: .utf8),
                      let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any],
                      (obj["event"] as? String) == "message",
                      let message = obj["message"] as? String,
                      let msgData = message.data(using: .utf8),
                      let ann = try? JSONDecoder().decode(Announcement.self, from: msgData),
                      verify(ann) else { continue }
                if best == nil || ann.t > best!.t { best = (ann.u, ann.t) }
            }
            if let b = best, let u = URL(string: b.url) {
                UserDefaults.standard.set(b.url, forKey: cacheKey)
                return u
            }
        } catch {
            return cachedURL
        }
        return cachedURL
    }

    private struct Announcement: Decodable {
        let u: String
        let t: Int64
        let s: String
    }

    private func verify(_ a: Announcement) -> Bool {
        guard a.u.hasPrefix("https://"),
              let keyData = Data(base64Encoded: AppConfig.discoveryPublicKey),
              let sig = Data(base64Encoded: a.s),
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: keyData) else { return false }
        return key.isValidSignature(sig, for: Data("\(a.u)|\(a.t)".utf8))
    }
}
