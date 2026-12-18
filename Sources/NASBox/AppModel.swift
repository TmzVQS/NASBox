import AppKit
import ServiceManagement

enum AppMode {
    case server, client

    /// The Mac mini has ~/NAS; any other Mac is a client. `--client` / `--server` force a mode (tests).
    static var current: AppMode {
        let args = CommandLine.arguments
        if args.contains("--client") { return .client }
        if args.contains("--server") { return .server }
        return FileManager.default.fileExists(atPath: NASConfig.dir.appendingPathComponent("nas.conf").path) ? .server : .client
    }
}

@MainActor
final class AppModel: ObservableObject {
    let mode = AppMode.current
    @Published var status: NASStatus?
    @Published var connectionError: String?
    @Published var toast: String?
    @Published var running: Set<RemoteAction> = []
    @Published var jellyfin: JellyfinSession? {
        didSet { Secrets.set(jellyfin.flatMap { try? JSONEncoder().encode($0) }, for: "jellyfin-session") }
    }

    let server: RemoteServer?
    let client: RemoteClient?
    let transfers: Transfers
    /// Fraction of the update downloaded from the Mac mini, while it downloads.
    @Published var updating: Double?
    private var timer: Timer?

    init() {
        if mode == .server {
            server = RemoteServer()
            client = nil
        } else {
            server = nil
            client = RemoteClient()
        }
        transfers = Transfers(client: client)
        if let data = Secrets.data("jellyfin-session") {
            jellyfin = try? JSONDecoder().decode(JellyfinSession.self, from: data)
        }
        server?.onAction = { [weak self] action, device in
            self?.toast = "\(device) : \(action.title)"
            Task { await self?.refresh() }
        }
        if Demo.on {
            status = Demo.status()
            return
        }
        server?.start()
        client?.browse()
        // Test hooks: NASBOX_OPEN_PAIRING=1 prints a pairing code; `--pair-code CODE` pairs with the first NAS found.
        if ProcessInfo.processInfo.environment["NASBOX_OPEN_PAIRING"] == "1", let server {
            server.openPairing()
            print("PAIRING", server.pairingCode ?? "")
            fflush(stdout)
        }
        let args = CommandLine.arguments
        if let client, let i = args.firstIndex(of: "--pair-code"), i + 1 < args.count {
            let code = args[i + 1]
            Task {
                for _ in 0..<40 where client.found.isEmpty { try? await Task.sleep(for: .milliseconds(250)) }
                do {
                    try await client.pair(endpoint: client.found.first?.endpoint, host: nil, code: code)
                    await self.refresh()
                } catch {
                    print("PAIR-ERROR", error)
                    fflush(stdout)
                    self.toast = error.localizedDescription
                }
            }
        }
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Disks.forgetCache()
                Task { @MainActor in await self?.refresh() }
            }
        }
        timer = Timer.scheduledTimer(withTimeInterval: mode == .server ? 30 : 15, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.refresh() }
        }
        Task { await refresh() }
    }

    // MARK: Where things are

    var isPaired: Bool { mode == .server || client?.paired != nil || Demo.on }
    var host: String {
        if Demo.on { return "mac-mini.local" }
        return mode == .server ? Network.bonjourName() : (client?.activeHost ?? client?.paired?.host ?? "")
    }
    var serverName: String { status?.serverName ?? client?.paired?.name ?? (Host.current().localizedName ?? "NAS") }

    var jellyfinURL: URL {
        if let override = UserDefaults.standard.string(forKey: "jellyfin.baseURL"), let u = URL(string: override) { return u }
        return URL(string: "http://\(mode == .server ? "127.0.0.1" : host):\(Jellyfin.port)")!
    }
    var jellyfinPublicURL: URL { URL(string: "http://\(host):\(Jellyfin.port)")! }
    var immichURL: URL { URL(string: "http://\(mode == .server ? "localhost" : host):\(Immich.port)")! }
    var immichPublicURL: URL { URL(string: "http://\(host):\(Immich.port)")! }
    func shareURL(_ name: String) -> URL { URL(string: "smb://\(host)/\(name)")! }

    var health: Health {
        guard let s = status else { return .unknown }
        if !s.disksHealthy { return .critical }
        if s.mountedRoles == 0 && s.backup == nil { return .waiting }
        return s.issues.isEmpty ? .good : .warning
    }

    enum Health { case good, warning, critical, waiting, unknown }

    // MARK: Refresh and actions

    func refresh() async {
        if Demo.on { status = Demo.status(); return }
        switch mode {
        case .server:
            status = await StatusProbe.collect()
        case .client:
            guard let client, client.paired != nil else { return }
            do {
                status = try await client.status()
                connectionError = nil
            } catch {
                connectionError = error.localizedDescription
            }
        }
    }

    func perform(_ action: RemoteAction) {
        running.insert(action)
        Task {
            defer { running.remove(action) }
            do {
                let result = mode == .server ? await ServerActions.perform(action) : try await client!.perform(action)
                toast = result.ok ? result.message : "Échec : \(result.message)"
            } catch {
                toast = error.localizedDescription
            }
            try? await Task.sleep(for: .seconds(1))
            await refresh()
        }
    }

    // MARK: Update from the Mac mini

    /// The Mac mini runs a newer NASBox than this client.
    var updateAvailable: String? {
        guard mode == .client, let v = status?.appVersion, Updater.isNewer(v, than: Updater.currentVersion) else { return nil }
        return v
    }

    func installUpdate() {
        guard let client, updating == nil else { return }
        updating = 0
        Task {
            let zip = FileManager.default.temporaryDirectory.appendingPathComponent("NASBox-update-\(UUID().uuidString).zip")
            defer { try? FileManager.default.removeItem(at: zip) }
            do {
                _ = try await client.fetchAppUpdate(to: zip) { done, total in
                    Task { @MainActor in self.updating = total > 0 ? Double(done) / Double(total) : 0 }
                }
                try Updater.install(zip: zip)
            } catch {
                updating = nil
                toast = error.localizedDescription
            }
        }
    }

    // MARK: Server-only helpers (need this Mac's own session)

    func runInTerminal(_ name: String) {
        let url = NASConfig.dir.appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: url.path) else { toast = "\(url.path) introuvable"; return }
        NSWorkspace.shared.open(url)
    }

    func applyServerMode() {
        let r = Power.applyServerMode()
        if r.ok { toast = "Le Mac ne se mettra plus en veille." } else if !r.out.contains("-128") { toast = "Échec : \(r.out)" }
        Task { await refresh() }
    }

    func installAgents() {
        let r = Shell.run("/bin/bash", [NASConfig.scripts.appendingPathComponent("installer.sh").path])
        toast = r.ok ? "Tâches automatiques installées." : "Échec : \(r.out)"
        Task { await refresh() }
    }

    func jellyfinTheme(install: Bool) {
        toast = "Jellyfin redémarre…"
        Task {
            let script = NASConfig.scripts.appendingPathComponent("theme-jellyfin.sh").path
            let r = await Task.detached { Shell.run("/bin/bash", install ? [script] : [script, "retirer"]) }.value
            toast = r.ok ? (install ? "Thème NASBox appliqué : rechargez la page Jellyfin." : "Apparence d'origine rétablie.") : "Échec : \(r.out)"
            try? await Task.sleep(for: .seconds(6))
            await refresh()
        }
    }

    var appAtLogin: Bool { SMAppService.mainApp.status == .enabled }

    func setAppAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            toast = "Ouverture au démarrage impossible : \(error.localizedDescription)"
        }
        objectWillChange.send()
    }

    /// Opens a share: the folder itself on the server, a Finder connection on a client.
    func open(share: NASStatus.Share) {
        if mode == .server { NSWorkspace.shared.open(URL(fileURLWithPath: share.path)) }
        else { NSWorkspace.shared.open(shareURL(share.name)) }
    }
}
