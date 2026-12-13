import Foundation

struct SharePoint: Identifiable, Equatable {
    let name: String
    let path: String
    let guest: Bool
    let readOnly: Bool
    let shared: Bool
    var id: String { name }
}

/// SMB share points, through /usr/sbin/sharing.
enum Sharing {
    static func list() -> [SharePoint] {
        parse(Shell.run("/usr/sbin/sharing", ["-l", "-f", "json"]).out)
    }

    static func parse(_ json: String) -> [SharePoint] {
        guard let obj = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: [String: Any]] else { return [] }
        return obj.map { name, v in
            SharePoint(name: (v["smb_name"] as? String) ?? name,
                       path: (v["path"] as? String) ?? "",
                       guest: (v["smb_guest_access"] as? Int) == 1,
                       readOnly: (v["smb_read_only"] as? Int) == 1,
                       shared: (v["smb_shared"] as? Int) == 1)
        }
        .sorted { $0.name.localizedCompare($1.name) == .orderedAscending }
    }

    /// Shares `path` on the network as `name`, without guest access (a Mac account is needed to connect).
    static func add(path: String, name: String) -> Shell.Result {
        let q = Shell.quote(name)
        return Shell.runAsAdmin("/usr/sbin/sharing -a \(Shell.quote(path)) -n \(q) -S \(q) -g 000",
                                prompt: "NASBox veut partager « \(name) » sur le réseau.")
    }

    static func remove(name: String) -> Shell.Result {
        Shell.runAsAdmin("/usr/sbin/sharing -r \(Shell.quote(name))",
                         prompt: "NASBox veut arrêter le partage « \(name) ».")
    }
}
