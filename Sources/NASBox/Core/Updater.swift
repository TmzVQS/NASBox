import AppKit
import Foundation

/// A client Mac updates NASBox from its own Mac mini, over the paired, encrypted link:
/// no download from the Internet, and the new app must be signed like the running one.
enum Updater {
    static var currentVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
    }

    /// "2.10.0" is newer than "2.9.3".
    static func isNewer(_ a: String, than b: String) -> Bool {
        let x = a.split(separator: ".").map { Int($0) ?? 0 }, y = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(x.count, y.count) {
            let l = i < x.count ? x[i] : 0, r = i < y.count ? y[i] : 0
            if l != r { return l > r }
        }
        return false
    }

    enum UpdateError: LocalizedError {
        case failed(String), badSignature, notWritable
        var errorDescription: String? {
            switch self {
            case .failed(let s): return "Mise à jour impossible : \(s)"
            case .badSignature: return "Mise à jour refusée : l'app reçue n'est pas signée comme celle-ci"
            case .notWritable: return "Mise à jour impossible : NASBox n'est pas dans un dossier modifiable (mettez-le dans Applications)"
            }
        }
    }

    /// The running app's designated requirement, when it is signed with a certificate (not ad hoc).
    static func requirement(of app: URL) -> String? {
        let r = Shell.run("/usr/bin/codesign", ["-d", "-r-", app.path])
        guard let line = r.out.split(separator: "\n").first(where: { $0.hasPrefix("designated => ") }),
              line.contains("certificate") else { return nil }
        return String(line.dropFirst("designated => ".count))
    }

    /// Unzips `zip`, checks the app inside, swaps it for the running one and relaunches.
    static func install(zip: URL) throws {
        let fm = FileManager.default
        let current = Bundle.main.bundleURL
        guard fm.isWritableFile(atPath: current.deletingLastPathComponent().path) else { throw UpdateError.notWritable }
        let work = fm.temporaryDirectory.appendingPathComponent("NASBox-update-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: work) }
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        let unzip = Shell.run("/usr/bin/ditto", ["-x", "-k", zip.path, work.path])
        guard unzip.ok else { throw UpdateError.failed(unzip.out) }
        let new = work.appendingPathComponent("NASBox.app")
        guard Bundle(url: new)?.bundleIdentifier == Bundle.main.bundleIdentifier else { throw UpdateError.badSignature }
        guard Shell.run("/usr/bin/codesign", ["--verify", "--deep", "--strict", new.path]).ok else { throw UpdateError.badSignature }
        if let req = requirement(of: current) {
            guard Shell.run("/usr/bin/codesign", ["--verify", "-R=\(req)", new.path]).ok else { throw UpdateError.badSignature }
        }
        // Keep the old version in the Trash until the new one is in place.
        var trashed: NSURL?
        try fm.trashItem(at: current, resultingItemURL: &trashed)
        do {
            try fm.moveItem(at: new, to: current)
        } catch {
            if let back = trashed as URL? { try? fm.moveItem(at: back, to: current) }
            throw error
        }
        _ = Shell.run("/usr/bin/xattr", ["-dr", "com.apple.quarantine", current.path])
        let relaunch = Process()
        relaunch.executableURL = URL(fileURLWithPath: "/bin/sh")
        relaunch.arguments = ["-c", "sleep 1; /usr/bin/open \"$0\"", current.path]
        try relaunch.run()
        NSApp.terminate(nil)
    }
}
