import Foundation

enum Network {
    /// "Mac-mini.local": stays valid when the router hands out another IP.
    static func bonjourName() -> String {
        let name = Shell.run("/usr/sbin/scutil", ["--get", "LocalHostName"]).out
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "localhost" : "\(name).local"
    }

    static func lanAddress() -> String? {
        for interface in ["en0", "en1"] {
            let ip = Shell.run("/usr/sbin/ipconfig", ["getifaddr", interface]).out
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !ip.isEmpty { return ip }
        }
        return nil
    }

    /// This Mac's Tailscale name (MagicDNS), if Tailscale is installed and connected.
    static func tailscaleName() -> String? {
        let cli = "/Applications/Tailscale.app/Contents/MacOS/Tailscale"
        guard FileManager.default.isExecutableFile(atPath: cli) else { return nil }
        let r = Shell.run(cli, ["status", "--json", "--peers=false"])
        guard r.ok, let json = try? JSONSerialization.jsonObject(with: Data(r.out.utf8)) as? [String: Any],
              json["BackendState"] as? String == "Running",
              let me = json["Self"] as? [String: Any], let dns = me["DNSName"] as? String, !dns.isEmpty else { return nil }
        return dns.hasSuffix(".") ? String(dns.dropLast()) : dns
    }
}
