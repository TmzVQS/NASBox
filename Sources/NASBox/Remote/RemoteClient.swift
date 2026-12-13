import CryptoKit
import Foundation
import Network

/// The client side: finds NAS servers with Bonjour, pairs with a code, then asks for status and actions.
@MainActor
final class RemoteClient: ObservableObject {
    struct Found: Identifiable, Hashable {
        let name: String
        let endpoint: NWEndpoint
        var id: String { name }
    }

    /// The paired server. `host` is how to reach it: its Bonjour name on the LAN, or a Tailscale name.
    struct Paired: Codable, Equatable {
        var serverID: String
        var name: String
        var host: String
        var tailscaleHost: String?
    }

    /// The address that answered last: the .local name at home, the Tailscale name elsewhere.
    @Published private(set) var activeHost: String?

    @Published private(set) var found: [Found] = []
    @Published var paired: Paired? {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(paired), forKey: "client.paired") }
    }

    private var browser: NWBrowser?
    private let port: UInt16
    let deviceName = Host.current().localizedName ?? "Mac"

    init(port: UInt16 = Wire.port) {
        self.port = port
        if let data = UserDefaults.standard.data(forKey: "client.paired") {
            paired = try? JSONDecoder().decode(Paired.self, from: data)
        }
    }

    private func keyAccount(_ serverID: String) -> String { "client-key-\(serverID)" }

    func browse() {
        guard browser == nil else { return }
        let b = NWBrowser(for: .bonjour(type: Wire.serviceType, domain: nil), using: .tcp)
        b.browseResultsChangedHandler = { [weak self] results, _ in
            let list = results.compactMap { r -> Found? in
                if case let .service(name, _, _, _) = r.endpoint { return Found(name: name, endpoint: r.endpoint) }
                return nil
            }
            Task { @MainActor in self?.found = list.sorted { $0.name < $1.name } }
        }
        b.start(queue: .main)
        browser = b
    }

    // MARK: Pairing

    /// Pairs with the server at `endpoint` (Bonjour) or `host` (typed by hand, e.g. Tailscale).
    func pair(endpoint: NWEndpoint?, host: String?, code: String) async throws {
        let target = endpoint ?? .hostPort(host: .init(host ?? ""), port: .init(rawValue: port)!)
        let key = Wire.pairingKey(code: code)
        let request = Wire.Request(op: .pair, deviceName: deviceName)
        let response: Wire.Response
        do {
            response = try await exchange(target, request, kind: .pairing, key: key)
        } catch Wire.WireError.closed {
            throw PairingError.refused
        }
        guard response.ok, let keyData = response.key, let serverID = response.serverID else { throw PairingError.refused }
        Secrets.set(keyData, for: keyAccount(serverID))
        // Ask the server how to reach it later (its .local name), using the new key.
        var reach = host ?? ""
        if let status = try? await exchange(target, Wire.Request(op: .status, deviceName: deviceName),
                                            kind: .household, key: SymmetricKey(data: keyData)).status {
            if host == nil || host!.isEmpty { reach = status.host }
        }
        paired = Paired(serverID: serverID, name: response.message ?? "Mac mini", host: reach)
    }

    func unpair() {
        if let p = paired { Secrets.set(nil, for: keyAccount(p.serverID)) }
        paired = nil
    }

    enum PairingError: LocalizedError {
        case refused, notPaired
        var errorDescription: String? {
            switch self {
            case .refused: return "Code incorrect ou expiré. Affichez un nouveau code sur le Mac mini."
            case .notPaired: return "Ce Mac n'est pas encore appairé."
            }
        }
    }

    // MARK: Requests

    func status() async throws -> NASStatus {
        let r = try await send(Wire.Request(op: .status, deviceName: deviceName))
        guard let s = r.status else { throw Wire.WireError.closed }
        return s
    }

    func perform(_ action: RemoteAction) async throws -> (ok: Bool, message: String) {
        let r = try await send(Wire.Request(op: .action, action: action, deviceName: deviceName))
        return (r.ok, r.message ?? "")
    }

    // MARK: Files

    func list(_ path: String) async throws -> [RemoteEntry] {
        let r = try await send(Wire.Request(op: .list, path: path))
        guard r.ok else { throw RemoteError.server(r.message ?? "Erreur") }
        return r.entries ?? []
    }

    func makeFolder(_ path: String) async throws {
        let r = try await send(Wire.Request(op: .mkdir, path: path))
        guard r.ok else { throw RemoteError.server(r.message ?? "Erreur") }
    }

    /// Sends the file at `file` to `path` on the NAS; returns the name it was saved under.
    func upload(_ file: URL, to path: String, progress: @escaping @Sendable (Int64) -> Void) async throws -> String {
        let size = FileArea.fileSize(file)
        let (c, first, key, id) = try await stream(Wire.Request(op: .upload, path: path, size: size))
        defer { c.cancel() }
        guard first.ok else { throw RemoteError.server(first.message ?? "Refusé") }
        try await ChunkStream.send(file, on: c, id: id, key: key, progress: progress)
        let last = try await answer(on: c, id: id, key: key, timeout: 120)
        guard last.ok else { throw RemoteError.server(last.message ?? "Échec") }
        return last.message ?? file.lastPathComponent
    }

    /// Fetches `path` from the NAS into a new file at `file`; returns true when it is a zipped folder or app.
    @discardableResult
    func download(_ path: String, to file: URL, size: (@Sendable (Int64) -> Void)? = nil,
                  progress: @escaping @Sendable (Int64) -> Void) async throws -> Bool {
        // A big folder is zipped on the Mac mini before the first byte: allow it time.
        let (c, first, key, id) = try await stream(Wire.Request(op: .download, path: path), firstTimeout: 3600)
        defer { c.cancel() }
        guard first.ok, let total = first.size else { throw RemoteError.server(first.message ?? "Refusé") }
        size?(total)
        try await ChunkStream.receive(to: file, expected: total, on: c, id: id, key: key, progress: progress)
        return first.archive ?? false
    }

    /// Fetches the NASBox app installed on the Mac mini, zipped, into `file`; returns its version.
    func fetchAppUpdate(to file: URL, progress: @escaping @Sendable (Int64, Int64) -> Void) async throws -> String {
        let (c, first, key, id) = try await stream(Wire.Request(op: .appUpdate))
        defer { c.cancel() }
        guard first.ok, let size = first.size else { throw RemoteError.server(first.message ?? "Refusé") }
        try await ChunkStream.receive(to: file, expected: size, on: c, id: id, key: key) { progress($0, size) }
        return first.version ?? ""
    }

    enum RemoteError: LocalizedError {
        case server(String)
        var errorDescription: String? { if case .server(let m) = self { return m }; return nil }
    }

    // MARK: Connections

    private func hosts() throws -> (hosts: [String], key: SymmetricKey) {
        guard let p = paired, let keyData = Secrets.data(keyAccount(p.serverID)) else { throw PairingError.notPaired }
        // Try the address that worked last first, then the others.
        var hosts = [activeHost, p.host, p.tailscaleHost].compactMap { $0 }.filter { !$0.isEmpty }
        hosts = hosts.enumerated().filter { i, h in !hosts[..<i].contains(h) }.map(\.1)
        return (hosts, SymmetricKey(data: keyData))
    }

    private func send(_ request: Wire.Request) async throws -> Wire.Response {
        let (hosts, key) = try hosts()
        var lastError: Error = Wire.WireError.timeout
        for host in hosts {
            var fresh = request
            fresh.id = UUID()
            fresh.time = Date()
            fresh.deviceName = deviceName
            do {
                let target = NWEndpoint.hostPort(host: .init(host), port: .init(rawValue: port)!)
                let response = try await exchange(target, fresh, kind: .household, key: key)
                activeHost = host
                if let ts = response.status?.tailscaleHost, ts != paired?.tailscaleHost { paired?.tailscaleHost = ts }
                return response
            } catch {
                lastError = error
            }
        }
        throw lastError
    }

    /// Like `send`, but leaves the connection open for the chunks that follow the first answer.
    private func stream(_ request: Wire.Request, firstTimeout: Double = 60) async throws -> (NWConnection, Wire.Response, SymmetricKey, UUID) {
        let (hosts, key) = try hosts()
        var lastError: Error = Wire.WireError.timeout
        for host in hosts {
            var fresh = request
            fresh.id = UUID()
            fresh.time = Date()
            fresh.deviceName = deviceName
            let c = NWConnection(to: .hostPort(host: .init(host), port: .init(rawValue: port)!), using: .tcp)
            c.start(queue: .main)
            do {
                let frame = try Wire.seal(fresh, kind: .household, key: key)
                try await Wire.withTimeout(8) { try await Wire.send(c, frame) }
                let first = try await answer(on: c, id: fresh.id, key: key, timeout: firstTimeout)
                activeHost = host
                return (c, first, key, fresh.id)
            } catch {
                c.cancel()
                lastError = error
            }
        }
        throw lastError
    }

    private func answer(on c: NWConnection, id: UUID, key: SymmetricKey, timeout: Double) async throws -> Wire.Response {
        try await Wire.withTimeout(timeout) {
            let (_, body) = try await Wire.readFrame(c)
            let response = try Wire.open(Wire.Response.self, from: body, key: key)
            guard response.id == id else { throw Wire.WireError.badKind }
            return response
        }
    }

    private func exchange(_ target: NWEndpoint, _ request: Wire.Request, kind: Wire.KeyKind,
                          key: SymmetricKey) async throws -> Wire.Response {
        let connection = NWConnection(to: target, using: .tcp)
        connection.start(queue: .main)
        defer { connection.cancel() }
        let frame = try Wire.seal(request, kind: kind, key: key)
        return try await Wire.withTimeout(8) {
            try await Wire.send(connection, frame)
            let (_, body) = try await Wire.readFrame(connection)
            let response = try Wire.open(Wire.Response.self, from: body, key: key)
            guard response.id == request.id else { throw Wire.WireError.badKind }
            return response
        }
    }
}
