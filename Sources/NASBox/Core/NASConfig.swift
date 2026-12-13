import Foundation

/// The NAS lives in ~/NAS: nas.conf (which volume plays which role), scripts/, etat/ (JSON written by the scripts).
struct NASConfig {
    static let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("NAS")
    static var scripts: URL { dir.appendingPathComponent("scripts") }

    struct Role: Identifiable, Hashable {
        let key: String
        let title: String
        let detail: String
        let path: String
        var id: String { key }
        var name: String { (path as NSString).lastPathComponent }
    }

    var roles: [Role]

    static func load() -> NASConfig {
        let text = (try? String(contentsOf: dir.appendingPathComponent("nas.conf"), encoding: .utf8)) ?? ""
        return parse(text)
    }

    static func parse(_ text: String) -> NASConfig {
        var values: [String: String] = [:]
        for line in text.split(separator: "\n") {
            let parts = line.split(separator: "=", maxSplits: 1)
            guard parts.count == 2, !line.hasPrefix("#") else { continue }
            values[String(parts[0]).trimmingCharacters(in: .whitespaces)] =
                String(parts[1]).trimmingCharacters(in: CharacterSet(charactersIn: "\" "))
        }
        return NASConfig(roles: [
            Role(key: "MEDIAS", title: "Médias", detail: "Films, séries, musique",
                 path: values["MEDIAS"] ?? "/Volumes/NAS-Medias"),
            Role(key: "DONNEES", title: "Données", detail: "Photos (Immich), vidéos perso, documents — chiffré",
                 path: values["DONNEES"] ?? "/Volumes/NAS-Donnees"),
            Role(key: "SAUVEGARDE", title: "Sauvegarde", detail: "Copies de chaque nuit + Time Machine du MacBook Air — chiffré",
                 path: values["SAUVEGARDE"] ?? "/Volumes/NAS-Sauvegarde"),
        ])
    }

    func role(_ key: String) -> Role { roles.first { $0.key == key }! }

    /// True when `path` is a mounted volume, not a stray folder created in /Volumes.
    static func isMounted(_ path: String) -> Bool {
        var a = stat(), b = stat()
        return stat(path, &a) == 0 && stat("/Volumes", &b) == 0 && a.st_dev != b.st_dev
    }
}

/// A status file written by a script in ~/NAS/etat.
struct ScriptStatus: Codable, Equatable {
    let date: Date
    let ok: Bool
    let message: String

    static func load(_ name: String) -> ScriptStatus? {
        guard let data = try? Data(contentsOf: NASConfig.dir.appendingPathComponent("etat/\(name).json")) else { return nil }
        return decode(data)
    }

    static func decode(_ data: Data) -> ScriptStatus? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(ScriptStatus.self, from: data)
    }
}

enum Security {
    static var firewallOn: Bool {
        Shell.run("/usr/libexec/ApplicationFirewall/socketfilterfw", ["--getglobalstate"]).out.contains("enabled")
    }
    static var smbGuestOff: Bool {
        Shell.run("/usr/sbin/sysadminctl", ["-smbGuestAccess", "status"]).out.contains("disabled")
    }
    static var fileVaultOn: Bool {
        Shell.run("/usr/bin/fdesetup", ["status"]).out.contains("On")
    }
}

enum Immich {
    static let port = 2283
    static func isResponding() async -> Bool {
        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/api/server/ping")!)
        request.timeoutInterval = 2
        guard let (data, _) = try? await URLSession.shared.data(for: request) else { return false }
        return String(decoding: data, as: UTF8.self).contains("pong")
    }
}

enum Docker {
    static let orb = "/opt/homebrew/bin/orb"
    static var isInstalled: Bool { FileManager.default.fileExists(atPath: "/Applications/OrbStack.app") }
    static var isRunning: Bool { Shell.run(orb, ["status"]).out.contains("Running") }
}
