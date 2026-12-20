import AppKit
import ServiceManagement
import SwiftUI

@main
enum Entry {
    static func main() {
        // Launched by the nightly agent. macOS denies external disks to a bare /bin/bash agent
        // ("Operation not permitted"); run through NASBox, the script uses the access given to NASBox.
        if CommandLine.arguments.contains("--sauvegarde") {
            exit(Shell.run("/bin/bash", [NASConfig.scripts.appendingPathComponent("sauvegarde.sh").path]).status)
        }
        NASBoxApp.main()
    }
}

struct NASBoxApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = AppModel()

    init() {
        // Do not reopen the windows of the last session (a player window would start the film again).
        UserDefaults.standard.set(false, forKey: "NSQuitAlwaysKeepsWindows")
        URLCache.shared = URLCache(memoryCapacity: 64 << 20, diskCapacity: 512 << 20)
    }

    var body: some Scene {
        Window("NASBox", id: "main") {
            RootView().environmentObject(model)
        }
        .defaultSize(width: 1180, height: 780)
        .commands {
            CommandGroup(after: .appInfo) {
                Button(SelfUpdate.menuTitle) { SelfUpdate.checkNow() }
            }
        }

        WindowGroup("Lecture", for: PlayRequest.self) { $request in
            if let request {
                PlayerWindow(request: request).environmentObject(model)
            }
        }
        .defaultSize(width: 1280, height: 720)
        .restorationBehavior(.disabled)   // never resume a film by itself at the next launch

        MenuBarExtra {
            MenuContent().environmentObject(model)
        } label: {
            Image(systemName: model.health == .good ? "externaldrive.fill.badge.checkmark" : "externaldrive.badge.exclamationmark")
        }
    }
}

/// The nightly backup agent runs this very app. macOS ties a loaded agent to the exact build it knew:
/// the first run after an update is refused ("Launch Constraint Violation"), which would cost a whole night.
enum BackupAgent {
    static let label = "com.tmzvqs.nas.sauvegarde"
    private static let versionKey = "backupAgent.version"

    static func reloadAfterUpdate() {
        let plist = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/LaunchAgents/\(label).plist")
        let lock = NASConfig.dir.appendingPathComponent("etat/sauvegarde.verrou")
        guard AppMode.current == .server, FileManager.default.fileExists(atPath: plist.path),
              UserDefaults.standard.string(forKey: versionKey) != SelfUpdate.currentVersion,
              !FileManager.default.fileExists(atPath: lock.path) else { return }   // a backup is running: next launch
        let domain = "gui/\(getuid())"
        Shell.run("/bin/launchctl", ["bootout", "\(domain)/\(label)"])
        if Shell.run("/bin/launchctl", ["bootstrap", domain, plist.path]).ok {
            UserDefaults.standard.set(SelfUpdate.currentVersion, forKey: versionKey)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        if Demo.on {   // screenshots: a roomy window whatever size was saved
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                NSApp.windows.first { $0.canBecomeMain }?.setContentSize(NSSize(width: 1180, height: 760))
            }
            return
        }
        // New versions come from the GitHub releases, as for the other apps (at most once a day).
        SelfUpdate.start(repo: "TmzVQS/NASBox")
        BackupAgent.reloadAfterUpdate()
        // A NAS watchdog belongs at login: register once; it can be turned off in Appareils.
        if !UserDefaults.standard.bool(forKey: "didOfferLogin") {
            UserDefaults.standard.set(true, forKey: "didOfferLogin")
            try? SMAppService.mainApp.register()
        }
    }

    // NASBox keeps serving paired Macs and watching the NAS from the menu bar.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

private struct MenuContent: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Text(model.serverName)
        if let s = model.status {
            Text(s.issues.isEmpty ? "Tout va bien" : s.issues.first!)
            Text("Jellyfin : \(s.jellyfinUp ? "en marche" : "arrêté") · Immich : \(s.immichUp ? "en marche" : "arrêté")")
            if let b = s.backup { Text("Sauvegarde : \(b.ok ? "OK" : "ÉCHEC"), \(b.date.relative)") }
            ForEach(s.roleDisks.filter(\.mounted)) { d in Text("\(d.title) : \(d.free.bytes) libres") }
        } else if let e = model.connectionError {
            Text(e)
        }
        Divider()
        Button("Films et séries (Jellyfin)") { NSWorkspace.shared.open(model.jellyfinPublicURL) }
        Button("Photos (Immich)") { NSWorkspace.shared.open(model.immichPublicURL) }
        Button("Sauvegarder maintenant") { model.perform(.backupNow) }
        Divider()
        Button(SelfUpdate.menuTitle) { SelfUpdate.checkNow() }
        Button("Ouvrir NASBox…") {
            openWindow(id: "main")
            NSApp.activate(ignoringOtherApps: true)
        }
        Button("Quitter NASBox") { NSApp.terminate(nil) }
    }
}
