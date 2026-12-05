import AppKit
import ServiceManagement

struct VPN: Equatable { let name: String, bundleID: String, connected: Bool, busy: Bool }

@MainActor
final class Model: ObservableObject {
    @Published var settings = Settings()
    @Published var enabled = FileManager.default.fileExists(atPath: Core.flag.path)
    @Published var installed = Core.installed
    @Published var status = Core.status
    @Published var message = ""
    @Published var vpns: [VPN] = []
    @Published var busy = false
    @Published var showSettings = false  // view state: @State needs full Xcode with this SDK

    @Published var location = ""  // country and IP that websites see through the VPN
    @Published private(set) var ipShown = false
    @Published var update: Update?
    @Published var updateText = "Обновления проверяются раз в день."
    @Published var updating = false

    private let file = Core.dataDir.appendingPathComponent("settings.json")

    init() {
        // Opened from the disk image, or from Downloads, where macOS runs a read-only copy.
        if (try? Bundle.main.bundleURL.resourceValues(forKeys: [.volumeIsReadOnlyKey]))?.volumeIsReadOnly == true {
            Task {
                _ = ask("Сначала перетащи AppRoute в «Программы»", "Потом открой его оттуда.", nil)
                NSApp.terminate(nil)
            }
            return
        }
        if releases != nil, !FileManager.default.fileExists(atPath: file.path) {
            Task { _ = ask("AppRoute живёт в строке меню", "Нажми на призрака справа вверху экрана, чтобы всё настроить.", nil) }
        }
        if let d = try? Data(contentsOf: file), let s = try? JSONDecoder().decode(Settings.self, from: d) { settings = s }
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] n in
            let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated { self?.launched(app) }
        }
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        vpns = Self.listVPNs()
        blocked = !countries.isEmpty   // until the country is known
        save()
        Task {   // once a day, or every 10 minutes until the check works
            while releases != nil { await syncKey(); try? await Task.sleep(nanoseconds: await checkUpdate() ? 86_400_000_000_000 : 600_000_000_000) }
        }
    }

    private func attempt(_ work: () throws -> Void) {
        do { try work() } catch { message = error.localizedDescription }
    }

    private func save() {
        attempt {
            try Core.write(String(decoding: JSONEncoder().encode(settings), as: UTF8.self), to: file)
            try writeRules()
        }
    }

    // MARK: VPN on/off

    var vpnMissing: Bool { status == .on && !settings.apps.isEmpty && activeVPN == nil }

    var statusText: String {
        switch status {
        case .on:
            if wrongCountry { return country.isEmpty ? "Проверяю страну" : "Не та страна" }
            return vpnMissing ? "VPN отключён" : "Защита включена"
        case .off: return enabled ? "Включается…" : "Защита выключена"
        case .locked: return "Сеть закрыта"
        case .nofirewall: return "Блокировка не работает"
        }
    }

    var statusDetail: String {
        switch status {
        case .on:
            if wrongCountry {
                return country.isEmpty ? "Пока страна VPN неизвестна,\nприложения из списка без сети"
                    : "VPN подключён через страну «\(Self.countryName(country))». Приложения из списка остались без сети."
            }
            if vpnMissing { return "Приложения из списка\nостались без сети" }
            return "Без VPN приложения из списка\nостаются без сети"
        case .off:
            if !installed { return "Приложения из списка\nпока не защищены" }
            return enabled ? "Подожди пару секунд" : "Приложения из списка\nбез защиты не откроются"
        case .locked: return "Туннель запускается.\nПока без интернета весь мак."
        case .nofirewall: return "Файрвол macOS изменён другой программой. Выключи защиту."
        }
    }

    /// A listed app never runs unprotected: close it, bring the protection up, open it again.
    private func launched(_ app: NSRunningApplication?) {
        guard installed, Core.status == .off, let app, let url = app.bundleURL, isListed(app) else { return }
        app.forceTerminate()
        let name = app.localizedName ?? url.lastPathComponent
        Task {
            if !enabled { raiseFlag() }   // works without a key too: a listed app never runs unprotected
            if enabled { for _ in 0..<40 where Core.status != .on { try? await Task.sleep(nanoseconds: 500_000_000) } }
            if Core.status == .on {
                _ = try? await NSWorkspace.shared.openApplication(at: url, configuration: .init())
            } else {
                _ = ask("\(name) закрыт: защита не включилась", message.isEmpty ? "Открой AppRoute и проверь настройки." : message, nil)
            }
        }
    }

    private func isListed(_ app: NSRunningApplication) -> Bool {
        guard let path = app.bundleURL?.resolvingSymlinksInPath().path else { return false }
        return settings.apps.contains { $0.path == path }
    }

    /// With `action` nil this is a plain notice.
    private func ask(_ title: String, _ text: String, _ action: String?) -> Bool {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = title; alert.informativeText = text
        alert.addButton(withTitle: action ?? "Понятно")
        if action != nil { alert.addButton(withTitle: "Отмена") }
        return alert.runModal() == .alertFirstButtonReturn
    }

    func setEnabled(_ on: Bool) {
        guard on else { disable(); return }
        if let problem = accessProblem { message = problem; return }
        raiseFlag()
    }

    /// Writing the flag again also makes the service drop every open connection.
    private func raiseFlag() {
        attempt { try Core.write(settings.restDirect == true ? "direct" : "", to: Core.flag); enabled = true; message = "" }
    }

    private func close(_ running: [NSRunningApplication]) async -> Bool {
        running.forEach { $0.terminate() }
        for _ in 0..<20 where running.contains(where: { !$0.isTerminated }) { try? await Task.sleep(nanoseconds: 500_000_000) }
        guard let stuck = running.first(where: { !$0.isTerminated }) else { return true }
        message = "\(stuck.localizedName ?? "Приложение") не закрылось. Защита остаётся включённой."
        return false
    }

    /// Without protection the listed apps would use the normal IP, so they are closed first.
    private func disable() {
        let running = NSWorkspace.shared.runningApplications.filter(isListed)
        if !running.isEmpty {
            let names = running.compactMap(\.localizedName).joined(separator: ", ")
            guard ask("Выключить защиту?", "Без неё приложения вышли бы с обычным IP, поэтому они закроются: \(names).", "Закрыть и выключить")
            else { return }
        }
        busy = true
        Task {
            let closed = await close(running)
            busy = false
            guard closed else { return }
            try? FileManager.default.removeItem(at: Core.flag)
            enabled = false
        }
    }

    // MARK: VPNs on this Mac

    private var ticks = 0
    private var lastConnect = Date.distantPast
    private var downSince: Date?

    private func tick() {
        if status != Core.status { status = Core.status }
        ticks += 1
        guard ticks % 3 == 0 else { return }
        Task {
            let list = await Task.detached { Self.listVPNs() }.value
            if list != vpns {
                let changed = Set(list.map(\.bundleID)) != Set(vpns.map(\.bundleID))
                vpns = list
                if changed { attempt { try writeRules() } }
            }
            // Remember the VPN in use, so that the same one is reconnected. Right after a switch the old one may still show.
            if let active = activeVPN, active.name != settings.vpn, Date().timeIntervalSince(lastConnect) > 15 {
                settings.vpn = active.name
                save()
            }
            keepConnected()
            await checkLocation()
        }
    }

    /// Connects the chosen VPN while an app that depends on it is running.
    private func keepConnected() {
        if vpns.contains(where: { $0.connected || $0.busy }) { downSince = nil; return }
        // A VPN app disconnects for a moment to change the server. Connecting then would bring the old server back.
        let since = downSince ?? Date()
        downSince = since
        guard enabled, status == .on, let vpn = chosenVPN,
              Date().timeIntervalSince(since) > 10, Date().timeIntervalSince(lastConnect) > 15,
              NSWorkspace.shared.runningApplications.contains(where: isListed) else { return }
        lastConnect = Date()
        Task.detached { _ = Self.run("/usr/sbin/scutil", ["--nc", "start", vpn.name]) }
    }

    /// The last two numbers of the IP point at the exact server, so they stay hidden until clicked.
    var shownLocation: String {
        ipShown ? location : location.replacingOccurrences(of: #"\.\d+\.\d+$"#, with: ".•••.•••", options: .regularExpression)
    }

    private var hideIP: Task<Void, Never>?
    func toggleIP() {
        hideIP?.cancel()
        ipShown.toggle()
        guard ipShown else { return }
        hideIP = Task {
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            if !Task.isCancelled { ipShown = false }
        }
    }

    enum IPCheck { case idle, busy, failed }
    @Published private(set) var ipCheck = IPCheck.idle

    func recheckIP() {
        ipCheck = .busy
        Task {
            try? await Task.sleep(nanoseconds: 500_000_000)   // an instant answer would look like a dead button
            let found = await checkLocation(now: true)
            ipCheck = found || activeVPN == nil ? .idle : .failed
        }
    }

    private var locationVPN = ""
    private var nextLocation = Date.distantPast
    private var lastLocation = Date.distantPast
    private var ip = ""
    private var country = ""
    private var blocked = false

    /// Looks when the VPN changes and then again and again: its server can change without a reconnect.
    /// Whether the country and IP were found.
    @discardableResult private func checkLocation(now: Bool = false) async -> Bool {
        let name = activeVPN?.name ?? ""
        // The time of the last connection shows a quick reconnect, which may have changed the server.
        let connection = name.isEmpty ? "" : await Task.detached {
            name + (Self.run("/usr/sbin/scutil", ["--nc", "status", name]).split(separator: "\n")
                .first { $0.contains("LastStatusChangeTime") } ?? "")
        }.value
        guard name == activeVPN?.name ?? "" else { return false }
        if connection != locationVPN {
            locationVPN = connection; nextLocation = .distantPast; lastLocation = Date()
            setLocation("", "")
        }
        if !countries.isEmpty { nextLocation = min(nextLocation, Date().addingTimeInterval(10)) }
        guard !name.isEmpty, now || Date() > nextLocation else { return false }
        nextLocation = Date().addingTimeInterval(60)
        let found = await Task.detached { Self.findLocation() }.value
        guard connection == locationVPN else { return false }
        if found.ip.isEmpty { nextLocation = Date().addingTimeInterval(5) } else { lastLocation = Date() }
        // One failed answer proves nothing, but after half a minute the country counts as unknown.
        if !found.ip.isEmpty || Date().timeIntervalSince(lastLocation) > 30 { setLocation(found.ip, found.country) }
        if !found.ip.isEmpty, ipCheck == .failed { ipCheck = .idle }
        return !found.ip.isEmpty
    }

    private func setLocation(_ ip: String, _ country: String) {
        self.ip = ip; self.country = country
        let text = ip.isEmpty ? "" : [Self.countryName(country), ip].filter { !$0.isEmpty }.joined(separator: ", ")
        if location != text { location = text }
        limitCountry()
    }

    /// Asks through the VPN's own interface, so it can never show the normal IP by mistake.
    nonisolated private static func findLocation() -> (ip: String, country: String) {
        let text = run("/bin/sh", ["-c", """
            v=$(netstat -rn -f inet | awk '($1=="default" || $1=="0/1") && $4 ~ /^utun/ && $4 != "utun99" {print $4; exit}')
            [ -n "$v" ] && exec curl -4 -s -m 10 --interface "$v" https://www.cloudflare.com/cdn-cgi/trace
            """])
        func field(_ name: String) -> String {
            text.split(separator: "\n").first { $0.hasPrefix(name + "=") }.map { String($0.dropFirst(name.count + 1)) } ?? ""
        }
        return (field("ip"), field("loc"))
    }

    // MARK: Countries

    nonisolated static func countryName(_ code: String) -> String {
        code == "XX" ? "" : Locale(identifier: "ru_RU").localizedString(forRegionCode: code) ?? ""
    }
    static let allCountries = Locale.Region.isoRegions.filter { $0.subRegions.isEmpty && $0.identifier.count == 2 }
        .map(\.identifier).sorted { countryName($0).localizedCompare(countryName($1)) == .orderedAscending }

    var countries: [String] { settings.countries ?? [] }
    var countryNow: String { country }
    var canLimitCountries: Bool { Core.canLimitCountries }
    var serviceOutdated: Bool { installed && Core.outdated }

    /// Until the country is known, limited apps stay blocked.
    private var countryOK: Bool { countries.isEmpty || countries.contains(country) }
    var wrongCountry: Bool { status == .on && activeVPN != nil && !settings.apps.isEmpty && !countryOK }

    func setCountries(_ list: [String]) {
        settings.countries = list
        save()
        limitCountry()
    }

    private func limitCountry() {
        guard blocked == countryOK else { return }
        blocked = !countryOK
        attempt { try writeRules() }
        // Open connections went through the wrong country too. Without a VPN the service has already dropped them.
        if blocked, enabled, activeVPN != nil, canLimitCountries { raiseFlag() }
    }

    var activeVPN: VPN? { vpns.first(where: \.connected) }
    var chosenVPN: VPN? { vpns.first { $0.name == settings.vpn } ?? activeVPN ?? vpns.first }

    /// Only one such VPN can be connected at a time, so choosing one while another is up switches over.
    func chooseVPN(_ name: String) {
        settings.vpn = name
        save()
        lastConnect = Date()
        Task.detached { _ = Self.run("/usr/sbin/scutil", ["--nc", "start", name]) }
    }

    /// Lines look like: * (Connected)  <id> VPN (fi.catconnect.sota) "Sota Connect"  [VPN:fi.catconnect.sota]
    nonisolated static func listVPNs() -> [VPN] {
        run("/usr/sbin/scutil", ["--nc", "list"]).split(separator: "\n").compactMap { line in
            let quoted = line.split(separator: "\"")
            guard quoted.count >= 2, let tag = line.range(of: "[VPN:") else { return nil }
            return VPN(name: String(quoted[1]), bundleID: String(line[tag.upperBound...].prefix { $0 != "]" }),
                       connected: line.contains("(Connected)"), busy: line.contains("(Connecting)"))
        }
    }

    private func writeRules() throws {
        let bundles = vpns.compactMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0.bundleID)?.path }
        try Core.writeRules(settings, vpnBundles: bundles, blocked: blocked)
    }

    nonisolated static func run(_ tool: String, _ args: [String]) -> String {
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: tool); p.arguments = args
        p.standardOutput = pipe; p.standardError = pipe
        guard (try? p.run()) != nil else { return "" }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }

    // MARK: Access key

    /// Without a key nothing new can be protected, but existing protection never switches off by itself.
    var accessProblem: String? { Access.problem(settings.key, revoked: settings.revoked ?? [], activated: settings.activated ?? [:], publicKey: updateKey) }

    func pasteKey() {
        let key = (NSPasteboard.general.string(forType: .string) ?? "").filter { !$0.isWhitespace }
        if key.isEmpty { message = "Сначала скопируй ключ."; return }
        message = Access.problem(key, revoked: settings.revoked ?? [], activated: settings.activated ?? [:], publicKey: updateKey) ?? ""
        guard message.isEmpty else { return }
        settings.key = key
        // Entering a key again does not restart its term.
        settings.activated = [Access.id(key): Access.today()].merging(settings.activated ?? [:]) { $1 }
        save()
        Task { await syncKey() }
    }

    /// Counts a new key once and gets the list of revoked keys.
    private func syncKey() async {
        guard let releases else { return }
        if accessProblem == nil, let id = settings.key.map(Access.id), !(settings.counted ?? []).contains(id),
           await Access.count(id, releases: releases) {
            settings.counted = (settings.counted ?? []) + [id]
            save()
        }
        let list = await Access.revoked(releases: releases, publicKey: updateKey)
        if !list.isEmpty, list != settings.revoked { settings.revoked = list; save() }
    }

    // MARK: Updates

    /// Both come from build.sh. Without an address the app never looks for updates.
    private var releases: URL? { (Bundle.main.infoDictionary?["AppRouteReleases"] as? String).flatMap(URL.init(string:)) }
    private var updateKey: String { Bundle.main.infoDictionary?["AppRouteKey"] as? String ?? "" }
    var version: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0" }
    var canUpdate: Bool { releases != nil }

    @discardableResult func checkUpdate() async -> Bool {
        guard let releases else { return false }
        do {
            update = try await Update.find(base: releases, key: updateKey, current: version)
            updateText = update.map { "Вышла версия \($0.version)." } ?? "Установлена последняя версия."
            return true
        } catch {
            updateText = "Не получилось проверить обновления. Попробуй позже."
            return false
        }
    }

    /// The protection keeps working during the restart: it is a separate service.
    func installUpdate() {
        guard let update, !updating else { return }
        updating = true
        Task {
            do {
                let app = Bundle.main.bundleURL
                let unpacked = try await update.install(over: app)
                let restart = Process()
                restart.executableURL = URL(fileURLWithPath: "/bin/sh")
                // macOS would go on listing the unpacked copy as one more AppRoute.
                let forget = "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
                restart.arguments = ["-c", "while kill -0 \"$1\" 2>/dev/null; do sleep 0.2; done; \"$3\" -u \"$4\"; open \"$2\"",
                                     "sh", "\(getpid())", app.path, forget, unpacked]
                try restart.run()
                NSApp.terminate(nil)
            } catch {
                message = "Обновление не установилось: \(error.localizedDescription)"
            }
            updating = false
        }
    }

    // MARK: Service

    func install() {
        #if arch(arm64)
        let tunnel = "mihomo-arm64"
        #else
        let tunnel = "mihomo-x86_64"
        #endif
        guard let source = Bundle.main.path(forResource: tunnel, ofType: nil) else { message = Self.damaged; return }
        busy = true
        Task {
            let out = await runAsAdmin("install", [source, Core.dataDir.path])
            busy = false
            installed = Core.installed
            message = Core.outdated ? out : ""
        }
    }

    private static let damaged = "AppRoute повреждён. Скачай его заново."

    /// Runs a script from the app's resources. macOS asks for the password.
    private func runAsAdmin(_ script: String, _ args: [String]) async -> String {
        guard let path = Bundle.main.path(forResource: script, ofType: "sh") else { return Self.damaged }
        let words = ["/bin/bash", path] + args
        let command = words.indices.map { "quoted form of item \($0 + 1) of argv" }.joined(separator: " & \" \" & ")
        let lines = ["on run argv", "do shell script \(command) with administrator privileges", "end run"]
        return await Task.detached { Self.run("/usr/bin/osascript", lines.flatMap { ["-e", $0] } + words) }.value
    }

    func uninstall() {
        let running = NSWorkspace.shared.runningApplications.filter(isListed)
        let names = running.compactMap(\.localizedName).joined(separator: ", ")
        guard ask("Удалить AppRoute?", "Защита, список приложений и ключ доступа удалятся с этого Mac."
            + (names.isEmpty ? "" : " Без защиты приложения вышли бы с обычным IP, поэтому они закроются: \(names)."), "Удалить") else { return }
        busy = true
        Task {
            defer { busy = false }
            guard await close(running) else { return }
            if FileManager.default.fileExists(atPath: Core.daemonPlist) {
                let out = await runAsAdmin("uninstall", [])
                guard !FileManager.default.fileExists(atPath: Core.daemonPlist) else { message = "AppRoute не удалён. \(out)"; return }
            }
            try? await SMAppService.mainApp.unregister()
            try? FileManager.default.removeItem(at: Core.dataDir)
            try? FileManager.default.trashItem(at: Bundle.main.bundleURL, resultingItemURL: nil)
            NSApp.terminate(nil)
        }
    }

    // MARK: Apps

    func add(_ url: URL) {
        if let problem = accessProblem { message = problem; return }
        let path = url.resolvingSymlinksInPath().path
        guard !settings.apps.contains(where: { $0.path == path }) else { return }
        let name = url.deletingPathExtension().lastPathComponent
        settings.apps.append(AppRule(name: name, path: path))
        save()
        if enabled { raiseFlag() }   // its open connections are still direct
    }

    func remove(_ app: AppRule) {
        settings.apps.removeAll { $0 == app }
        save()
    }

    func pickFile() {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        if panel.runModal() == .OK { panel.urls.forEach(add) }
    }

    func setWebViews(_ on: Bool) {
        settings.webViews = on
        save()
        if enabled { raiseFlag() }
    }

    func setRestDirect(_ on: Bool) {
        settings.restDirect = on
        save()
        if enabled { raiseFlag() }
    }

    var loginItem: Bool { SMAppService.mainApp.status == .enabled }
    func setLoginItem(_ on: Bool) {
        attempt { on ? try SMAppService.mainApp.register() : try SMAppService.mainApp.unregister() }
        objectWillChange.send()
    }
}
