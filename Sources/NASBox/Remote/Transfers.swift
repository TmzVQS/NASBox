import AppKit
import Foundation

/// Files going to or coming from the NAS, one at a time. On a client they travel over the paired,
/// encrypted link (Wi-Fi at home, Tailscale elsewhere); on the Mac mini itself they are plain copies.
@MainActor
final class Transfers: ObservableObject {
    struct Item: Identifiable {
        enum State: Equatable { case waiting, running, done(String), failed(String) }
        let id = UUID()
        let name: String
        let upload: Bool
        var local: URL
        let remote: String
        var total: Int64
        /// An app or other bundle: zipped first, so its links and permissions survive the trip.
        var package = false
        var done: Int64 = 0
        var state: State = .waiting
        var started: Date?

        var fraction: Double { total > 0 ? Double(done) / Double(total) : (state == .running ? 0 : 1) }
        var speed: Int64? {
            guard state == .running, let started, Date().timeIntervalSince(started) > 1 else { return nil }
            return Int64(Double(done) / Date().timeIntervalSince(started))
        }
    }

    @Published private(set) var items: [Item] = []
    /// Bumped when an upload lands, so the open folder reloads.
    @Published private(set) var landed = 0

    private let client: RemoteClient?
    private var worker: Task<Void, Never>?

    init(client: RemoteClient?) { self.client = client }

    var active: Bool { items.contains { $0.state == .running || $0.state == .waiting } }

    // MARK: Queue

    /// Queues `urls` (files and folders, folders keep their tree) for the NAS folder `folder`.
    func upload(_ urls: [URL], into folder: String) {
        for url in urls {
            if NSWorkspace.shared.isFilePackage(atPath: url.path) {
                let name = url.lastPathComponent + ".zip"
                enqueue(Item(name: name, upload: true, local: url, remote: folder + "/" + name, total: 0, package: true))
            } else if FileArea.isDirectory(url.path) {
                let base = url.deletingLastPathComponent().path
                let walker = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey],
                                                            options: [.skipsHiddenFiles, .skipsPackageDescendants])
                while let file = walker?.nextObject() as? URL {
                    guard (try? file.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { continue }
                    let relative = String(file.path.dropFirst(base.count + 1))
                    enqueue(Item(name: relative, upload: true, local: file, remote: folder + "/" + relative,
                                 total: FileArea.fileSize(file)))
                }
            } else {
                enqueue(Item(name: url.lastPathComponent, upload: true, local: url,
                             remote: folder + "/" + url.lastPathComponent, total: FileArea.fileSize(url)))
            }
        }
    }

    /// Fetches a NAS file into the Downloads folder.
    func download(_ path: String, name: String, size: Int64) {
        let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
        enqueue(Item(name: name, upload: false, local: FileArea.uniqueURL(downloads.appendingPathComponent(name)),
                     remote: path, total: size))
    }

    func clearFinished() { items.removeAll { if case .done = $0.state { return true }; if case .failed = $0.state { return true }; return false } }

    func cancelAll() {
        worker?.cancel()
        worker = nil
        for i in items.indices where items[i].state == .waiting || items[i].state == .running {
            items[i].state = .failed("Annulé")
        }
    }

    private func enqueue(_ item: Item) {
        items.append(item)
        if worker == nil { worker = Task { await run() } }
    }

    private func run() async {
        while let i = items.firstIndex(where: { $0.state == .waiting }), !Task.isCancelled {
            let item = items[i]
            update(item.id) { $0.state = .running; $0.started = Date() }
            do {
                let result = try await perform(item)
                update(item.id) { $0.done = $0.total; $0.state = .done(result) }
                if item.upload { landed += 1 }
            } catch is CancellationError {
                update(item.id) { $0.state = .failed("Annulé") }
            } catch {
                update(item.id) { $0.state = .failed(error.localizedDescription) }
            }
        }
        worker = nil
    }

    private func perform(_ item: Item) async throws -> String {
        let id = item.id
        let progress: @Sendable (Int64) -> Void = { [weak self] n in
            Task { @MainActor in self?.update(id) { $0.done = n } }
        }
        if item.package {
            let zip = FileManager.default.temporaryDirectory.appendingPathComponent("NASBox-\(UUID().uuidString)")
                .appendingPathComponent(item.name)
            defer { try? FileManager.default.removeItem(at: zip.deletingLastPathComponent()) }
            let source = item.local
            let r = try await Task.detached { () -> Shell.Result in
                try FileManager.default.createDirectory(at: zip.deletingLastPathComponent(), withIntermediateDirectories: true)
                return Shell.run("/usr/bin/ditto", ["-c", "-k", "--keepParent", source.path, zip.path])
            }.value
            guard r.ok else { throw RemoteClient.RemoteError.server("Compression impossible : \(r.out)") }
            var zipped = item
            zipped.local = zip
            zipped.package = false
            zipped.total = FileArea.fileSize(zip)
            update(item.id) { $0.total = zipped.total }
            return try await perform(zipped)
        }
        if let client {
            if item.upload { return try await client.upload(item.local, to: item.remote, progress: progress) }
            let temp = FileManager.default.temporaryDirectory.appendingPathComponent("NASBox-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: temp) }
            let file = temp.appendingPathComponent("reçu")
            let archive = try await client.download(item.remote, to: file, size: { [weak self] total in
                Task { @MainActor in self?.update(id) { $0.total = total } }
            }, progress: progress)
            let destination = FileArea.uniqueURL(item.local)   // the name may have been taken meanwhile
            if archive {
                // A folder or an app: unzip it, links and permissions included.
                let out = temp.appendingPathComponent("dézippé")
                let r = await Task.detached { Shell.run("/usr/bin/ditto", ["-x", "-k", file.path, out.path]) }.value
                guard r.ok, let inner = try FileManager.default.contentsOfDirectory(at: out, includingPropertiesForKeys: nil).first
                else { throw RemoteClient.RemoteError.server("Décompression impossible : \(r.out)") }
                try FileManager.default.moveItem(at: inner, to: destination)
            } else {
                try FileManager.default.moveItem(at: file, to: destination)
            }
            update(id) { $0.local = destination }
            return destination.lastPathComponent
        }
        // On the Mac mini: copy straight between folders.
        let config = NASConfig.load()
        return try await Task.detached {
            if item.upload {
                let target = try FileArea.prepareUpload(item.remote, size: item.total, config: config)
                try FileManager.default.copyItem(at: item.local, to: target)
                return target.lastPathComponent
            }
            let (source, _) = try FileArea.resolve(item.remote, config: config)
            try FileManager.default.copyItem(at: source, to: item.local)
            return item.local.lastPathComponent
        }.value
    }

    private func update(_ id: UUID, _ change: (inout Item) -> Void) {
        if let i = items.firstIndex(where: { $0.id == id }) { change(&items[i]) }
    }

    // MARK: Browsing

    func list(_ path: String) async throws -> [RemoteEntry] {
        if Demo.on { return Demo.entries(path) }
        if let client { return try await client.list(path) }
        let config = NASConfig.load()
        return try await Task.detached { try FileArea.list(path, config: config) }.value
    }

    func makeFolder(_ path: String) async throws {
        if let client { return try await client.makeFolder(path) }
        try FileArea.makeFolder(path, config: NASConfig.load())
    }
}
