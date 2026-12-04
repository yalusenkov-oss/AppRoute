import CryptoKit
import Foundation

/// Access keys signed by the author, checked without a server. The same rules are in windows/access.go.
enum Access {
    /// Returns nil for a valid key.
    static func problem(_ key: String?, revoked: [String], publicKey: String, now: Date = Date()) -> String? {
        let key = (key ?? "").filter { !$0.isWhitespace }   // messengers may break a long line
        if key.isEmpty { return "Нужен ключ доступа." }
        var text = (key.hasPrefix("AR-") ? String(key.dropFirst(3)) : key)
            .replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while text.count % 4 != 0 { text += "=" }
        guard let data = Data(base64Encoded: text), data.count == 72,
              signed(Data("AppRoute key\n".utf8) + data.prefix(8), data.suffix(64), by: publicKey)
        else { return "Ключ не подходит. Проверь, что он скопирован целиком." }
        if revoked.contains(data.prefix(4).map { String(format: "%02x", $0) }.joined()) { return "Этот ключ отозван." }
        let day = data[4..<8].reduce(0) { $0 << 8 | Int($1) }
        return day != 0 && Int(now.timeIntervalSince1970) / 86400 > day ? "Срок ключа закончился." : nil
    }

    /// The signed list of revoked keys. There is none until a key is revoked.
    static func revoked(releases: URL, publicKey: String) async -> [String] {
        let url = releases.deletingLastPathComponent().appendingPathComponent("raw/HEAD/revoked.txt")
        guard let (data, _) = try? await URLSession.shared.data(for: URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)),
              let end = data.firstIndex(of: 10), let signature = Data(base64Encoded: data[..<end]) else { return [] }
        let body = Data(data[(end + 1)...]), label = "AppRoute revoked\n"
        guard signed(body, signature, by: publicKey), let text = String(data: body, encoding: .utf8), text.hasPrefix(label) else { return [] }
        return text.dropFirst(label.count).split(separator: "\n").map(String.init)
    }

    static func signed(_ message: Data, _ signature: Data, by publicKey: String) -> Bool {
        guard let raw = Data(base64Encoded: publicKey), let key = try? Curve25519.Signing.PublicKey(rawRepresentation: raw) else { return false }
        return key.isValidSignature(signature, for: message)
    }
}
