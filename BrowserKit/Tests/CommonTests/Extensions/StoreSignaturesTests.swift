// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import XCTest
@testable import Common

final class StoreSignaturesTests: XCTestCase {
    /// The real `ublock-origin.xpi` downloaded from addons.mozilla.org on 2026-12-04, with its AMO
    /// signature (`META-INF/mozilla.rsa` over `mozilla.sf` over `manifest.mf`) intact.
    private var xpi: URL! { Bundle.module.url(forResource: "ublock-origin", withExtension: "xpi") }

    private func unpack(_ modification: ((String) -> String)? = nil) throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("sig-fixture-\(UUID().uuidString)", isDirectory: true)
        let data = try Data(contentsOf: xpi)
        _ = try ExtensionPackage.unpack(data, to: folder)
        if let modification, let mf = try? String(contentsOf: folder.appendingPathComponent("META-INF/manifest.mf"), encoding: .utf8) {
            try modification(mf).write(to: folder.appendingPathComponent("META-INF/manifest.mf"), atomically: true, encoding: .utf8)
        }
        return folder
    }

    func testVerifiesRealAMOSignature() throws {
        let folder = try unpack()
        defer { try? FileManager.default.removeItem(at: folder) }
        XCTAssertNoThrow(try StoreSignatures.verify(folder: folder, storeID: "addons.mozilla.org"))
    }

    func testRejectsTamperedFile() throws {
        let folder = try unpack()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("manifest.json")
        try Data(Data(contentsOf: file) + Data(" ".utf8)).write(to: file)
        XCTAssertThrowsError(try StoreSignatures.verify(folder: folder, storeID: "addons.mozilla.org")) { error in
            XCTAssertEqual(error as? StoreSignatures.Failure, .digestMismatch("manifest.json"))
        }
    }

    func testRejectsTamperedManifest() throws {
        // Editing manifest.mf breaks mozilla.sf's digest of it, which the signature covers.
        let folder = try unpack { $0.replacingOccurrences(of: "SHA256-Digest:", with: "SHA256-Diges:") }
        defer { try? FileManager.default.removeItem(at: folder) }
        XCTAssertThrowsError(try StoreSignatures.verify(folder: folder, storeID: "addons.mozilla.org"))
    }

    func testNonAMOStoreIsExempt() throws {
        let folder = try unpack()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("manifest.json")
        try Data(Data(contentsOf: file) + Data(" ".utf8)).write(to: file)
        XCTAssertNoThrow(try StoreSignatures.verify(folder: folder, storeID: "chromewebstore.google.com"))
    }

    func testMissingSignatureFails() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("sig-empty-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        XCTAssertThrowsError(try StoreSignatures.verify(folder: folder, storeID: "addons.mozilla.org")) { error in
            XCTAssertEqual(error as? StoreSignatures.Failure, .notSigned)
        }
    }

    func testJARSectionParsingContinuations() {
        let body = "Name: a/b.js\r\nSHA-256-Digest: ABCDEF\r\n continued-value\r\n\r\nName: c.js\r\nSHA-256-Digest: ff00\r\n"
        let sections = StoreSignatures.jarSections(body)
        XCTAssertEqual(sections.count, 2)
        XCTAssertEqual(sections[0].name, "a/b.js")
        XCTAssertEqual(sections[0].attributes.first?.value, "ABCDEFcontinued-value")
        XCTAssertEqual(sections[1].name, "c.js")
    }
}
