import CryptoKit
import Foundation
import Network

/// One item of a folder listing sent to a client.
struct RemoteEntry: Codable, Equatable, Hashable, Identifiable {
    var name: String
    var isDirectory: Bool
    var size: Int64
    var modified: Date?
    var isPackage: Bool? = nil   // an app or other bundle: fetched whole, not opened
    var id: String { name }
}

/// What a paired device may browse and write: the Médias and Données folders, and every external disk
/// ("DISQUES/Save Disk MSI/Jeux"), never the Mac's own disk. The backups can be read, not written.
/// Paths look like "MEDIAS/Films/Le film.mkv": the root key, then the path inside it.
enum FileArea {
    static let roots: [(key: String, title: String, symbol: String)] = [
        ("MEDIAS", "Médias", "film.stack"),
        ("DONNEES", "Données", "folder.fill.badge.person.crop"),
        ("DISQUES", "Disques", "externaldrive.fill"),
    ]

    static let volumes = URL(fileURLWithPath: "/Volumes", isDirectory: true)

    enum AreaError: LocalizedError {
        case badPath, notMounted(String), notFound, notAFile, noSpace, sizeMismatch, readOnly
        var errorDescription: String? {
            switch self {
            case .badPath: return "Chemin refusé"
            case .notMounted(let name): return "\(name) n'est pas branché"
            case .notFound: return "Introuvable"
            case .notAFile: return "Ce n'est pas un fichier"
            case .noSpace: return "Pas assez de place sur le NAS"
            case .sizeMismatch: return "Transfert incomplet"
            case .readOnly: return "Ici, on peut lire mais pas écrire (sauvegardes, ou liste des disques)"
            }
        }
    }

    /// The role's folder, if it is there: a mounted volume, or a folder on one.
    static func rootURL(_ key: String, config: NASConfig) throws -> URL {
        guard let root = roots.first(where: { $0.key == key }) else { throw AreaError.badPath }
        if key == "DISQUES" { return volumes }
        let path = config.role(key).path
        // Under /Volumes the disk must really be mounted, not a stray folder left on the startup disk.
        let present = path.hasPrefix("/Volumes/") ? NASConfig.isMounted(path) : isDirectory(path)
        guard present else { throw AreaError.notMounted(root.title) }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    /// Resolves `path` inside its root. Refuses ".." and any symbolic link that would lead outside it.
    static func resolve(_ path: String, config: NASConfig) throws -> (url: URL, root: URL) {
        let parts = path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        guard let key = parts.first else { throw AreaError.badPath }
        let rest = parts.dropFirst()
        guard !rest.contains(where: { $0 == "." || $0 == ".." || $0.contains("\0") }) else { throw AreaError.badPath }
        var root = try rootURL(key, config: config)
        if key == "DISQUES", let disk = rest.first {
            // Inside a disk, that disk is the root: it must be an external volume really mounted there.
            root = volumes.appendingPathComponent(disk, isDirectory: true)
            guard isExternalVolume(root) else { throw AreaError.badPath }
        }
        let base = key == "DISQUES" ? volumes : root   // DISQUES paths start with the disk's name
        let url = rest.reduce(base) { $0.appendingPathComponent($1) }
        try checkInside(url, root: root)
        return (url, root)
    }

    /// A disk plugged into the Mac (not its startup disk, a disk image or the recovery volume).
    static func isExternalVolume(_ url: URL) -> Bool {
        guard NASConfig.isMounted(url.path),
              let v = try? url.resourceValues(forKeys: [.volumeIsInternalKey, .volumeIsBrowsableKey, .volumeURLKey]),
              v.volume?.standardizedFileURL.path == url.standardizedFileURL.path else { return false }
        return !(v.volumeIsInternal ?? true) && (v.volumeIsBrowsable ?? false)
    }

    /// Writing is refused in the list of disks itself and anywhere in the backups.
    static func checkWritable(_ path: String, url: URL, config: NASConfig) throws {
        let parts = path.split(separator: "/", omittingEmptySubsequences: true)
        if parts.first == "DISQUES" && parts.count < 3 { throw AreaError.readOnly }
        let backup = URL(fileURLWithPath: config.role("SAUVEGARDE").path).resolvingSymlinksInPath().standardizedFileURL.path
        var probe = url.standardizedFileURL
        while !exists(probe.path) && probe.path.count > 1 { probe.deleteLastPathComponent() }
        let real = probe.resolvingSymlinksInPath().standardizedFileURL.path
        if real == backup || real.hasPrefix(backup + "/") { throw AreaError.readOnly }
    }

    /// The deepest part of `url` that exists (without following a final link) must resolve inside `root`.
    static func checkInside(_ url: URL, root: URL) throws {
        let base = root.resolvingSymlinksInPath().standardizedFileURL.path
        var probe = url.standardizedFileURL
        while !exists(probe.path) {
            guard probe.path.count > base.count else { break }
            probe.deleteLastPathComponent()
        }
        let real = probe.resolvingSymlinksInPath().standardizedFileURL.path
        guard real == base || real.hasPrefix(base + "/") else { throw AreaError.badPath }
    }

    static func list(_ path: String, config: NASConfig) throws -> [RemoteEntry] {
        let (url, _) = try resolve(path, config: config)
        guard isDirectory(url.path) else { throw AreaError.notFound }
        let keys: [URLResourceKey] = [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey, .isPackageKey]
        var items = try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: keys,
                                                                options: [.skipsHiddenFiles])
        if url.standardizedFileURL.path == volumes.path { items = items.filter(isExternalVolume) }
        return items.compactMap { item -> RemoteEntry? in
            guard let v = try? item.resourceValues(forKeys: Set(keys)) else { return nil }
            if item.lastPathComponent.hasSuffix(partialSuffix) { return nil }
            return RemoteEntry(name: item.lastPathComponent, isDirectory: v.isDirectory ?? false,
                               size: Int64(v.fileSize ?? 0), modified: v.contentModificationDate,
                               isPackage: (v.isPackage ?? false) ? true : nil)
        }
        .sorted { a, b in
            a.isDirectory != b.isDirectory ? a.isDirectory : a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
    }

    static func makeFolder(_ path: String, config: NASConfig) throws {
        let (url, root) = try resolve(path, config: config)
        try checkWritable(path, url: url, config: config)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try checkInside(url, root: root)
    }

    static let partialSuffix = ".nasbox-partial"

    /// Where an incoming file goes: its folder is created, and a name already taken becomes "name 2.ext".
    static func prepareUpload(_ path: String, size: Int64, config: NASConfig) throws -> URL {
        let (url, root) = try resolve(path, config: config)
        try checkWritable(path, url: url, config: config)
        let folder = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try checkInside(folder, root: root)
        let free = (try? folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?
            .volumeAvailableCapacityForImportantUsage ?? Int64.max
        guard size < free else { throw AreaError.noSpace }
        return uniqueURL(url)
    }

    static func uniqueURL(_ url: URL) -> URL {
        guard exists(url.path) else { return url }
        let folder = url.deletingLastPathComponent()
        let ext = url.pathExtension
        let stem = url.deletingPathExtension().lastPathComponent
        for n in 2... {
            let candidate = folder.appendingPathComponent(ext.isEmpty ? "\(stem) \(n)" : "\(stem) \(n).\(ext)")
            if !exists(candidate.path) { return candidate }
        }
        return url
    }

    /// Exists, links included (lstat: a link is not followed).
    static func exists(_ path: String) -> Bool { var st = stat(); return lstat(path, &st) == 0 }

    static func isDirectory(_ path: String) -> Bool {
        var dir: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &dir) && dir.boolValue
    }

    static func fileSize(_ url: URL) -> Int64 {
        Int64((try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
    }
}

/// File contents travel as a series of sealed chunks after the request and its first answer.
/// Each chunk is bound to the request id and to its position, so chunks cannot be swapped, dropped or replayed;
/// an empty chunk marks the end.
enum ChunkStream {
    static let chunkSize = 1 << 20
    static let readTimeout: Double = 60

    static func seal(_ data: Data, id: UUID, index: UInt64, key: SymmetricKey) throws -> Data {
        var plain = header(id: id, index: index)
        plain.append(data)
        return Wire.frame(try ChaChaPoly.seal(plain, using: key), kind: .household)
    }

    static func open(_ body: Data, id: UUID, index: UInt64, key: SymmetricKey) throws -> Data {
        let plain = try ChaChaPoly.open(ChaChaPoly.SealedBox(combined: body), using: key)
        let head = header(id: id, index: index)
        guard plain.count >= head.count, plain.prefix(head.count) == head else { throw Wire.WireError.badKind }
        return Data(plain.dropFirst(head.count))
    }

    private static func header(id: UUID, index: UInt64) -> Data {
        var d = withUnsafeBytes(of: id.uuid) { Data($0) }
        withUnsafeBytes(of: index.bigEndian) { d.append(contentsOf: $0) }
        return d
    }

    /// Sends the file at `url`, then the end marker. `progress` gets the bytes sent so far.
    static func send(_ url: URL, on c: NWConnection, id: UUID, key: SymmetricKey,
                     progress: @escaping @Sendable (Int64) -> Void = { _ in }) async throws {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var index: UInt64 = 0
        var sent: Int64 = 0
        while true {
            try Task.checkCancellation()
            let data = try handle.read(upToCount: chunkSize) ?? Data()
            try await Wire.send(c, try seal(data, id: id, index: index, key: key))
            index += 1
            if data.isEmpty { return }
            sent += Int64(data.count)
            progress(sent)
        }
    }

    /// Receives exactly `expected` bytes into a new file at `url`. On failure the file is removed.
    static func receive(to url: URL, expected: Int64, on c: NWConnection, id: UUID, key: SymmetricKey,
                        progress: @escaping @Sendable (Int64) -> Void = { _ in }) async throws {
        guard FileManager.default.createFile(atPath: url.path, contents: nil) else { throw FileArea.AreaError.badPath }
        do {
            let handle = try FileHandle(forWritingTo: url)
            defer { try? handle.close() }
            var index: UInt64 = 0
            var received: Int64 = 0
            while true {
                try Task.checkCancellation()
                let (_, body) = try await Wire.withTimeout(readTimeout) { try await Wire.readFrame(c) }
                let data = try open(body, id: id, index: index, key: key)
                index += 1
                if data.isEmpty { break }
                received += Int64(data.count)
                guard received <= expected else { throw FileArea.AreaError.sizeMismatch }
                try handle.write(contentsOf: data)
                progress(received)
            }
            guard received == expected else { throw FileArea.AreaError.sizeMismatch }
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw error
        }
    }
}

/// Server side of the file operations, off the main thread.
enum FileService {
    static func respond(_ response: Wire.Response, on c: NWConnection, key: SymmetricKey) async {
        if let frame = try? Wire.seal(response, kind: .household, key: key) { try? await Wire.send(c, frame) }
    }

    static func fail(_ request: Wire.Request, _ error: Error, on c: NWConnection, key: SymmetricKey) async {
        await respond(Wire.Response(id: request.id, ok: false, message: error.localizedDescription), on: c, key: key)
    }

    /// upload: "ready" answer, the chunks, then a final answer naming the file as saved.
    static func upload(_ request: Wire.Request, on c: NWConnection, key: SymmetricKey, config: NASConfig) async {
        do {
            guard let path = request.path, let size = request.size, size >= 0 else { throw FileArea.AreaError.badPath }
            let final = try FileArea.prepareUpload(path, size: size, config: config)
            let partial = final.deletingLastPathComponent()
                .appendingPathComponent(".\(UUID().uuidString)\(FileArea.partialSuffix)")
            await respond(Wire.Response(id: request.id, ok: true), on: c, key: key)
            try await ChunkStream.receive(to: partial, expected: size, on: c, id: request.id, key: key)
            let target = FileArea.uniqueURL(final)   // the name may have been taken meanwhile
            try FileManager.default.moveItem(at: partial, to: target)
            await respond(Wire.Response(id: request.id, ok: true, message: target.lastPathComponent), on: c, key: key)
        } catch {
            await fail(request, error, on: c, key: key)
        }
    }

    /// download: an answer with the size, then the chunks. A folder or an app goes zipped (ditto keeps
    /// its links and permissions), and the client unzips it.
    static func download(_ request: Wire.Request, on c: NWConnection, key: SymmetricKey, config: NASConfig) async {
        let zip = FileManager.default.temporaryDirectory.appendingPathComponent("NASBox-\(UUID().uuidString).zip")
        defer { try? FileManager.default.removeItem(at: zip) }
        do {
            let (url, _) = try FileArea.resolve(request.path ?? "", config: config)
            guard FileArea.exists(url.path) else { throw FileArea.AreaError.notFound }
            var source = url
            if FileArea.isDirectory(url.path) {
                guard url.path != FileArea.volumes.path else { throw FileArea.AreaError.notAFile }
                let r = Shell.run("/usr/bin/ditto", ["-c", "-k", "--keepParent", url.path, zip.path])
                guard r.ok else { throw RemoteClient.RemoteError.server("Compression impossible : \(r.out)") }
                source = zip
            }
            var answer = Wire.Response(id: request.id, ok: true, size: FileArea.fileSize(source))
            answer.archive = source == zip ? true : nil
            await respond(answer, on: c, key: key)
            try await ChunkStream.send(source, on: c, id: request.id, key: key)
        } catch {
            await fail(request, error, on: c, key: key)
        }
    }

    /// appUpdate: this very app, zipped, so a client can update itself from its own NAS.
    static func appUpdate(_ request: Wire.Request, on c: NWConnection, key: SymmetricKey) async {
        let zip = FileManager.default.temporaryDirectory.appendingPathComponent("NASBox-\(UUID().uuidString).zip")
        defer { try? FileManager.default.removeItem(at: zip) }
        let r = Shell.run("/usr/bin/ditto", ["-c", "-k", "--keepParent", Bundle.main.bundleURL.path, zip.path])
        guard r.ok else { return await fail(request, Updater.UpdateError.failed(r.out), on: c, key: key) }
        await respond(Wire.Response(id: request.id, ok: true, size: FileArea.fileSize(zip), version: Updater.currentVersion),
                      on: c, key: key)
        try? await ChunkStream.send(zip, on: c, id: request.id, key: key)
    }
}
