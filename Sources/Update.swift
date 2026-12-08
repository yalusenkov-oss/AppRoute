import CryptoKit
import Foundation

/// A new version. Every release carries a list of its files signed with a key that only the author has,
/// so a file changed by anyone else is never installed. The same list serves windows/update.go.
struct Update: Equatable {
    let version: String, notes: String
    fileprivate let url: URL, sha256: String

    struct Failure: LocalizedError { let errorDescription: String? }

    private struct List: Decodable {
        struct File: Decodable { let file: String, sha256: String }
        let version: String, notes: String, mac: File
    }

    /// Returns nil when `current` is the latest version. `base` is the releases page.
    static func find(base: URL, key: String, current: String) async throws -> Update? {
        let request = URLRequest(url: base.appendingPathComponent("latest/download/update.json"),
                                 cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        let (data, response) = try await URLSession.shared.data(for: request)
        try check(response)
        // The signature is on the first line, then the signed JSON.
        guard let end = data.firstIndex(of: 10), let signature = Data(base64Encoded: data[..<end]),
              Signature.valid(Data(data[(end + 1)...]), signature, by: key)
        else { throw Failure(errorDescription: "неверная подпись") }
        let list = try JSONDecoder().decode(List.self, from: Data(data[(end + 1)...]))
        guard newer(list.version, than: current) else { return nil }
        return Update(version: list.version, notes: list.notes,
                      url: base.appendingPathComponent("download/v\(list.version)/\(list.mac.file)"), sha256: list.mac.sha256)
    }

    static func newer(_ a: String, than b: String) -> Bool {
        var x = a.split(separator: ".").map { Int($0) ?? 0 }, y = b.split(separator: ".").map { Int($0) ?? 0 }
        while x.count < y.count { x.append(0) }
        while y.count < x.count { y.append(0) }
        return y.lexicographicallyPrecedes(x)
    }

    private static func check(_ response: URLResponse) throws {
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        if code != 200 { throw Failure(errorDescription: "сервер ответил \(code)") }
    }

    /// Downloads the new version and puts it in place of `app`. Returns the full path where it was unpacked.
    func install(over app: URL) async throws -> String {
        let files = FileManager.default
        if app.path.contains("/AppTranslocation/") {
            throw Failure(errorDescription: "перенеси AppRoute в папку «Программы» и открой снова")
        }
        let (data, response) = try await URLSession.shared.data(from: url)
        try Self.check(response)
        guard SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == sha256 else {
            throw Failure(errorDescription: "файл повреждён или подменён")
        }
        let folder = try files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: app, create: true)
        defer { try? files.removeItem(at: folder) }
        let zip = folder.appendingPathComponent("update.zip"), new = folder.appendingPathComponent("AppRoute.app")
        try data.write(to: zip)
        let unzip = Process()
        unzip.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        unzip.arguments = ["-x", "-k", zip.path, folder.path]
        try unzip.run()
        unzip.waitUntilExit()
        guard unzip.terminationStatus == 0, files.isExecutableFile(atPath: new.path + "/Contents/MacOS/AppRoute") else {
            throw Failure(errorDescription: "архив не распаковался")
        }
        let path = try new.resourceValues(forKeys: [.canonicalPathKey]).canonicalPath ?? new.path
        _ = try files.replaceItemAt(app, withItemAt: new)
        return path
    }
}
