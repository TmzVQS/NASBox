import Foundation

/// Secrets (the shared NAS key, the Jellyfin token), one file each in
/// ~/Library/Application Support/NASBox/secrets: folder 0700, files 0600, on a FileVault-encrypted disk.
///
/// Not the login keychain on purpose: an app signed without an Apple team ID is identified there by the
/// exact hash of its binary, so macOS would ask for the keychain password again after every update.
enum Secrets {
    static var directory: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("NASBox/secrets", isDirectory: true)

    private static func file(_ account: String) -> URL {
        directory.appendingPathComponent(account.replacingOccurrences(of: "/", with: "_"))
    }

    static func data(_ account: String) -> Data? { try? Data(contentsOf: file(account)) }

    @discardableResult
    static func set(_ data: Data?, for account: String) -> Bool {
        let fm = FileManager.default
        guard let data else { try? fm.removeItem(at: file(account)); return true }
        do {
            try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
            let tmp = directory.appendingPathComponent(".\(UUID().uuidString)")
            guard fm.createFile(atPath: tmp.path, contents: data, attributes: [.posixPermissions: 0o600]) else { return false }
            _ = try fm.replaceItemAt(file(account), withItemAt: tmp)
            return true
        } catch {
            return false
        }
    }
}
