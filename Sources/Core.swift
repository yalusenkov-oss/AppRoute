import Foundation

struct AppRule: Codable, Identifiable, Equatable {
    var name: String
    var path: String
    var id: String { path }
}

struct Settings: Codable {
    var apps: [AppRule] = []
    var webViews = true    // also route web pages embedded in apps
    // Optional, so that settings saved by earlier versions still load.
    var vpn: String?       // which VPN to connect when none is
    var key: String?       // access key
    var revoked: [String]?
    var activated: [String: Int]?  // the day each key was first used here, by id
    var counted: [String]?         // keys already counted, by id
    var countries: [String]?  // where the VPN may come out, nil or empty for anywhere
    var restDirect: Bool?  // unlisted apps skip the VPN
}

/// Files shared with the system service (see Resources/install.sh).
enum Core {
    static let dataDir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("AppRoute")
    static let serviceDir = "/Library/Application Support/AppRoute"
    static let daemonPlist = "/Library/LaunchDaemons/local.approute.daemon.plist"
    static let flag = dataDir.appendingPathComponent("enabled")

    enum Status: String { case off, locked, on, nofirewall }
    static var status: Status { Status(rawValue: serviceFile("status")) ?? .off }
    private static var serviceVersion: Int { Int(serviceFile("version")) ?? 0 }
    static var installed: Bool { serviceVersion >= 2 && FileManager.default.fileExists(atPath: daemonPlist) }
    /// Version 2 still protects, but cannot close the network because of the country.
    static var canLimitCountries: Bool { serviceVersion >= 3 }
    /// Versions before 4 use the same address as some VPNs, and then listed apps could get out past the VPN.
    static var outdated: Bool { serviceVersion < 4 }

    private static func serviceFile(_ name: String) -> String {
        let text = try? String(contentsOfFile: "\(serviceDir)/\(name)", encoding: .utf8)
        return text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    static func write(_ text: String, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try Data(text.utf8).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    /// The service reloads these files itself. They must never be empty, or it keeps the old rules.
    /// `vpnBundles` are the VPN apps: their own tunnel must not be routed into itself.
    static func writeRules(_ settings: Settings, vpnBundles: [String], blocked: Bool) throws {
        var listed = settings.apps.map { pattern(for: $0.path) }
        // macOS loads web pages and background downloads for every app in shared processes, so they cannot
        // be told apart by app.
        if !listed.isEmpty, settings.webViews || settings.apps.contains(where: { $0.path.hasSuffix("/Safari.app") }) {
            listed += ["/com\\.apple\\.WebKit\\.Networking$", "/nsurlsessiond$"]
        }
        if listed.isEmpty { listed = ["^/nonexistent$"] }
        try writeRule("block", blocked ? listed : ["^/nonexistent$"])
        try writeRule("vpn", listed)
        try writeRule("bypass", vpnBundles.map { pattern(for: $0) + "Contents/PlugIns/" } + ["^/Library/SystemExtensions/"])
    }

    private static func writeRule(_ name: String, _ patterns: [String]) throws {
        try write(patterns.map { "PROCESS-PATH-REGEX,\($0)\n" }.joined(), to: dataDir.appendingPathComponent("rules/\(name).txt"))
    }

    static func pattern(for path: String) -> String {
        // A comma would split the rule, so match it as any character.
        let escaped = NSRegularExpression.escapedPattern(for: path)
            .replacingOccurrences(of: "\\/", with: "/").replacingOccurrences(of: ",", with: ".")
        return path.hasSuffix(".app") ? "^\(escaped)/" : "^\(escaped)$"
    }
}
