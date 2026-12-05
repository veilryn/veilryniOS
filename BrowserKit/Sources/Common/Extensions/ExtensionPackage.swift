// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Compression
import CryptoKit
import Foundation

/// Turns a downloaded or picked extension package (Chrome `.crx`, Firefox `.xpi`, or `.zip`) into an unpacked
/// folder WebKit can load, and finds where a store page's package can be downloaded.
public enum ExtensionPackage {
    public enum Failure: LocalizedError {
        case notAPackage, unsupported(String), tooLarge, badPath(String), noManifest

        public var errorDescription: String? {
            switch self {
            case .notAPackage: "This isn't an extension package (.crx, .xpi or .zip)."
            case .unsupported(let what): "This package uses \(what), which Veilryn can't open."
            case .tooLarge: "This package is too large."
            case .badPath(let path): "This package contains an unsafe file path (\(path))."
            case .noManifest: "This package has no manifest.json."
            }
        }
    }

    /// Largest package and largest unpacked total accepted.
    static let maxSize = 200 * 1024 * 1024

    // MARK: Stores

    /// Where to download the extension shown on a Chrome Web Store or Firefox Add-ons page, and its ID there.
    public static func storeSource(for page: URL) -> (id: String, download: URL, store: String)? {
        guard let host = page.host?.lowercased() else { return nil }
        let parts = page.pathComponents.filter { $0 != "/" }
        if host == "chromewebstore.google.com" || host == "chrome.google.com" {
            // chromewebstore.google.com/detail/<name>/<id>, chrome.google.com/webstore/detail/<name>/<id>
            guard let id = parts.last(where: isChromeID) else { return nil }
            let query = "response=redirect&prodversion=137.0&acceptformat=crx2,crx3&x=id%3D\(id)%26uc"
            guard let url = URL(string: "https://clients2.google.com/service/update2/crx?\(query)") else { return nil }
            return (id, url, "Chrome Web Store")
        }
        if host == "addons.mozilla.org" {
            // addons.mozilla.org/<locale>/firefox/addon/<slug>/
            guard let index = parts.firstIndex(of: "addon"), index + 1 < parts.count,
                  parts[...index].contains("firefox") || parts[...index].contains("android") else { return nil }
            let slug = parts[index + 1]
            guard let encoded = slug.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
                  let url = URL(string: "https://addons.mozilla.org/firefox/downloads/latest/\(encoded)/latest.xpi")
            else { return nil }
            return (slug, url, "Firefox Add-ons")
        }
        return nil
    }

    static func isChromeID(_ string: String) -> Bool {
        string.count == 32 && string.allSatisfy { ("a"..."p").contains($0) }
    }

    // MARK: Unpacking

    /// Unpacks `data` into `folder` (which must not exist yet), with the manifest as packaged. Verify an
    /// AMO signature before `adaptManifest`, which rewrites files the signature covers.
    @discardableResult
    public static func unpack(_ data: Data, to folder: URL) throws -> [String: Any] {
        guard data.count <= maxSize else { throw Failure.tooLarge }
        let zip = try zipData(from: data)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try unzip(zip, to: folder)
        let manifest = try JSONSerialization.jsonObject(with: stripBOM((try? Data(contentsOf: folder.appendingPathComponent("manifest.json"))) ?? Data())) as? [String: Any]
        return manifest ?? [:]
    }

    /// Rewrites what WebKit on iOS can't run as written. Call only after signature verification.
    @discardableResult
    public static func adaptManifest(in folder: URL) throws -> [String: Any] {
        try rewriteManifest(in: folder)
    }

    /// The ZIP inside a package: `.crx` files have a header before it, `.xpi` and `.zip` files are ZIPs.
    static func zipData(from data: Data) throws -> Data {
        let bytes = [UInt8](data.prefix(16))
        if bytes.starts(with: [0x50, 0x4B, 0x03, 0x04]) { return data }
        guard bytes.starts(with: Array("Cr24".utf8)), bytes.count >= 12 else { throw Failure.notAPackage }
        let version = data.uint32(at: 4)
        let start: Int
        switch version {
        case 3: start = 12 + Int(data.uint32(at: 8))
        case 2: start = 16 + Int(data.uint32(at: 8)) + Int(data.uint32(at: 12))
        default: throw Failure.unsupported("CRX version \(version)")
        }
        guard start < data.count else { throw Failure.notAPackage }
        return Data(data[(data.startIndex + start)...])
    }

    /// Extracts a ZIP (stored or deflated entries) into `folder`, refusing paths that would leave it.
    static func unzip(_ data: Data, to folder: URL) throws {
        let data = Data(data) // zero-based indices
        // End of central directory: the last "PK\5\6" within the final 64 KiB + 22 bytes.
        let floor = max(0, data.count - 65_557)
        guard data.count >= 22,
              let end = stride(from: data.count - 22, through: floor, by: -1).first(where: { data.uint32(at: $0) == 0x06054B50 })
        else { throw Failure.notAPackage }
        let count = Int(data.uint16(at: end + 10))
        var offset = Int(data.uint32(at: end + 16))
        if count == 0xFFFF || offset == 0xFFFF_FFFF { throw Failure.unsupported("ZIP64") }
        let root = folder.standardizedFileURL.path
        var total = 0
        for _ in 0..<count {
            guard offset + 46 <= data.count, data.uint32(at: offset) == 0x02014B50 else { throw Failure.notAPackage }
            let flags = data.uint16(at: offset + 8)
            let method = data.uint16(at: offset + 10)
            let packed = Int(data.uint32(at: offset + 20))
            let size = Int(data.uint32(at: offset + 24))
            let nameLength = Int(data.uint16(at: offset + 28))
            let extraLength = Int(data.uint16(at: offset + 30))
            let commentLength = Int(data.uint16(at: offset + 32))
            let local = Int(data.uint32(at: offset + 42))
            guard offset + 46 + nameLength <= data.count,
                  let name = String(data: data[(offset + 46)..<(offset + 46 + nameLength)], encoding: .utf8)
            else { throw Failure.notAPackage }
            offset += 46 + nameLength + extraLength + commentLength

            if name.hasPrefix("__MACOSX/") { continue }
            let target = folder.appendingPathComponent(name).standardizedFileURL
            guard !name.hasPrefix("/"), !name.contains("\\"), target.path.hasPrefix(root + "/") else {
                throw Failure.badPath(name)
            }
            if name.hasSuffix("/") {
                try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
                continue
            }
            guard flags & 1 == 0 else { throw Failure.unsupported("encryption") }
            total += size
            guard total <= maxSize else { throw Failure.tooLarge }

            guard local + 30 <= data.count, data.uint32(at: local) == 0x04034B50 else { throw Failure.notAPackage }
            let start = local + 30 + Int(data.uint16(at: local + 26)) + Int(data.uint16(at: local + 28))
            guard start + packed <= data.count else { throw Failure.notAPackage }
            let raw = data[start..<(start + packed)]
            let contents: Data
            switch method {
            case 0: contents = Data(raw)
            case 8: contents = try inflate(Data(raw), size: size)
            default: throw Failure.unsupported("compression method \(method)")
            }
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try contents.write(to: target)
        }
    }

    private static func inflate(_ data: Data, size: Int) throws -> Data {
        if size == 0 { return Data() }
        var output = Data(count: size)
        let written = output.withUnsafeMutableBytes { out in
            data.withUnsafeBytes { input in
                // COMPRESSION_ZLIB is raw DEFLATE, as stored in ZIP entries.
                compression_decode_buffer(out.bindMemory(to: UInt8.self).baseAddress!, size,
                                          input.bindMemory(to: UInt8.self).baseAddress!, data.count,
                                          nil, COMPRESSION_ZLIB)
            }
        }
        guard written == size else { throw Failure.notAPackage }
        return output
    }

    // MARK: Manifest

    /// Rewrites what WebKit on iOS can't run as written: a Manifest V3 `service_worker` background becomes a
    /// background script, which WebKit runs the same way (Safari accepts both), and persistent backgrounds
    /// (Manifest V2's default) become non-persistent, the only kind iOS allows.
    @discardableResult
    static func rewriteManifest(in folder: URL) throws -> [String: Any] {
        let file = folder.appendingPathComponent("manifest.json")
        guard let data = try? Data(contentsOf: file) else { throw Failure.noManifest }
        guard var manifest = try JSONSerialization.jsonObject(with: stripBOM(data)) as? [String: Any] else {
            throw Failure.noManifest
        }
        guard var background = manifest["background"] as? [String: Any] else { return manifest }
        let original = background
        if let worker = background.removeValue(forKey: "service_worker") as? String {
            background["scripts"] = [worker]
        }
        // Manifest V2 backgrounds are persistent unless they say otherwise.
        if background["persistent"] != nil || (manifest["manifest_version"] as? Int ?? 2) < 3 {
            background["persistent"] = false
        }
        if !NSDictionary(dictionary: background).isEqual(to: original) {
            manifest["background"] = background
            try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted]).write(to: file)
        }
        return manifest
    }

    private static func stripBOM(_ data: Data) -> Data {
        data.starts(with: [0xEF, 0xBB, 0xBF]) ? data.dropFirst(3) : data
    }

    // MARK: IDs

    /// A stable ID for an installed extension, usable as a host name (`webkit-extension://<id>/`).
    /// Chrome IDs are kept; a manifest `key` gives the extension's Chrome ID; anything else (a Firefox ID,
    /// a store slug) is hashed into the same 32-letter form.
    public static func extensionID(manifest: [String: Any], sourceID: String?) -> String {
        if let sourceID, isChromeID(sourceID) { return sourceID }
        if let key = manifest["key"] as? String, let der = Data(base64Encoded: key) {
            return chromeStyle(SHA256.hash(data: der))
        }
        let gecko = ((manifest["browser_specific_settings"] ?? manifest["applications"]) as? [String: Any])?["gecko"]
        let name = (gecko as? [String: Any])?["id"] as? String ?? sourceID ?? (manifest["name"] as? String ?? "extension")
        return chromeStyle(SHA256.hash(data: Data(name.utf8)))
    }

    private static func chromeStyle(_ digest: SHA256.Digest) -> String {
        // Chrome's scheme: the first 128 bits, each hex digit 0-f written as a-p.
        String(digest.prefix(16).flatMap { [$0 >> 4, $0 & 0xF] }.map { Character(UnicodeScalar(97 + $0)) })
    }
}

private extension Data {
    func uint16(at offset: Int) -> UInt16 {
        guard offset + 2 <= count else { return 0 }
        let i = startIndex + offset
        return UInt16(self[i]) | UInt16(self[i + 1]) << 8
    }

    func uint32(at offset: Int) -> UInt32 {
        guard offset + 4 <= count else { return 0 }
        return UInt32(uint16(at: offset)) | UInt32(uint16(at: offset + 2)) << 16
    }
}
