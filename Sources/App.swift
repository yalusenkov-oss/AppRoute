import SwiftUI

@main
struct AppRouteApp: App {
    @StateObject private var model = Model()
    var body: some Scene {
        MenuBarExtra {
            Panel().environmentObject(model)
        } label: {
            Image(nsImage: Ghost.menuBarImage(model.mood)).accessibilityLabel("AppRoute: \(model.statusText)")
        }
        .menuBarExtraStyle(.window)
    }
}

extension Model {
    var mood: Ghost.Mood {
        switch status {
        case .on: return vpnMissing || wrongCountry ? .scared : .awake
        case .off: return .asleep
        case .locked, .nofirewall: return .scared
        }
    }
}

struct Panel: View {
    @EnvironmentObject var model: Model

    var body: some View {
        VStack(spacing: 14) {
            if model.showSettings { SettingsPage() } else { HomePage() }
        }
        .padding(16)
        .frame(width: 340)
        .fixedSize(horizontal: false, vertical: true)   // the window must fit the text, not squeeze it
        .foregroundStyle(Color.ink)
        .background(LinearGradient(colors: [.white.opacity(0.72), .white.opacity(0.5)], startPoint: .top, endPoint: .bottom))
        .background(LightWindow())
        .environment(\.colorScheme, .light)
        .tint(.haze)
    }
}

/// The window keeps its light glass when the Mac is in dark mode.
struct LightWindow: NSViewRepresentable {
    final class Probe: NSView {
        override func viewDidMoveToWindow() { window?.appearance = NSAppearance(named: .aqua) }
    }
    func makeNSView(context: Context) -> NSView { Probe() }
    func updateNSView(_ view: NSView, context: Context) {}
}

struct Card<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 10) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(.white.opacity(0.55), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(0.9)))
    }
}

struct CloudButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Label(configuration: configuration) }
    struct Label: View {
        let configuration: ButtonStyleConfiguration
        @Environment(\.isEnabled) private var isEnabled
        var body: some View {
            configuration.label
                .font(.system(.body, design: .rounded).weight(.semibold))
                .padding(.horizontal, 20).padding(.vertical, 8)
                .background(.white.opacity(configuration.isPressed ? 0.6 : 0.95), in: Capsule())
                .shadow(color: Color.haze.opacity(0.3), radius: 6, y: 2)
                .opacity(isEnabled ? 1 : 0.5)
        }
    }
}

// MARK: Home

struct HomePage: View {
    @EnvironmentObject var model: Model

    var body: some View {
        GhostView(mood: model.mood)
        VStack(spacing: 3) {
            Text(model.statusText).font(.system(.title2, design: .rounded).weight(.semibold))
                .foregroundStyle(model.mood == .scared ? Color.alarm : Color.ink)
            Text(model.statusDetail).font(.callout).foregroundStyle(Color.ink.opacity(0.75))
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        }
        action
        if !model.message.isEmpty {
            Text(model.message).font(.callout).foregroundStyle(Color.alarm)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        }
        if let problem = model.accessProblem {
            Card {
                Text(problem).fontWeight(.medium)
                Text("Скопируй ключ, который тебе выдали, и нажми кнопку.").font(.callout).foregroundStyle(Color.ink.opacity(0.85))
                    .fixedSize(horizontal: false, vertical: true)
                Button("Вставить ключ", action: model.pasteKey).buttonStyle(.borderless)
            }
        }
        if model.serviceOutdated {
            Card {
                Text("Обнови службу защиты").fontWeight(.medium)
                Text("С некоторыми VPN старая служба может пропустить приложения в сеть мимо VPN. macOS спросит пароль, интернет прервётся на несколько секунд.")
                    .font(.callout).foregroundStyle(Color.ink.opacity(0.85)).fixedSize(horizontal: false, vertical: true)
                Button("Обновить службу", action: model.install).buttonStyle(.borderless).disabled(model.busy)
            }
        }
        if let update = model.update { Card { updateRow(update) } }
        if !model.vpns.isEmpty { Card { vpnPicker } }
        Card { apps }
        HStack {
            Button { model.showSettings = true } label: { Label("Настройки", systemImage: "gearshape") }
            Spacer()
            if model.busy { ProgressView().controlSize(.small) }
            Button("Выйти") { NSApp.terminate(nil) }
        }
        .buttonStyle(.borderless).foregroundStyle(Color.ink.opacity(0.75))
    }

    /// One next step at a time: install the service, then switch protection.
    @ViewBuilder private var action: some View {
        if !model.installed {
            VStack(spacing: 6) {
                Button(FileManager.default.fileExists(atPath: Core.daemonPlist) ? "Обновить службу" : "Установить службу", action: model.install).buttonStyle(CloudButton()).disabled(model.busy)
                Text("macOS один раз спросит пароль").font(.caption).foregroundStyle(Color.ink.opacity(0.75))
            }
        } else {
            Button(model.enabled ? "Выключить" : "Включить защиту") { model.setEnabled(!model.enabled) }
                .buttonStyle(CloudButton()).disabled(model.busy)
        }
    }

    @ViewBuilder private func updateRow(_ update: Update) -> some View {
        HStack {
            Text("Вышла версия \(update.version)").fontWeight(.medium)
            Spacer()
            Button(model.updating ? "Скачиваю…" : "Обновить", action: model.installUpdate).buttonStyle(.borderless).disabled(model.updating)
        }
        if !update.notes.isEmpty {
            Text(update.notes).font(.callout).foregroundStyle(Color.ink.opacity(0.85)).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var vpnPicker: some View {
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text("VPN").fontWeight(.medium)
                Text(model.activeVPN == nil ? "Не подключён" : "Подключён").font(.caption).foregroundStyle(Color.ink.opacity(0.75))
                if model.activeVPN != nil {
                    if model.location.isEmpty {
                        Text("Определяю страну и IP…").font(.caption).foregroundStyle(Color.ink.opacity(0.75))
                    } else {
                        Button(action: model.toggleIP) {
                            Text(model.shownLocation).font(.caption).foregroundStyle(Color.ink.opacity(0.75)).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).help(model.ipShown ? "Скрыть IP" : "Показать IP полностью")
                        .accessibilityHint(model.ipShown ? "Скрыть IP" : "Показать IP полностью")
                    }
                    Button(action: model.recheckIP) {
                        Text(model.ipCheck == .busy ? "Проверяю…" : model.ipCheck == .failed ? "Не удалось, проверить ещё раз" : "Проверить IP")
                            .font(.caption).foregroundStyle(Color.haze).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).disabled(model.ipCheck == .busy)
                }
            }
            Spacer()
            Menu {
                ForEach(model.vpns, id: \.bundleID) { vpn in
                    Button(vpn.connected ? "\(vpn.name) (подключён)" : "Подключить \(vpn.name)") { model.chooseVPN(vpn.name) }
                        .disabled(vpn.connected)
                }
            } label: { Text((model.activeVPN ?? model.chosenVPN)?.name ?? "") }
            .menuStyle(.borderlessButton).fixedSize()
            .accessibilityLabel("Выбрать VPN")
        }
    }

    @ViewBuilder private var apps: some View {
        if model.settings.apps.isEmpty {
            Text("Добавь приложения, которые должны выходить в сеть только через VPN.")
                .font(.callout).foregroundStyle(Color.ink.opacity(0.75)).fixedSize(horizontal: false, vertical: true)
        }
        ForEach(model.settings.apps) { AppRow(app: $0) }
        Menu {
            ForEach(running, id: \.self) { url in
                Button(url.deletingPathExtension().lastPathComponent) { model.add(url) }
            }
            Divider()
            Button("Выбрать файл…", action: model.pickFile)
        } label: {
            Label("Добавить приложение", systemImage: "plus")
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().padding(.leading, -4)
    }

    private var running: [URL] {
        let taken = Set(model.settings.apps.map(\.path))
        return NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap(\.bundleURL)
            .filter { !taken.contains($0.resolvingSymlinksInPath().path) }
            .sorted { $0.lastPathComponent.localizedCaseInsensitiveCompare($1.lastPathComponent) == .orderedAscending }
    }
}

struct AppRow: View {
    @EnvironmentObject var model: Model
    let app: AppRule

    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: app.path)).resizable().frame(width: 26, height: 26)
            Text(app.name).fontWeight(.medium)
            Spacer(minLength: 0)
            Button { model.remove(app) } label: { Image(systemName: "xmark").font(.caption) }
                .buttonStyle(.borderless).help("Убрать \(app.name)").accessibilityLabel("Убрать \(app.name)")
        }
    }
}

// MARK: Settings

struct SettingsPage: View {
    @EnvironmentObject var model: Model

    var body: some View {
        HStack {
            Button { model.showSettings = false } label: { Label("Назад", systemImage: "chevron.left") }
                .buttonStyle(.borderless)
            Spacer()
            GhostView(mood: model.mood, size: 30)
        }
        Card {
            SettingRow(title: "Веб-страницы в приложениях",
                       detail: "Сайты, открытые внутри приложений, тоже идут только через VPN. Safari вместе с ними.",
                       isOn: Binding(get: { model.settings.webViews }, set: model.setWebViews))
            Divider()
            SettingRow(title: "Остальные мимо VPN",
                       detail: "Через VPN идут только приложения из списка, остальные выходят с обычным IP.",
                       isOn: Binding(get: { model.settings.restDirect == true }, set: model.setRestDirect))
            Divider()
            SettingRow(title: "Запуск вместе с маком",
                       detail: "AppRoute откроется сам, когда ты войдёшь в систему.",
                       isOn: Binding(get: { model.loginItem }, set: model.setLoginItem))
            Divider()
            countries
            if model.canUpdate {
                Divider()
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Версия \(model.version)").fontWeight(.semibold)
                        Text(model.updateText).font(.callout).foregroundStyle(Color.ink.opacity(0.85))
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Button("Проверить") { Task { await model.checkUpdate() } }.buttonStyle(.borderless)
                }
            }
            Divider()
            Button("Удалить AppRoute…", action: model.uninstall).buttonStyle(.borderless).disabled(model.busy)
        }
    }
}

extension SettingsPage {
    private var countries: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Разрешённые страны").fontWeight(.semibold)
                Text(detail).font(.callout).foregroundStyle(Color.ink.opacity(0.85))
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            if model.canLimitCountries {
                Menu("Выбрать") {
                    Button("Любая страна") { model.setCountries([]) }
                    if !model.countryNow.isEmpty { choice(model.countryNow) }
                    Divider()
                    ForEach(Model.allCountries, id: \.self, content: choice)
                }
                .menuStyle(.borderlessButton).fixedSize()
            } else {
                Button("Обновить службу", action: model.install).buttonStyle(.borderless).disabled(model.busy)
            }
        }
    }

    private var detail: String {
        if !model.canLimitCountries { return "Сначала обнови службу защиты: macOS спросит пароль, интернет прервётся на несколько секунд." }
        if model.countries.isEmpty { return "Подходит любая страна VPN." }
        return model.countries.map(Model.countryName).joined(separator: ", ") + ". В другой стране приложения из списка останутся без сети."
    }

    private func choice(_ code: String) -> some View {
        Toggle(Model.countryName(code), isOn: Binding(
            get: { model.countries.contains(code) },
            set: { on in model.setCountries(on ? model.countries + [code] : model.countries.filter { $0 != code }) }))
    }
}

struct SettingRow: View {
    let title: String, detail: String
    @Binding var isOn: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).fontWeight(.semibold)
                Text(detail).font(.callout).foregroundStyle(Color.ink.opacity(0.85))
            }
            .fixedSize(horizontal: false, vertical: true)   // wrap, never shorten with "…"
            .frame(maxWidth: .infinity, alignment: .leading)
            Toggle(title, isOn: $isOn).toggleStyle(.switch).labelsHidden().controlSize(.small)
        }
    }
}
