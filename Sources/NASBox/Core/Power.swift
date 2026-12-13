import Foundation

/// Power settings a Mac needs to serve files around the clock.
enum Power {
    static func settings() -> [String: String] { parse(Shell.run("/usr/bin/pmset", ["-g"]).out) }

    /// Reads `pmset -g` lines such as " sleep                0 (sleep prevented by …)".
    static func parse(_ output: String) -> [String: String] {
        var result: [String: String] = [:]
        for line in output.split(separator: "\n") {
            let parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
            guard parts.count >= 2, line.first == " " || line.first == "\t" else { continue }
            // Keys may hold spaces ("Sleep On Power Button 1"): the value is the first number after the key.
            if let i = parts.firstIndex(where: { Int($0) != nil }), i > 0 {
                result[parts[..<i].joined(separator: " ")] = String(parts[i])
            }
        }
        return result
    }

    /// Never sleeps, restarts after a power cut, wakes for network access.
    static func isServerReady(_ s: [String: String]) -> Bool {
        s["sleep"] == "0" && s["autorestart"] == "1" && s["womp"] == "1"
    }

    static func applyServerMode() -> Shell.Result {
        Shell.runAsAdmin("/usr/bin/pmset -a sleep 0 autorestart 1 womp 1",
                         prompt: "NASBox veut empêcher la mise en veille du Mac pour qu'il serve de NAS.")
    }
}
