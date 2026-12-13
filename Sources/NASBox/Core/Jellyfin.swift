import AppKit

enum Jellyfin {
    static let appURL = URL(fileURLWithPath: "/Applications/Jellyfin.app")
    static let bundleID = "Jellyfin.Server"
    static let port = 8096
    static var isInstalled: Bool { FileManager.default.fileExists(atPath: appURL.path) }

    static func isResponding() async -> Bool {
        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/health")!)
        request.timeoutInterval = 2
        guard let (_, response) = try? await URLSession.shared.data(for: request) else { return false }
        return (response as? HTTPURLResponse)?.statusCode == 200
    }

    static func start() {
        NSWorkspace.shared.openApplication(at: appURL, configuration: NSWorkspace.OpenConfiguration())
    }

    static func stop() {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).forEach { $0.terminate() }
    }
}
