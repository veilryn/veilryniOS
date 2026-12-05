// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import CryptoKit
import Foundation
import Security
import os

// The CMS decoder lives in Security.framework on iOS, but Apple never published its C header there
// (the functions are exported and Safari uses them). These declarations mirror macOS's `CMSDecoder.h`
// (macOS 10.5+, verified 2026-12-04); signature and calling convention are ABI-stable.
private typealias CMSDecoderRef = OpaquePointer
@_silgen_name("CMSDecoderCreate") private func CMSDecoderCreate(_ decoder: UnsafeMutablePointer<CMSDecoderRef?>) -> OSStatus
@_silgen_name("CMSDecoderSetDetachedContent") private func CMSDecoderSetDetachedContent(_ decoder: CMSDecoderRef, _ content: CFData) -> OSStatus
@_silgen_name("CMSDecoderUpdateMessage") private func CMSDecoderUpdateMessage(_ decoder: CMSDecoderRef, _ bytes: UnsafeRawPointer, _ length: Int) -> OSStatus
@_silgen_name("CMSDecoderFinalizeMessage") private func CMSDecoderFinalizeMessage(_ decoder: CMSDecoderRef) -> OSStatus
@_silgen_name("CMSDecoderCopyAllCerts") private func CMSDecoderCopyAllCerts(_ decoder: CMSDecoderRef, _ certs: UnsafeMutablePointer<CFArray?>) -> OSStatus
@_silgen_name("CMSDecoderCopySignerStatus") private func CMSDecoderCopySignerStatus(_ decoder: CMSDecoderRef, _ signerIndex: Int, _ policy: CFTypeRef?, _ evaluate: Bool, _ status: UnsafeMutablePointer<UInt32>?, _ trust: UnsafeMutablePointer<SecTrust?>?, _ verifyResult: UnsafeMutablePointer<OSStatus>?) -> OSStatus
private let kCMSSignerValid: UInt32 = 1

/// Verifies that an installed package came from Mozilla's add-on signing service, as Firefox does for store
/// installs: a CMS detached signature (`META-INF/mozilla.rsa`) over `META-INF/mozilla.sf`, whose digests cover
/// `META-INF/manifest.mf`, whose digests cover every file in the package. Only the signer intermediate is
/// trusted (pinned by fingerprint); chrome store packages are unsigned and are exempted by source.
///
/// The manifest's digests, JAR parsing and verification order follow Firefox's XPIInstall; this implementation
/// is Veilryn's own, written from the JAR specification.
public enum StoreSignatures {
    private static let log = os.Logger(subsystem: "io.github.veilryn.Veilryn", category: "extensions")

    public enum Failure: LocalizedError, Equatable {
        case notSigned, badSignature(String), digestMismatch(String), untrustedSigner

        public var errorDescription: String? {
            switch self {
            case .notSigned: "The package has no Mozilla signature."
            case .badSignature(let why): "The package's signature is invalid (\(why))."
            case .digestMismatch(let what): "\(what) doesn't match its signed digest."
            case .untrustedSigner: "The package wasn't signed by Mozilla's add-on service."
            }
        }
    }

    /// SHA-256 (certificate DER) of the pinned AMO production signing CA (`signingca1.addons.mozilla.org`).
    static let pinnedIntermediateFingerprint = "16761bc97f84d14efb888f36fc923a971865ae001c9288fc4fa47212955bf4a2"

    /// Packages from this store keep their Mozilla signature; from others the store itself is trusted.
    public static func mozillaSigned(storeID: String) -> Bool {
        storeID.caseInsensitiveCompare("addons.mozilla.org") == .orderedSame
    }

    /// Checks a freshly unpacked package folder in place. Call before offering the install.
    public static func verify(folder: URL, storeID: String?) throws {
        guard mozillaSigned(storeID: storeID ?? "") else { return }
        let metaInf = folder.appendingPathComponent("META-INF", isDirectory: true)
        guard let sfData = try? Data(contentsOf: metaInf.appendingPathComponent("mozilla.sf")),
              let sf = String(data: sfData, encoding: .utf8),
              let rsa = try? Data(contentsOf: metaInf.appendingPathComponent("mozilla.rsa"))
        else { throw Failure.notSigned }

        // The signature covers mozilla.sf; mozilla.sf digests cover manifest.mf; manifest.mf digests cover the files.
        let certs = try verifyCMSSignature(signature: rsa, content: sfData)
        // The signer and its AMO intermediate both ride in the package; one of them must match the pin.
        guard certs.contains(where: matchesPin) else {
            throw Failure.untrustedSigner
        }

        guard let mfData = try? Data(contentsOf: metaInf.appendingPathComponent("manifest.mf")),
              let manifest = String(data: mfData, encoding: .utf8)
        else { throw Failure.badSignature("manifest.mf missing") }

        // mozilla.sf's whole-manifest digest ties the (signed) sf to these exact manifest.mf bytes.
        guard let manifestDigest = sfLine(sf, key: "SHA256-Digest-Manifest"),
              let digestBytes = Data(base64Encoded: manifestDigest.trimmingCharacters(in: .whitespaces)),
              digestBytes == Self.sha256(mfData)
        else { throw Failure.badSignature("manifest.mf digest doesn't match mozilla.sf") }

        let entries = jarSections(manifest).filter { !$0.name.hasPrefix("META-INF/") }
        guard !entries.isEmpty else { throw Failure.badSignature("manifest.mf lists no files") }
        for entry in entries {
            let file = folder.appendingPathComponent(entry.name)
            guard let data = try? Data(contentsOf: file),
                  let listed = digest(section: manifest, entry: entry.name),
                  let listedBytes = Data(base64Encoded: listed),
                  listedBytes == Self.sha256(data)
            else { throw Failure.digestMismatch(entry.name) }
        }
        log.notice("AMO signature verified for \(folder.lastPathComponent, privacy: .public)")
    }

    // MARK: CMS

    /// Verifies a CMS detached signature over `content` and returns all embedded certificates
    /// (signer first, then the chain), after checking the signature is valid.
    static func verifyCMSSignature(signature: Data, content: Data) throws -> [SecCertificate] {
        var decoder: CMSDecoderRef?
        guard CMSDecoderCreate(&decoder) == errSecSuccess, let decoder else {
            throw Failure.badSignature("CMS decoder unavailable")
        }
        guard CMSDecoderSetDetachedContent(decoder, content as CFData) == errSecSuccess else {
            throw Failure.badSignature("detached content rejected")
        }
        let ok: OSStatus = signature.withUnsafeBytes { raw in
            CMSDecoderUpdateMessage(decoder, raw.baseAddress ?? UnsafeRawPointer(bitPattern: 1)!, signature.count)
        }
        guard ok == errSecSuccess, CMSDecoderFinalizeMessage(decoder) == errSecSuccess else {
            throw Failure.badSignature("malformed signature")
        }
        var status: UInt32 = 0
        // A nil policy is a parameter error; basic X.509 is enough because we pin the signer ourselves.
        guard CMSDecoderCopySignerStatus(decoder, 0, SecPolicyCreateBasicX509(), false, &status, nil, nil) == errSecSuccess,
              status == kCMSSignerValid
        else { throw Failure.badSignature("signature check failed") }
        var certsCF: CFArray?
        guard CMSDecoderCopyAllCerts(decoder, &certsCF) == errSecSuccess, let certsCF else {
            throw Failure.badSignature("no certificates")
        }
        let certs = (certsCF as NSArray).compactMap { $0 as! SecCertificate }
        guard !certs.isEmpty else { throw Failure.badSignature("no certificates") }
        return certs
    }

    /// Loads the pinned AMO signing CA shipped with the app.
    static func pinnedCertificate() -> SecCertificate? {
        guard let url = Bundle.module.url(forResource: "amo-signing-ca", withExtension: "pem", subdirectory: "Signatures"),
              let pem = try? Data(contentsOf: url),
              let pemString = String(data: pem, encoding: .utf8),
              let range = pemString.range(of: "-----BEGIN CERTIFICATE-----\n.*?-----END CERTIFICATE-----", options: .regularExpression)
        else { return nil }
        let base64 = pemString[range]
            .replacingOccurrences(of: "-----BEGIN CERTIFICATE-----", with: "")
            .replacingOccurrences(of: "-----END CERTIFICATE-----", with: "")
            .split(separator: "\n").joined()
        guard let der = Data(base64Encoded: base64, options: .ignoreUnknownCharacters) else { return nil }
        return SecCertificateCreateWithData(nil, der as CFData)
    }

    /// Confirms a certificate's SHA-256 DER fingerprint equals the pinned AMO CA's.
    static func matchesPin(_ certificate: SecCertificate) -> Bool {
        let der = SecCertificateCopyData(certificate) as Data
        return Self.digest("SHA-256", of: der) == pinnedIntermediateFingerprint
    }

    // MARK: JAR manifest

    /// The value of a top-level key in mozilla.sf's main section.
    static func sfLine(_ sf: String, key: String) -> String? {
        for rawLine in sf.split(separator: "\n", omittingEmptySubsequences: true) {
            let line = rawLine.hasSuffix("\r") ? String(rawLine.dropLast()) : String(rawLine)
            if line.hasPrefix("\(key): ") { return String(line.dropFirst(key.count + 2)) }
        }
        return nil
    }

    /// The digest a JAR manifest section declares for `entry` (SHA-256, as Firefox verifies).
    static func digest(section body: String, entry name: String) -> String? {
        for section in jarSections(body) where section.name == name {
            // JAR spellings: "SHA-256-Digest" (spec) and "SHA256-Digest" (Firefox's writer).
            for (key, value) in section.attributes where key == "SHA-256-Digest" || key == "SHA256-Digest" {
                return value
            }
        }
        return nil
    }

    static func digest(_ algorithm: String, of data: Data) -> String {
        sha256(data).map { String(format: "%02x", $0) }.joined()
    }

    static func sha256(_ data: Data) -> Data {
        Data(SHA256.hash(data: data))
    }

    struct Section {
        let name: String
        let attributes: [(key: String, value: String)]
    }

    /// Parses JAR manifest sections ("Name: x", then "Key: v" lines, 72-byte continuations folded).
    static func jarSections(_ body: String) -> [Section] {
        var sections: [Section] = []
        var currentName: String?
        var current: [(String, String)] = []
        // Byte-level line scan (immune to how split treats CR pairs), then fold continuations
        // (lines after the first, beginning with a space) into logical lines.
        var logical: [String] = []
        var line = ""
        for byte in body.utf8 {
            switch byte {
            case UInt8(ascii: "\r"):
                break
            case UInt8(ascii: "\n"):
                if line.hasPrefix(" "), !logical.isEmpty {
                    logical[logical.count - 1] += line.dropFirst()
                } else if !line.isEmpty {
                    logical.append(line)
                }
                line = ""
            default:
                line.unicodeScalars.append(UnicodeScalar(byte))
            }
        }
        if line.hasPrefix(" "), !logical.isEmpty {
            logical[logical.count - 1] += line.dropFirst()
        } else if !line.isEmpty {
            logical.append(line)
        }
        for line in logical {
            guard let colon = line.firstIndex(of: ":"), line[line.index(after: colon)] == " " else { continue }
            let key = String(line[..<colon])
            let value = String(line[line.index(colon, offsetBy: 2)...])
            if key == "Name" {
                if let previous = currentName { sections.append(Section(name: previous, attributes: current)) }
                currentName = value
                current = []
            } else if currentName != nil {
                current.append((key, value))
            }
        }
        if let last = currentName { sections.append(Section(name: last, attributes: current)) }
        return sections
    }
}
