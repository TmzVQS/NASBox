import AppKit

/// A snapshot of the whole NAS. The server builds it from the system; a client receives it over the network.
struct NASStatus: Codable, Equatable {
    struct Disk: Codable, Equatable, Identifiable {
        var role: String?          // MEDIAS, DONNEES, SAUVEGARDE, or nil for another volume
        var title: String
        var detail: String
        var name: String
        var path: String
        var mounted: Bool
        var total: Int64
        var free: Int64
        var smart: SmartHealth?
        var isInternal: Bool
        var volume: String? = nil  // mount point holding a role: the role's own disk, or a disk it shares with others
        var id: String { role ?? path }
        /// The role is a folder on a disk, not a whole disk.
        var isFolder: Bool { volume.map { $0 != path } ?? false }
        var used: Int64 { max(0, total - free) }
        var usedFraction: Double { total > 0 ? Double(used) / Double(total) : 0 }
    }

    struct Share: Codable, Equatable, Identifiable {
        var name: String
        var path: String
        var guest: Bool
        var id: String { name }
    }

    var serverName: String
    var host: String
    var tailscaleHost: String?      // e.g. mac-mini.tail1234.ts.net, when Tailscale runs on the server
    var date: Date
    var disks: [Disk]
    var shares: [Share]
    var jellyfinUp: Bool
    var immichUp: Bool
    var dockerUp: Bool
    var backup: ScriptStatus?
    var health: ScriptStatus?
    var firewallOn: Bool
    var smbGuestOff: Bool
    var fileVaultOn: Bool
    var serverMode: Bool
    var paused: Bool
    var agentsInstalled: Bool
    var appVersion: String? = nil   // NASBox on the server: a client offers to update itself to it

    var roleDisks: [Disk] { disks.filter { $0.role != nil } }
    var mountedRoles: Int { roleDisks.filter(\.mounted).count }
    /// The backup lives on the same disk as the data it copies: it guards against deletions, not against a dead disk.
    var backupOnDataDisk: Bool {
        guard let b = disk("SAUVEGARDE")?.volume, let d = disk("DONNEES")?.volume else { return false }
        return b == d
    }
    func disk(_ role: String) -> Disk? { disks.first { $0.role == role } }
    var sharesReady: Bool {
        ["MEDIAS", "DONNEES"].allSatisfy { r in shares.contains { $0.path == disk(r)?.path } }
    }
    var secure: Bool { firewallOn && smbGuestOff && fileVaultOn && !shares.contains(where: \.guest) }
    var backupOK: Bool { backup.map { $0.ok && Date().timeIntervalSince($0.date) < 2 * 86_400 } ?? false }
    var disksHealthy: Bool { (health?.ok ?? true) && !disks.contains { $0.smart == .failed } }

    /// What still needs attention, most serious first. Empty when all is well.
    var issues: [String] {
        var list: [String] = []
        if !disksHealthy { list.append(health?.message ?? "Un disque signale une défaillance") }
        if mountedRoles < roleDisks.count { list.append("\(roleDisks.count - mountedRoles) disque(s) du NAS absent(s)") }
        if backup != nil && !backupOK { list.append("Sauvegarde : " + (backup?.message ?? "en retard")) }
        if backup == nil { list.append("Aucune sauvegarde pour l'instant") }
        if paused { list.append("Services en pause") }
        else {
            if !jellyfinUp { list.append("Jellyfin est arrêté") }
            if !immichUp { list.append("Immich est arrêté") }
        }
        if !secure { list.append("Sécurité à compléter") }
        if !serverMode { list.append("Le Mac peut se mettre en veille") }
        if !sharesReady { list.append("Partages réseau à créer") }
        return list
    }
}

/// Builds the status from this Mac (server side only).
enum StatusProbe {
    static func collect() async -> NASStatus {
        let config = NASConfig.load()
        let volumes = Disks.volumes()
        async let jellyfin = Jellyfin.isResponding()
        async let immich = Immich.isResponding()
        let local = await Task.detached { () -> NASStatus in
            // A role is a whole disk (/Volumes/NAS-Medias) or a folder on one (/Volumes/Save Disk MSI/Medias).
            func host(_ path: String) -> Volume? {
                volumes.filter { path == $0.url.path || path.hasPrefix($0.url.path + "/") }
                    .max { $0.url.path.count < $1.url.path.count }
            }
            var disks: [NASStatus.Disk] = config.roles.map { role in
                let mounted = NASConfig.isMounted(role.path)
                let v = mounted ? host(role.path) : nil
                let name = v.map { $0.url.path == role.path ? role.name : "\(role.name) · \($0.name)" } ?? role.name
                return NASStatus.Disk(role: role.key, title: role.title, detail: role.detail, name: name,
                                      path: role.path, mounted: mounted,
                                      total: v?.total ?? 0, free: v?.free ?? 0,
                                      smart: v.flatMap { Disks.physicalDisk(for: $0.url.path) }.map { Disks.smart($0) },
                                      isInternal: false, volume: v?.url.path)
            }
            let hosts = Set(disks.compactMap(\.volume))
            for v in volumes where !hosts.contains(v.url.path) && !config.roles.contains(where: { $0.path == v.url.path }) {
                disks.append(NASStatus.Disk(role: nil, title: v.name, detail: v.format, name: v.name, path: v.url.path,
                                            mounted: true, total: v.total, free: v.free,
                                            smart: v.isInternal ? nil : Disks.physicalDisk(for: v.url.path).map { Disks.smart($0) },
                                            isInternal: v.isInternal))
            }
            let etat = NASConfig.dir.appendingPathComponent("etat")
            return NASStatus(
                serverName: Host.current().localizedName ?? "Mac mini",
                host: Network.bonjourName(),
                tailscaleHost: Network.tailscaleName(),
                date: Date(),
                disks: disks,
                shares: Sharing.list().map { .init(name: $0.name, path: $0.path, guest: $0.guest) },
                jellyfinUp: false, immichUp: false,
                dockerUp: Docker.isRunning,
                backup: ScriptStatus.load("sauvegarde"),
                health: ScriptStatus.load("sante"),
                firewallOn: Security.firewallOn,
                smbGuestOff: Security.smbGuestOff,
                fileVaultOn: Security.fileVaultOn,
                serverMode: Power.isServerReady(Power.settings()),
                paused: FileManager.default.fileExists(atPath: etat.appendingPathComponent("services-en-pause").path),
                agentsInstalled: FileManager.default.fileExists(atPath: FileManager.default.homeDirectoryForCurrentUser
                    .appendingPathComponent("Library/LaunchAgents/com.tmzvqs.nas.sauvegarde.plist").path),
                appVersion: Updater.currentVersion)
        }.value
        var status = local
        status.jellyfinUp = await jellyfin
        status.immichUp = await immich
        return status
    }
}

/// Runs a RemoteAction on this Mac (server side), from the window or from a paired client.
enum ServerActions {
    static func perform(_ action: RemoteAction) async -> (ok: Bool, message: String) {
        let scripts = NASConfig.scripts.path
        func script(_ name: String, _ args: String...) async -> Shell.Result {
            await Task.detached { Shell.run("/bin/bash", ["\(scripts)/\(name)"] + args) }.value
        }
        switch action {
        case .backupNow:
            let r = Shell.run("/bin/launchctl", ["kickstart", "gui/\(getuid())/com.tmzvqs.nas.sauvegarde"])
            return (r.ok, r.ok ? "Sauvegarde lancée" : r.out)
        case .pauseServices:
            let r = await script("services.sh", "arreter")
            return (r.ok, r.ok ? "Services arrêtés : les disques peuvent être éjectés" : r.out)
        case .resumeServices:
            let r = await script("services.sh", "reprendre")
            return (r.ok, r.ok ? "Services relancés" : r.out)
        case .startJellyfin:
            await MainActor.run { Jellyfin.start() }
            return (true, "Jellyfin démarre")
        case .restartImmich:
            let r = await Task.detached {
                Shell.run("/bin/bash", ["-c", "cd ~/NAS/immich && ~/.orbstack/bin/docker compose restart"])
            }.value
            return (r.ok, r.ok ? "Immich redémarré" : r.out)
        case .checkHealth:
            let r = await script("sante.sh")
            return (r.ok, r.ok ? "Contrôle des disques terminé" : r.out)
        }
    }
}
