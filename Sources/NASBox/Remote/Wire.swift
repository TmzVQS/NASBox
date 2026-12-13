import CryptoKit
import Foundation
import Network

/// The NASBox protocol between the Mac mini (server) and a client Mac.
///
/// Every frame is a 4-byte big-endian length, one byte saying which key sealed it, then a
/// ChaCha20-Poly1305 box. `.household` frames use the 256-bit key every paired device shares;
/// `.pairing` frames use a key derived from the code the server shows while pairing is open.
/// Requests carry a timestamp and a unique id, so a recorded request cannot be replayed.
enum Wire {
    static let serviceType = "_nasbox._tcp"
    static let port: UInt16 = 47800
    static let maxFrame = 4 << 20

    enum KeyKind: UInt8 { case household = 1, pairing = 2 }

    static func pairingKey(code: String) -> SymmetricKey {
        let normalized = code.uppercased().filter { $0.isLetter || $0.isNumber }
        return HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: Data(normalized.utf8)),
                                      salt: Data("NASBox-pairing-v1".utf8),
                                      info: Data(), outputByteCount: 32)
    }

    /// 8 characters, no look-alikes (0/O, 1/I/L): about 40 bits, and the server closes pairing after 5 wrong tries.
    static func newPairingCode() -> String {
        let alphabet = Array("ABCDEFGHJKMNPQRSTUVWXYZ23456789")
        let chars = (0..<8).map { _ in alphabet.randomElement()! }
        return String(chars[0..<4]) + "-" + String(chars[4..<8])
    }

    static func newHouseholdKey() -> Data { SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) } }

    // MARK: Messages

    struct Request: Codable {
        enum Op: String, Codable { case status, action, pair, list, mkdir, upload, download, appUpdate }
        var id = UUID()
        var time = Date()
        var op: Op
        var action: RemoteAction?
        var deviceName: String?
        var path: String?       // list, mkdir, upload, download: "MEDIAS/Films/…" (see FileArea)
        var size: Int64?        // upload: the file's size
    }

    struct Response: Codable {
        var id: UUID
        var ok: Bool
        var message: String?
        var status: NASStatus?
        var key: Data?          // pairing only: the household key
        var serverID: String?
        var entries: [RemoteEntry]?
        var size: Int64?        // download, appUpdate: bytes that follow as chunks
        var version: String?    // appUpdate: the version being sent
        var archive: Bool?      // download: a folder or app, sent zipped
    }

    static let encoder: JSONEncoder = { let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; return e }()
    static let decoder: JSONDecoder = { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }()

    static func seal<T: Encodable>(_ value: T, kind: KeyKind, key: SymmetricKey) throws -> Data {
        try frame(try ChaChaPoly.seal(try encoder.encode(value), using: key), kind: kind)
    }

    static func frame(_ box: ChaChaPoly.SealedBox, kind: KeyKind) -> Data {
        var frame = Data()
        let length = UInt32(box.combined.count + 1)
        withUnsafeBytes(of: length.bigEndian) { frame.append(contentsOf: $0) }
        frame.append(kind.rawValue)
        frame.append(box.combined)
        return frame
    }

    static func open<T: Decodable>(_ type: T.Type, from body: Data, key: SymmetricKey) throws -> T {
        try decoder.decode(type, from: try ChaChaPoly.open(ChaChaPoly.SealedBox(combined: body), using: key))
    }

    /// Runs `body`, failing with `.timeout` after `seconds`.
    static func withTimeout<T: Sendable>(_ seconds: Double, _ body: @escaping @Sendable () async throws -> T) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask { try await body() }
            group.addTask { try await Task.sleep(for: .seconds(seconds)); throw WireError.timeout }
            let first = try await group.next()!
            group.cancelAll()
            return first
        }
    }

    // MARK: Framing over NWConnection

    enum WireError: LocalizedError {
        case closed, tooLarge, badKind, timeout
        var errorDescription: String? {
            switch self {
            case .closed: return "Connexion fermée"
            case .tooLarge: return "Message trop grand"
            case .badKind: return "Message inconnu"
            case .timeout: return "Le Mac mini ne répond pas"
            }
        }
    }

    /// Reads one frame: (key kind, sealed body).
    static func readFrame(_ c: NWConnection) async throws -> (KeyKind, Data) {
        let header = try await receive(c, exactly: 4)
        let length = Int(header.reduce(UInt32(0)) { $0 << 8 | UInt32($1) })
        guard length > 1, length <= maxFrame else { throw WireError.tooLarge }
        let payload = try await receive(c, exactly: length)
        guard let kind = KeyKind(rawValue: payload.first!) else { throw WireError.badKind }
        return (kind, payload.dropFirst())
    }

    static func receive(_ c: NWConnection, exactly count: Int) async throws -> Data {
        try await withCheckedThrowingContinuation { cont in
            c.receive(minimumIncompleteLength: count, maximumLength: count) { data, _, isComplete, error in
                if let error { cont.resume(throwing: error) }
                else if let data, data.count == count { cont.resume(returning: data) }
                else { cont.resume(throwing: isComplete ? WireError.closed : WireError.closed) }
            }
        }
    }

    static func send(_ c: NWConnection, _ data: Data) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            c.send(content: data, completion: .contentProcessed { error in
                if let error { cont.resume(throwing: error) } else { cont.resume() }
            })
        }
    }
}

/// What a client may ask the server to do. Nothing here needs the administrator password.
enum RemoteAction: String, Codable, CaseIterable {
    case backupNow, pauseServices, resumeServices, startJellyfin, restartImmich, checkHealth

    var title: String {
        switch self {
        case .backupNow: return "Sauvegarder maintenant"
        case .pauseServices: return "Arrêter les services"
        case .resumeServices: return "Relancer les services"
        case .startJellyfin: return "Lancer Jellyfin"
        case .restartImmich: return "Redémarrer Immich"
        case .checkHealth: return "Vérifier les disques"
        }
    }
}
