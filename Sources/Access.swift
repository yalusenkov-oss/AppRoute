import CryptoKit
import Foundation

/// Access keys signed by the author, checked without a server. The same rules are in windows/access.go.
enum Access {
    static func today(_ now: Date = Date()) -> Int { Int(now.timeIntervalSince1970) / 86400 }

    private static func decode(_ key: String) -> Data? {
        var text = (key.hasPrefix("AR-") ? String(key.dropFirst(3)) : key)
            .replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while text.count % 4 != 0 { text += "=" }
        return Data(base64Encoded: text)
    }

    static func id(_ key: String) -> String { (decode(key) ?? Data()).prefix(4).map { String(format: "%02x", $0) }.joined() }

    /// Returns nil for a valid key. `activated` has the day each key was first used here, by id.
    static func problem(_ key: String?, revoked: [String], activated: [String: Int], publicKey: String, now: Date = Date()) -> String? {
        let key = (key ?? "").filter { !$0.isWhitespace }   // messengers may break a long line
        if key.isEmpty { return "Нужен ключ доступа." }
        guard let data = decode(key), data.count == 72,
              signed(Data("AppRoute key\n".utf8) + data.prefix(8), data.suffix(64), by: publicKey)
        else { return "Ключ не подходит. Проверь, что он скопирован целиком." }
        if revoked.contains(id(key)) { return "Этот ключ отозван." }
        var last = data[4..<8].reduce(0) { $0 << 8 | Int($1) }
        if last == 0 { return nil }
        if last < 10000 {   // days from activation, otherwise the last day itself
            guard let start = activated[id(key)] else { return nil }
            last += start
        }
        return today(now) > last ? "Срок ключа закончился." : nil
    }

    /// Downloads a small file named after the key. GitHub counts the downloads, and that is how many people used the key.
    static func count(_ id: String, releases: URL) async -> Bool {
        let request = URLRequest(url: releases.appendingPathComponent("download/keys/\(id).txt"), cachePolicy: .reloadIgnoringLocalCacheData)
        guard let (_, response) = try? await URLSession.shared.data(for: request) else { return false }
        return (response as? HTTPURLResponse)?.statusCode == 200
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
