import Foundation

/// `--demo`: made-up data and no network, for screenshots that show nobody's real files or machines.
enum Demo {
    static let on = CommandLine.arguments.contains("--demo")

    static func status() -> NASStatus {
        let tb: Int64 = 1_000_000_000_000
        func disk(_ key: String, _ title: String, _ detail: String, _ name: String, total: Int64, free: Int64) -> NASStatus.Disk {
            .init(role: key, title: title, detail: detail, name: name, path: "/Volumes/\(name)", mounted: true,
                  total: total, free: free, smart: .passed, isInternal: false, volume: "/Volumes/\(name)")
        }
        return NASStatus(
            serverName: "Mac mini", host: "mac-mini.local", tailscaleHost: "mac-mini.tail0000.ts.net", date: Date(),
            disks: [
                disk("MEDIAS", "Médias", "Films, séries, musique", "NAS-Medias", total: 4 * tb, free: 2_310_000_000_000),
                disk("DONNEES", "Données", "Photos (Immich), vidéos perso, documents — chiffré", "NAS-Donnees", total: 2 * tb, free: 1_420_000_000_000),
                disk("SAUVEGARDE", "Sauvegarde", "Copies de chaque nuit + Time Machine du MacBook Air — chiffré", "NAS-Sauvegarde", total: 4 * tb, free: 2_870_000_000_000),
                .init(role: nil, title: "Disque interne", detail: "APFS", name: "Macintosh HD", path: "/", mounted: true,
                      total: 512_000_000_000, free: 301_000_000_000, smart: nil, isInternal: true),
            ],
            shares: [
                .init(name: "Medias", path: "/Volumes/NAS-Medias", guest: false),
                .init(name: "Donnees", path: "/Volumes/NAS-Donnees", guest: false),
                .init(name: "TimeMachine", path: "/Volumes/NAS-Sauvegarde/TimeMachine", guest: false),
            ],
            jellyfinUp: true, immichUp: true, dockerUp: true,
            backup: ScriptStatus(date: Date().addingTimeInterval(-6 * 3600), ok: true, message: "14 copies, 72% libre sur NAS-Sauvegarde"),
            health: ScriptStatus(date: Date().addingTimeInterval(-2 * 3600), ok: true, message: "Disques en bonne santé"),
            firewallOn: true, smbGuestOff: true, fileVaultOn: true, serverMode: true, paused: false, agentsInstalled: true,
            appVersion: Updater.currentVersion)
    }

    static func entries(_ path: String) -> [RemoteEntry] {
        let day: TimeInterval = 86_400
        func dir(_ n: String, _ d: Double) -> RemoteEntry { .init(name: n, isDirectory: true, size: 0, modified: Date().addingTimeInterval(-d * day)) }
        func file(_ n: String, _ mb: Int64, _ d: Double) -> RemoteEntry {
            .init(name: n, isDirectory: false, size: mb * 1_000_000, modified: Date().addingTimeInterval(-d * day))
        }
        switch path {
        case "MEDIAS": return [dir("Films", 1), dir("Musique", 12), dir("Séries", 3), dir("Téléchargements", 0.2)]
        case "MEDIAS/Films":
            return [dir("Courts métrages", 40), file("Exemple 1 (2019).mkv", 4_210, 2), file("Exemple 2 (2021).mkv", 2_870, 5),
                    file("Exemple 3 (2023).mp4", 1_950, 9), file("Exemple 4 (2024).mkv", 6_340, 21)]
        case "DONNEES": return [dir("Documents", 2), dir("Photos", 0.5), dir("Vidéos perso", 30)]
        default: return []
        }
    }
}
