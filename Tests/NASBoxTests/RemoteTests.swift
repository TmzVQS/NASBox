import CryptoKit
import Network
import XCTest
@testable import NASBox

@MainActor
final class RemoteTests: XCTestCase {
    func testSealOpenRoundTripAndWrongKey() throws {
        let key = SymmetricKey(size: .bits256)
        let request = Wire.Request(op: .status, deviceName: "Test")
        let frame = try Wire.seal(request, kind: .household, key: key)
        XCTAssertEqual(frame[4], Wire.KeyKind.household.rawValue)
        let body = frame.dropFirst(5)
        let opened = try Wire.open(Wire.Request.self, from: Data(body), key: key)
        XCTAssertEqual(opened.id, request.id)
        XCTAssertThrowsError(try Wire.open(Wire.Request.self, from: Data(body), key: SymmetricKey(size: .bits256)))
    }

    func testPairingCode() {
        let code = Wire.newPairingCode()
        XCTAssertEqual(code.count, 9)
        XCTAssertFalse(code.contains("O") || code.contains("0") || code.contains("I") || code.contains("1"))
        // The code is accepted with or without the dash, in lower case.
        let a = Wire.pairingKey(code: code).withUnsafeBytes { Data($0) }
        let b = Wire.pairingKey(code: code.lowercased().replacingOccurrences(of: "-", with: "")).withUnsafeBytes { Data($0) }
        XCTAssertEqual(a, b)
    }

    static func fakeStatus() -> NASStatus {
        NASStatus(serverName: "Test mini", host: "127.0.0.1", date: Date(), disks: [], shares: [],
                  jellyfinUp: true, immichUp: false, dockerUp: true, backup: nil, health: nil,
                  firewallOn: true, smbGuestOff: true, fileVaultOn: true, serverMode: true, paused: false,
                  agentsInstalled: true)
    }

    func testPairThenStatusOverLoopback() async throws {
        let port: UInt16 = 47_899
        let server = RemoteServer(port: port, keyAccount: "test-household")
        server.statusProvider = { Self.fakeStatus() }
        server.start(advertise: false)
        defer { server.stop(); Secrets.set(nil, for: "test-household") }
        for _ in 0..<50 where !server.listening { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertTrue(server.listening)

        let client = RemoteClient(port: port)
        client.unpair()

        // No pairing window open: refused.
        do {
            try await client.pair(endpoint: nil, host: "127.0.0.1", code: "AAAA-BBBB")
            XCTFail("pairing without an open window must fail")
        } catch {}

        server.openPairing()
        let code = server.pairingCode!
        // Wrong code: refused, window stays open.
        do {
            try await client.pair(endpoint: nil, host: "127.0.0.1", code: "ZZZZ-ZZZZ")
            XCTFail("wrong code must fail")
        } catch {}
        XCTAssertNotNil(server.pairingCode)

        try await client.pair(endpoint: nil, host: "127.0.0.1", code: code)
        XCTAssertNil(server.pairingCode, "a code works only once")
        XCTAssertEqual(client.paired?.serverID, server.serverID)
        XCTAssertEqual(server.devices.count, 1)

        let status = try await client.status()
        XCTAssertEqual(status.serverName, "Test mini")

        // An action asked by the client runs on the server and reports back.
        var seen: RemoteAction?
        server.onAction = { action, _ in seen = action }
        let result = try await client.perform(.checkHealth)
        XCTAssertTrue(result.ok, result.message)
        XCTAssertEqual(seen, .checkHealth)

        // After revocation, the old key no longer works.
        server.revokeAll()
        do {
            _ = try await client.status()
            XCTFail("revoked key must fail")
        } catch {}
        client.unpair()
    }

    func testReplayIsRejected() async throws {
        let port: UInt16 = 47_898
        let server = RemoteServer(port: port, keyAccount: "test-household-2")
        server.statusProvider = { Self.fakeStatus() }
        server.start(advertise: false)
        defer { server.stop(); Secrets.set(nil, for: "test-household-2") }
        for _ in 0..<50 where !server.listening { try await Task.sleep(for: .milliseconds(50)) }
        // Make the household key exist and read it back, as a paired client would hold it.
        server.openPairing()
        let client = RemoteClient(port: port)
        try await client.pair(endpoint: nil, host: "127.0.0.1", code: server.pairingCode!)
        let key = SymmetricKey(data: Secrets.data("test-household-2")!)
        defer { client.unpair() }

        let frame = try Wire.seal(Wire.Request(op: .status), kind: .household, key: key)
        func send() async throws -> Bool {
            let c = NWConnection(host: "127.0.0.1", port: .init(rawValue: port)!, using: .tcp)
            c.start(queue: .main)
            defer { c.cancel() }
            try await Wire.send(c, frame)
            return (try? await Wire.withTimeout(3) { try await Wire.readFrame(c) }) != nil
        }
        let first = try await send()
        let second = try await send()
        XCTAssertTrue(first)
        XCTAssertFalse(second, "the same request sent twice must be ignored")

        // A request dated 10 minutes ago is ignored too.
        var old = Wire.Request(op: .status)
        old.time = Date().addingTimeInterval(-600)
        let stale = try Wire.seal(old, kind: .household, key: key)
        let c = NWConnection(host: "127.0.0.1", port: .init(rawValue: port)!, using: .tcp)
        c.start(queue: .main)
        defer { c.cancel() }
        try await Wire.send(c, stale)
        let answered = (try? await Wire.withTimeout(3) { try await Wire.readFrame(c) }) != nil
        XCTAssertFalse(answered)
    }
}

final class SecretsTests: XCTestCase {
    func testFilePermissions() throws {
        let saved = Secrets.directory
        Secrets.directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: Secrets.directory); Secrets.directory = saved }
        XCTAssertTrue(Secrets.set(Data("abc".utf8), for: "k"))
        XCTAssertEqual(Secrets.data("k"), Data("abc".utf8))
        let attrs = try FileManager.default.attributesOfItem(atPath: Secrets.directory.appendingPathComponent("k").path)
        XCTAssertEqual((attrs[.posixPermissions] as? NSNumber)?.intValue, 0o600)
        let dir = try FileManager.default.attributesOfItem(atPath: Secrets.directory.path)
        XCTAssertEqual((dir[.posixPermissions] as? NSNumber)?.intValue, 0o700)
        Secrets.set(nil, for: "k")
        XCTAssertNil(Secrets.data("k"))
    }
}
