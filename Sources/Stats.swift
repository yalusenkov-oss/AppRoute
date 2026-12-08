import Foundation

/// Anonymous counts: AppRoute downloads a small file from the releases page, and GitHub counts the downloads.
/// `installed` once per installation, `active` at most once a day. Nothing about the person is sent.
enum Stats {
    static func count(_ name: String, releases: URL) async -> Bool {
        let request = URLRequest(url: releases.appendingPathComponent("download/stats/\(name).txt"), cachePolicy: .reloadIgnoringLocalCacheData)
        guard let (_, response) = try? await URLSession.shared.data(for: request) else { return false }
        return (response as? HTTPURLResponse)?.statusCode == 200
    }
}
