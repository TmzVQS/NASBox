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

    /// The physical disk (e.g. disk4) behind a mounted volume, seen through APFS containers.
    static func physicalDisk(for mountPoint: String) -> String? {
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

    static func smart(disk: String) -> SmartHealth {
        guard let tool = smartctl else { return .unavailable }
        // Many USB bays only answer through SAT pass-through.
        for args in [["-H", disk], ["-d", "sat", "-H", disk]] {
            let health = parseSmart(Shell.run(tool, args).out)
            if health != .unavailable { return health }
        }
        return .unavailable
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
