import Foundation

enum SmartHealth: String, Codable, Equatable {
    case passed, failed, unavailable

    var label: String {
        switch self {
        case .passed: return "Bon état (SMART)"
        case .failed: return "DÉFAILLANCE SMART"
        case .unavailable: return "SMART indisponible"
        }
    }
}

struct Volume: Identifiable, Hashable {
    let url: URL
    let name: String
    let total: Int64
    let free: Int64
    let isInternal: Bool
    let format: String
    var id: String { url.path }
    var used: Int64 { max(0, total - free) }
    var usedFraction: Double { total > 0 ? Double(used) / Double(total) : 0 }
}

enum Disks {
    static func volumes() -> [Volume] {
        let keys: [URLResourceKey] = [.volumeNameKey, .volumeTotalCapacityKey, .volumeAvailableCapacityKey,
                                      .volumeIsInternalKey, .volumeIsBrowsableKey, .volumeLocalizedFormatDescriptionKey]
        let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys,
                                                         options: [.skipHiddenVolumes]) ?? []
        return urls.compactMap { url in
            guard let v = try? url.resourceValues(forKeys: Set(keys)), v.volumeIsBrowsable ?? true else { return nil }
            // Disk images, network shares and the system's own volumes other than "/" are of no use as storage.
            if url.path != "/" && (v.volumeIsInternal ?? false) { return nil }
            return Volume(url: url,
                          name: url.path == "/" ? "Disque interne" : (v.volumeName ?? url.lastPathComponent),
                          total: Int64(v.volumeTotalCapacity ?? 0),
                          free: Int64(v.volumeAvailableCapacity ?? 0),
                          isInternal: url.path == "/",
                          format: v.volumeLocalizedFormatDescription ?? "")
        }
        .sorted { ($0.isInternal ? 0 : 1, $0.name) < ($1.isInternal ? 0 : 1, $1.name) }
    }

    /// The status is rebuilt every 30 s, day and night. `diskutil info` takes 0.6 s per external volume (5 s when it
    /// wakes the disks) and `smartctl` kept the hard disks from ever spinning down: both are remembered.
    private final class Cache: @unchecked Sendable {
        let lock = NSLock()
        var disks: [String: String?] = [:]
        var smart: [String: (health: SmartHealth, at: Date)] = [:]
    }
    private static let cache = Cache()
    /// SMART health is read again after this delay (a failing disk also shows in the daily health script).
    static let smartMaxAge: TimeInterval = 6 * 3600

    /// A volume was mounted or unmounted: disk numbers may have changed.
    static func forgetCache() {
        cache.lock.lock(); defer { cache.lock.unlock() }
        cache.disks.removeAll()
        cache.smart.removeAll()
    }

    /// The physical disk behind a mounted volume, remembered while it stays mounted.
    static func physicalDisk(for mountPoint: String) -> String? {
        cache.lock.lock()
        if let known = cache.disks[mountPoint] { cache.lock.unlock(); return known }
        cache.lock.unlock()
        let d = readPhysicalDisk(for: mountPoint)
        // Not remembered when diskutil did not answer: asked again next time
        if d != nil { cache.lock.lock(); cache.disks[mountPoint] = d; cache.lock.unlock() }
        return d
    }

    /// SMART health, read at most every `smartMaxAge`; a disk asleep is left asleep (the last answer is kept).
    static func smart(_ disk: String) -> SmartHealth {
        cache.lock.lock()
        let last = cache.smart[disk]
        cache.lock.unlock()
        if let last, Date().timeIntervalSince(last.at) < smartMaxAge { return last.health }
        // First reading: wake the disk once to know its state; afterwards, never
        guard let fresh = smart(disk: disk, wake: last == nil) else { return last?.health ?? .unavailable }
        cache.lock.lock(); cache.smart[disk] = (fresh, Date()); cache.lock.unlock()
        return fresh
    }

    /// The physical disk (e.g. disk4) behind a mounted volume, seen through APFS containers.
    static func readPhysicalDisk(for mountPoint: String) -> String? {
        let r = Shell.run("/usr/sbin/diskutil", ["info", "-plist", mountPoint])
        guard r.ok,
              let plist = try? PropertyListSerialization.propertyList(from: Data(r.out.utf8), format: nil) as? [String: Any]
        else { return nil }
        return physicalDisk(fromInfo: plist)
    }

    static func physicalDisk(fromInfo info: [String: Any]) -> String? {
        if let stores = info["APFSPhysicalStores"] as? [[String: Any]],
           let store = stores.first?["APFSPhysicalStore"] as? String {
            return wholeDisk(store)
        }
        return (info["ParentWholeDisk"] as? String).map(wholeDisk)
    }

    /// "disk4s2" → "disk4".
    static func wholeDisk(_ id: String) -> String {
        guard let r = id.range(of: #"^disk\d+"#, options: .regularExpression) else { return id }
        return String(id[r])
    }

    static let smartctl = ["/opt/homebrew/sbin/smartctl", "/opt/homebrew/bin/smartctl", "/usr/local/sbin/smartctl"]
        .first { FileManager.default.isExecutableFile(atPath: $0) }

    /// nil: the disk is asleep and `wake` is false (smartctl `-n standby` does not spin it up).
    static func smart(disk: String, wake: Bool = true) -> SmartHealth? {
        guard let tool = smartctl else { return .unavailable }
        let standby = wake ? [] : ["-n", "standby"]
        // Many USB bays only answer through SAT pass-through.
        for args in [standby + ["-H", disk], standby + ["-d", "sat", "-H", disk]] {
            let out = Shell.run(tool, args).out
            if isAsleep(out) { return nil }
            let health = parseSmart(out)
            if health != .unavailable { return health }
        }
        return .unavailable
    }

    static func isAsleep(_ output: String) -> Bool {
        output.contains("STANDBY mode") || output.contains("SLEEP mode")
    }

    static func parseSmart(_ output: String) -> SmartHealth {
        if output.contains("PASSED") || output.contains("SMART Health Status: OK") { return .passed }
        if output.contains("FAILED") { return .failed }
        return .unavailable
    }
}

extension Int64 {
    var bytes: String { ByteCountFormatter.string(fromByteCount: self, countStyle: .file) }
}
