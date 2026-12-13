import CryptoKit
import XCTest
@testable import NASBox

@MainActor
final class TransferTests: XCTestCase {
    private var temp: URL!

    override func setUp() async throws {
        temp = FileManager.default.temporaryDirectory.appendingPathComponent("nasbox-transfer-\(UUID().uuidString)")
        for dir in ["Medias/Films", "Donnees", "Dehors"] {
            try FileManager.default.createDirectory(at: temp.appendingPathComponent(dir), withIntermediateDirectories: true)
        }
        try Data("secret".utf8).write(to: temp.appendingPathComponent("Dehors/secret.txt"))
        // A link inside Médias that points outside it must not be followed.
        try FileManager.default.createSymbolicLink(at: temp.appendingPathComponent("Medias/fuite"),
                                                   withDestinationURL: temp.appendingPathComponent("Dehors"))
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: temp) }

    private var config: NASConfig {
        NASConfig.parse("""
        MEDIAS="\(temp.appendingPathComponent("Medias").path)"
        DONNEES="\(temp.appendingPathComponent("Donnees").path)"
        SAUVEGARDE="\(temp.appendingPathComponent("Sauvegarde").path)"
        """)
    }

    func testPathsStayInside() throws {
        XCTAssertNoThrow(try FileArea.resolve("MEDIAS/Films", config: config))
        for bad in ["MEDIAS/../Dehors/secret.txt", "SAUVEGARDE/Copies", "AUTRE/x", "", "MEDIAS/fuite/secret.txt",
                    "MEDIAS/Films/../../Dehors"] {
            XCTAssertThrowsError(try FileArea.resolve(bad, config: config), bad)
        }
        XCTAssertThrowsError(try FileArea.prepareUpload("MEDIAS/fuite/nouveau.txt", size: 1, config: config))
        XCTAssertEqual(FileArea.uniqueURL(temp.appendingPathComponent("Medias/Films")).lastPathComponent, "Films 2")
    }

    func testChunkBinding() throws {
        let key = SymmetricKey(size: .bits256), id = UUID()
        let frame = try ChunkStream.seal(Data("abc".utf8), id: id, index: 3, key: key)
        let body = frame.dropFirst(5)
        XCTAssertEqual(try ChunkStream.open(Data(body), id: id, index: 3, key: key), Data("abc".utf8))
        XCTAssertThrowsError(try ChunkStream.open(Data(body), id: id, index: 4, key: key), "out of order")
        XCTAssertThrowsError(try ChunkStream.open(Data(body), id: UUID(), index: 3, key: key), "other transfer")
    }

    func testUploadListDownloadOverLoopback() async throws {
        let port: UInt16 = 47_897
        let server = RemoteServer(port: port, keyAccount: "test-household-transfer")
        let config = self.config
        server.config = { config }
        server.start(advertise: false)
        defer { server.stop(); Secrets.set(nil, for: "test-household-transfer") }
        for _ in 0..<50 where !server.listening { try await Task.sleep(for: .milliseconds(50)) }
        let client = RemoteClient(port: port)
        client.unpair()
        defer { client.unpair() }
        server.openPairing()
        try await client.pair(endpoint: nil, host: "127.0.0.1", code: server.pairingCode!)

        // 2.5 MiB of random bytes: several chunks, the last one partial.
        let source = temp.appendingPathComponent("source.bin")
        let bytes = Data((0..<(5 << 19)).map { _ in UInt8.random(in: 0...255) })
        try bytes.write(to: source)

        try await client.makeFolder("MEDIAS/Films/Nouveau")
        let saved = try await client.upload(source, to: "MEDIAS/Films/Nouveau/film.bin") { _ in }
        XCTAssertEqual(saved, "film.bin")
        let again = try await client.upload(source, to: "MEDIAS/Films/Nouveau/film.bin") { _ in }
        XCTAssertEqual(again, "film 2.bin", "an existing file is never overwritten")
        XCTAssertEqual(try Data(contentsOf: temp.appendingPathComponent("Medias/Films/Nouveau/film.bin")), bytes)

        let listing = try await client.list("MEDIAS/Films/Nouveau")
        XCTAssertEqual(listing.map(\.name), ["film 2.bin", "film.bin"])
        XCTAssertEqual(listing.first?.size, Int64(bytes.count))

        let back = temp.appendingPathComponent("back.bin")
        try await client.download("MEDIAS/Films/Nouveau/film.bin", to: back) { _ in }
        XCTAssertEqual(try Data(contentsOf: back), bytes)

        // Outside the allowed folders: refused, and nothing leaks.
        do {
            try await client.download("MEDIAS/fuite/secret.txt", to: temp.appendingPathComponent("vol.txt")) { _ in }
            XCTFail("a link leading outside must be refused")
        } catch {}
        XCTAssertFalse(FileManager.default.fileExists(atPath: temp.appendingPathComponent("vol.txt").path))
        do {
            _ = try await client.upload(source, to: "MEDIAS/../Dehors/x.bin") { _ in }
            XCTFail("'..' must be refused")
        } catch {}
        XCTAssertFalse(FileManager.default.fileExists(atPath: temp.appendingPathComponent("Dehors/x.bin").path))
    }

    func testAppIsZippedWithItsLinksAndPermissions() async throws {
        let port: UInt16 = 47_895
        let server = RemoteServer(port: port, keyAccount: "test-household-app")
        let config = self.config
        server.config = { config }
        server.start(advertise: false)
        defer { server.stop(); Secrets.set(nil, for: "test-household-app") }
        for _ in 0..<50 where !server.listening { try await Task.sleep(for: .milliseconds(50)) }
        let client = RemoteClient(port: port)
        client.unpair()
        defer { client.unpair() }
        server.openPairing()
        try await client.pair(endpoint: nil, host: "127.0.0.1", code: server.pairingCode!)

        let app = temp.appendingPathComponent("Essai.app/Contents/MacOS")
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        let exe = app.appendingPathComponent("Essai")
        try Data("#!/bin/sh\necho ok\n".utf8).write(to: exe)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: exe.path)
        try FileManager.default.createSymbolicLink(atPath: app.appendingPathComponent("lien").path, withDestinationPath: "Essai")

        let transfers = Transfers(client: client)
        transfers.upload([temp.appendingPathComponent("Essai.app")], into: "DONNEES")
        for _ in 0..<100 where transfers.active { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertEqual(transfers.items.first?.state, .done("Essai.app.zip"))

        let out = temp.appendingPathComponent("deballe")
        XCTAssertTrue(Shell.run("/usr/bin/ditto", ["-x", "-k", temp.appendingPathComponent("Donnees/Essai.app.zip").path, out.path]).ok)
        let back = out.appendingPathComponent("Essai.app/Contents/MacOS")
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: back.appendingPathComponent("Essai").path))
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: back.appendingPathComponent("lien").path), "Essai")

        // And back: an app on the NAS arrives unzipped, still runnable. Listed as an app, not a folder.
        try FileManager.default.copyItem(at: temp.appendingPathComponent("Essai.app"),
                                         to: temp.appendingPathComponent("Medias/Jeu.app"))
        let listed = try await client.list("MEDIAS").first { $0.name == "Jeu.app" }
        XCTAssertEqual(listed?.isPackage, true)
        transfers.download("MEDIAS/Jeu.app", name: "Jeu.app", size: 0)
        for _ in 0..<100 where transfers.active { try await Task.sleep(for: .milliseconds(100)) }
        let got = try XCTUnwrap(transfers.items.last)
        XCTAssertEqual(got.state, .done(got.local.lastPathComponent))
        let exe2 = got.local.appendingPathComponent("Contents/MacOS/Essai")
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: exe2.path))
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(
            atPath: got.local.appendingPathComponent("Contents/MacOS/lien").path), "Essai")
        try? FileManager.default.removeItem(at: got.local)
    }

    func testDisksShowExternalVolumesOnly() throws {
        let names = try FileArea.list("DISQUES", config: config).map(\.name)
        XCTAssertFalse(names.contains("Macintosh HD"), "the Mac's own disk is never offered")
        XCTAssertThrowsError(try FileArea.makeFolder("DISQUES/Nouveau", config: config), "no folder in /Volumes itself")
        XCTAssertThrowsError(try FileArea.resolve("DISQUES/Macintosh HD/Users", config: config))
        // Backups: readable, never writable, even when reached through the disk that holds them.
        let backup = temp.appendingPathComponent("Sauvegarde/Copies")
        try FileManager.default.createDirectory(at: backup, withIntermediateDirectories: true)
        XCTAssertThrowsError(try FileArea.checkWritable("DISQUES/x/y/z", url: backup.appendingPathComponent("f"), config: config))
        XCTAssertNoThrow(try FileArea.checkWritable("MEDIAS/Films/f", url: temp.appendingPathComponent("Medias/Films/f"), config: config))
    }

    func testVersions() {
        XCTAssertTrue(Updater.isNewer("2.10.0", than: "2.9.3"))
        XCTAssertTrue(Updater.isNewer("2.1", than: "2.0.9"))
        XCTAssertFalse(Updater.isNewer("2.1.0", than: "2.1"))
        XCTAssertFalse(Updater.isNewer("2.0.2", than: "2.1.0"))
    }
}
