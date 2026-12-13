import CryptoKit
import Foundation
import Network

/// Listens for paired clients (the MacBook Air) on port 47800 and announces itself with Bonjour.
@MainActor
final class RemoteServer: ObservableObject {
    struct Device: Codable, Identifiable, Equatable {
        var name: String
        var paired: Date
        var lastSeen: Date?
        var id: String { name + paired.description }
    }

    @Published private(set) var listening = false
    @Published private(set) var error: String?
    @Published private(set) var pairingCode: String?
    @Published private(set) var pairingExpires: Date?
    @Published private(set) var devices: [Device] = []

    let serverID: String
    var statusProvider: () async -> NASStatus = { await StatusProbe.collect() }
    /// Which folders the file operations work in (tests point it at a temporary folder).
    var config: () -> NASConfig = { NASConfig.load() }
    var onAction: (RemoteAction, String) -> Void = { _, _ in }

    private var listener: NWListener?
    private var seen: [UUID: Date] = [:]
    private var failedPairings = 0
    private var expiryTask: Task<Void, Never>?
    private let port: UInt16
    private let keyAccount: String

    init(port: UInt16 = Wire.port, keyAccount: String = "household-key") {
        self.port = port
        self.keyAccount = keyAccount
        if let id = UserDefaults.standard.string(forKey: "server.id") {
            serverID = id
        } else {
            serverID = UUID().uuidString
            UserDefaults.standard.set(serverID, forKey: "server.id")
        }
        if let data = UserDefaults.standard.data(forKey: "server.devices"),
           let list = try? JSONDecoder().decode([Device].self, from: data) {
            devices = list
        }
    }

    private var householdKey: SymmetricKey {
        if let data = Secrets.data(keyAccount) { return SymmetricKey(data: data) }
        let data = Wire.newHouseholdKey()
        Secrets.set(data, for: keyAccount)
        return SymmetricKey(data: data)
    }

    func start(advertise: Bool = true) {
        guard listener == nil else { return }
        do {
            let l = try NWListener(using: .tcp, on: NWEndpoint.Port(rawValue: port)!)
            if advertise {
                l.service = NWListener.Service(name: Host.current().localizedName, type: Wire.serviceType,
                                               txtRecord: NWTXTRecord(["id": serverID]))
            }
            l.stateUpdateHandler = { [weak self] state in
                Task { @MainActor in
                    switch state {
                    case .ready: self?.listening = true; self?.error = nil
                    case .failed(let e): self?.listening = false; self?.error = e.localizedDescription; self?.listener = nil
                    case .cancelled: self?.listening = false
                    default: break
                    }
                }
            }
            l.newConnectionHandler = { [weak self] connection in
                Task { @MainActor in self?.handle(connection) }
            }
            l.start(queue: .main)
            listener = l
        } catch {
            self.error = error.localizedDescription
        }
    }

    func stop() { listener?.cancel(); listener = nil }

    // MARK: Pairing

    func openPairing() {
        pairingCode = Wire.newPairingCode()
        pairingExpires = Date().addingTimeInterval(180)
        failedPairings = 0
        expiryTask?.cancel()
        expiryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(180))
            if !Task.isCancelled { self?.closePairing() }
        }
    }

    func closePairing() {
        pairingCode = nil
        pairingExpires = nil
        expiryTask?.cancel()
    }

    /// Forgets every paired device: they will all need a new code.
    func revokeAll() {
        Secrets.set(Wire.newHouseholdKey(), for: keyAccount)
        devices = []
        saveDevices()
    }

    private func saveDevices() {
        UserDefaults.standard.set(try? JSONEncoder().encode(devices), forKey: "server.devices")
    }

    // MARK: Requests

    private func handle(_ connection: NWConnection) {
        connection.start(queue: .main)
        Task { @MainActor in
            defer { connection.cancel() }
            guard let (kind, body) = try? await Wire.withTimeout(10, { try await Wire.readFrame(connection) }) else { return }
            switch kind {
            case .household: await serve(body, on: connection)
            case .pairing: await pair(body, on: connection)
            }
        }
    }

    private func isFresh(_ request: Wire.Request) -> Bool {
        let now = Date()
        seen = seen.filter { now.timeIntervalSince($0.value) < 300 }
        guard abs(request.time.timeIntervalSince(now)) < 120, seen[request.id] == nil else { return false }
        seen[request.id] = now
        return true
    }

    private func serve(_ body: Data, on connection: NWConnection) async {
        let key = householdKey
        guard let request = try? Wire.open(Wire.Request.self, from: body, key: key), isFresh(request) else { return }
        if let name = request.deviceName, let i = devices.firstIndex(where: { $0.name == name }) {
            devices[i].lastSeen = Date()
        }
        var response = Wire.Response(id: request.id, ok: true, serverID: serverID)
        let config = config()
        switch request.op {
        case .upload:
            return await FileService.upload(request, on: connection, key: key, config: config)
        case .download:
            return await FileService.download(request, on: connection, key: key, config: config)
        case .appUpdate:
            return await FileService.appUpdate(request, on: connection, key: key)
        case .list, .mkdir:
            do {
                if request.op == .list { response.entries = try FileArea.list(request.path ?? "", config: config) }
                else { try FileArea.makeFolder(request.path ?? "", config: config) }
            } catch {
                response.ok = false
                response.message = error.localizedDescription
            }
        case .status:
            response.status = await statusProvider()
        case .action:
            guard let action = request.action else { response.ok = false; break }
            let result = await ServerActions.perform(action)
            response.ok = result.ok
            response.message = result.message
            onAction(action, request.deviceName ?? "Un appareil")
        case .pair:
            response.ok = false
        }
        if let frame = try? Wire.seal(response, kind: .household, key: key) {
            try? await Wire.send(connection, frame)
        }
    }

    private func pair(_ body: Data, on connection: NWConnection) async {
        guard let code = pairingCode, let expires = pairingExpires, expires > Date() else { return }
        let key = Wire.pairingKey(code: code)
        guard let request = try? Wire.open(Wire.Request.self, from: body, key: key), request.op == .pair, isFresh(request) else {
            failedPairings += 1
            if failedPairings >= 5 { closePairing() }
            return
        }
        let name = request.deviceName ?? "Appareil"
        devices.removeAll { $0.name == name }
        devices.append(Device(name: name, paired: Date(), lastSeen: Date()))
        saveDevices()
        closePairing()
        let keyData = householdKey.withUnsafeBytes { Data($0) }
        let response = Wire.Response(id: request.id, ok: true, message: Host.current().localizedName,
                                     key: keyData, serverID: serverID)
        if let frame = try? Wire.seal(response, kind: .pairing, key: key) {
            try? await Wire.send(connection, frame)
        }
    }
}
