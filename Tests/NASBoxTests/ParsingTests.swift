import XCTest
@testable import NASBox

final class ParsingTests: XCTestCase {
    func testPmset() {
        let out = """
        System-wide power settings:
        Currently in use:
         standby              0
         Sleep On Power Button 1
         autorestart          1
         sleep                0 (sleep prevented by screensharingd, caffeinate, powerd)
         womp                 1
        """
        let s = Power.parse(out)
        XCTAssertEqual(s["sleep"], "0")
        XCTAssertEqual(s["Sleep On Power Button"], "1")
        XCTAssertTrue(Power.isServerReady(s))
        XCTAssertFalse(Power.isServerReady(["sleep": "1", "autorestart": "1", "womp": "1"]))
    }

    func testSharingJSON() {
        let json = #"{"Public":{"path":"\/Users\/x\/Public","smb_guest_access":1,"smb_name":"Dossier public","smb_read_only":0,"smb_shared":1}}"#
        let shares = Sharing.parse(json)
        XCTAssertEqual(shares, [SharePoint(name: "Dossier public", path: "/Users/x/Public", guest: true, readOnly: false, shared: true)])
        XCTAssertEqual(Sharing.parse("garbage"), [])
    }

    func testPhysicalDisk() {
        XCTAssertEqual(Disks.wholeDisk("disk4s2"), "disk4")
        XCTAssertEqual(Disks.physicalDisk(fromInfo: ["APFSPhysicalStores": [["APFSPhysicalStore": "disk6s2"]],
                                                     "ParentWholeDisk": "disk7"]), "disk6")
        XCTAssertEqual(Disks.physicalDisk(fromInfo: ["ParentWholeDisk": "disk5"]), "disk5")
        XCTAssertTrue(Disks.isAsleep("Device is in STANDBY mode, exit(2)"))
        XCTAssertFalse(Disks.isAsleep("SMART overall-health self-assessment test result: PASSED"))
    }

    func testSmart() {
        XCTAssertEqual(Disks.parseSmart("SMART overall-health self-assessment test result: PASSED"), .passed)
        XCTAssertEqual(Disks.parseSmart("SMART overall-health self-assessment test result: FAILED!"), .failed)
        XCTAssertEqual(Disks.parseSmart("Unknown USB bridge"), .unavailable)
    }

    func testConfig() {
        let c = NASConfig.parse("""
        # commentaire
        MEDIAS="/Volumes/Films"
        DONNEES="/Volumes/NAS-Donnees"
        A_SAUVEGARDER=("$DONNEES/Photos")
        """)
        XCTAssertEqual(c.role("MEDIAS").path, "/Volumes/Films")
        XCTAssertEqual(c.role("MEDIAS").name, "Films")
        XCTAssertEqual(c.role("SAUVEGARDE").path, "/Volumes/NAS-Sauvegarde")
        XCTAssertFalse(NASConfig.isMounted("/Volumes/Nexiste-pas"))
    }

    func testScriptStatus() {
        let s = ScriptStatus.decode(Data(#"{"date":"2026-12-08T03:36:05Z","ok":true,"message":"29 copies"}"#.utf8))
        XCTAssertEqual(s?.ok, true)
        XCTAssertEqual(s?.message, "29 copies")
        XCTAssertNil(ScriptStatus.decode(Data("{}".utf8)))
    }

    func testShellQuote() {
        XCTAssertEqual(Shell.quote("a'b"), #"'a'\''b'"#)
        XCTAssertEqual(Shell.appleScriptString(#"say "hi" \"#), #""say \"hi\" \\""#)
    }
}
