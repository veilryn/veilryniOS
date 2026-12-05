// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import XCTest
@testable import Common

final class ExtensionPackageTests: XCTestCase {
    // ZIP (deflated) with manifest.json (MV3 service worker, Firefox ID), js/a.js and sw.js.
    private let good = "UEsDBBQAAAAIAHmBhF2ZOo1degAAAKAAAAANAAAAbWFuaWZlc3QuanNvbkWMsQ7CMAxEf6XyjCohNiY+gj0Kxo1MSFzZoUGq8u8kXdju7t3dDslnXsiK20iNJcN1upwmyD5Rl3CHbv4IzsM/PMag8snPHu1gpBsjuSoaSUfL6vwyaKOqUjt3thLywuiMSuEc7FgGwiiH4nEF5UZfn9Y3zSgJWms/UEsDBBQAAAAAAAAAIQAAAAAAAAAAAAAAAAADAAAAanMvUEsDBBQAAAAIAHmBhF1Mph2VHAAAAFIDAAAHAAAAanMvYS5qc0vOzyvOz0nVy8lP11BPVNe0Th4VGBUYFSBfAABQSwMEFAAAAAgAeYGEXX6olZ4FAAAAAwAAAAUAAABzdy5qc6uwNQQAUEsBAhQDFAAAAAgAeYGEXZk6jV16AAAAoAAAAA0AAAAAAAAAAAAAAIABAAAAAG1hbmlmZXN0Lmpzb25QSwECFAMUAAAAAAAAACEAAAAAAAAAAAAAAAAAAwAAAAAAAAAAAAAAgAGlAAAAanMvUEsBAhQDFAAAAAgAeYGEXUymHZUcAAAAUgMAAAcAAAAAAAAAAAAAAIABxgAAAGpzL2EuanNQSwECFAMUAAAACAB5gYRdfqiVngUAAAADAAAABQAAAAAAAAAAAAAAgAEHAQAAc3cuanNQSwUGAAAAAAQABADUAAAALwEAAAAA"
    // The same ZIP behind a CRX3 header.
    private let crx = "Q3IyNAMAAAAFAAAASEVBRFJQSwMEFAAAAAgAeYGEXZk6jV16AAAAoAAAAA0AAABtYW5pZmVzdC5qc29uRYyxDsIwDER/pfKMKiE2Jj6CPQrGjUxIXNmhQary7yRd2O7u3d0OyWdeyIrbSI0lw3W6nCbIPlGXcIdu/gjOwz88xqDyyc8e7WCkGyO5KhpJR8vq/DJoo6pSO3e2EvLC6IxK4RzsWAbCKIficQXlRl+f1jfNKAlaaz9QSwMEFAAAAAAAAAAhAAAAAAAAAAAAAAAAAAMAAABqcy9QSwMEFAAAAAgAeYGEXUymHZUcAAAAUgMAAAcAAABqcy9hLmpzS87PK87PSdXLyU/XUE9U17ROHhUYFRgVIF8AAFBLAwQUAAAACAB5gYRdfqiVngUAAAADAAAABQAAAHN3Lmpzq7A1BABQSwECFAMUAAAACAB5gYRdmTqNXXoAAACgAAAADQAAAAAAAAAAAAAAgAEAAAAAbWFuaWZlc3QuanNvblBLAQIUAxQAAAAAAAAAIQAAAAAAAAAAAAAAAAADAAAAAAAAAAAAAACAAaUAAABqcy9QSwECFAMUAAAACAB5gYRdTKYdlRwAAABSAwAABwAAAAAAAAAAAAAAgAHGAAAAanMvYS5qc1BLAQIUAxQAAAAIAHmBhF1+qJWeBQAAAAMAAAAFAAAAAAAAAAAAAACAAQcBAABzdy5qc1BLBQYAAAAABAAEANQAAAAvAQAAAAA="
    // A ZIP with an entry named "../evil.js".
    private let evil = "UEsDBBQAAAAIAHmBhF1Dv6ajBAAAAAIAAAANAAAAbWFuaWZlc3QuanNvbquuBQBQSwMEFAAAAAgAeYGEXYMW3IwDAAAAAQAAAAoAAAAuLi9ldmlsLmpzqwAAUEsBAhQDFAAAAAgAeYGEXUO/pqMEAAAAAgAAAA0AAAAAAAAAAAAAAIABAAAAAG1hbmlmZXN0Lmpzb25QSwECFAMUAAAACAB5gYRdgxbcjAMAAAABAAAACgAAAAAAAAAAAAAAgAEvAAAALi4vZXZpbC5qc1BLBQYAAAAAAgACAHMAAABaAAAAAAA="

    private var folder: URL!

    override func setUp() {
        super.setUp()
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder.deletingLastPathComponent().appendingPathComponent("evil.js"))
        try? FileManager.default.removeItem(at: folder)
        super.tearDown()
    }

    private func checkUnpacked(_ manifest: [String: Any]) throws {
        let a = try String(contentsOf: folder.appendingPathComponent("js/a.js"), encoding: .utf8)
        XCTAssertEqual(a, String(repeating: "console.log('a');", count: 50))
        XCTAssertEqual(try String(contentsOf: folder.appendingPathComponent("sw.js"), encoding: .utf8), "x=1")
        let background = manifest["background"] as? [String: Any]
        XCTAssertEqual(background?["scripts"] as? [String], ["sw.js"])
        XCTAssertNil(background?["service_worker"])
        // The rewrite is on disk too.
        let saved = try JSONSerialization.jsonObject(with: Data(contentsOf: folder.appendingPathComponent("manifest.json")))
        XCTAssertNotNil(((saved as? [String: Any])?["background"] as? [String: Any])?["scripts"])
    }

    func testUnpacksZip() throws {
        _ = try ExtensionPackage.unpack(Data(base64Encoded: good)!, to: folder)
        try checkUnpacked(try ExtensionPackage.adaptManifest(in: folder))
    }

    func testUnpacksCRX3() throws {
        _ = try ExtensionPackage.unpack(Data(base64Encoded: crx)!, to: folder)
        try checkUnpacked(try ExtensionPackage.adaptManifest(in: folder))
    }

    func testRefusesPathOutsideFolder() {
        XCTAssertThrowsError(try ExtensionPackage.unpack(Data(base64Encoded: evil)!, to: folder))
        XCTAssertFalse(FileManager.default.fileExists(
            atPath: folder.deletingLastPathComponent().appendingPathComponent("evil.js").path))
    }

    func testRefusesNonPackage() {
        XCTAssertThrowsError(try ExtensionPackage.unpack(Data("hello".utf8), to: folder))
    }

    func testPersistentBackgroundBecomesNonPersistent() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let manifest: [String: Any] = ["manifest_version": 2, "background": ["page": "bg.html"]]
        try JSONSerialization.data(withJSONObject: manifest).write(to: folder.appendingPathComponent("manifest.json"))
        let rewritten = try ExtensionPackage.rewriteManifest(in: folder)
        XCTAssertEqual((rewritten["background"] as? [String: Any])?["persistent"] as? Bool, false)
    }

    func testExtensionIDs() {
        let chrome = "cjpalhdlnbpafiamejdnhcphjbkeiagm"
        XCTAssertEqual(ExtensionPackage.extensionID(manifest: [:], sourceID: chrome), chrome)
        let firefox = ExtensionPackage.extensionID(
            manifest: ["browser_specific_settings": ["gecko": ["id": "uBlock0@raymondhill.net"]]], sourceID: "ublock-origin")
        XCTAssertTrue(ExtensionPackage.isChromeID(firefox))
        // The same Firefox ID whether installed from the store or from a file.
        XCTAssertEqual(firefox, ExtensionPackage.extensionID(
            manifest: ["applications": ["gecko": ["id": "uBlock0@raymondhill.net"]]], sourceID: nil))
    }

    func testStoreSources() {
        let chrome = ExtensionPackage.storeSource(for: URL(
            string: "https://chromewebstore.google.com/detail/ublock-origin-lite/ddkjiahejlhfcafbddmgiahcphecmpfh?hl=en")!)
        XCTAssertEqual(chrome?.id, "ddkjiahejlhfcafbddmgiahcphecmpfh")
        XCTAssertEqual(chrome?.download.host, "clients2.google.com")
        let firefox = ExtensionPackage.storeSource(for: URL(
            string: "https://addons.mozilla.org/en-US/firefox/addon/darkreader/")!)
        XCTAssertEqual(firefox?.id, "darkreader")
        XCTAssertEqual(firefox?.download.absoluteString,
                       "https://addons.mozilla.org/firefox/downloads/latest/darkreader/latest.xpi")
        XCTAssertNil(ExtensionPackage.storeSource(for: URL(string: "https://chromewebstore.google.com/")!))
        XCTAssertNil(ExtensionPackage.storeSource(for: URL(string: "https://example.com/addon/x")!))
    }
}
