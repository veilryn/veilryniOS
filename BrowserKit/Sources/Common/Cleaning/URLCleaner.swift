// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Foundation

/// Clear Tracking Parameters ("clean links"): a Swift port of Veilryn desktop's
/// `privacy/core/src/urlclean.rs`, which ports the query cleaning of ClearURLs
/// (LGPL-3.0; the catalog and licence are in CleaningResources/).
///
/// Only the query string is cleaned. Fragments, paths and parameters that
/// aren't tracking parameters stay exactly as they were. Signed, auth and
/// payment URLs are left whole, because removing anything from them can break
/// them.
public enum URLCleaner {
    /// The user's switch (on by default, as on desktop).
    public static var isOn: Bool {
        get { UserDefaults.standard.object(forKey: "veilryn.cleanlinks.on") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "veilryn.cleanlinks.on") }
    }

    public struct Result: Equatable {
        /// The cleaned address, or nil when nothing changes.
        public let url: URL?
        /// The parameter names that were removed.
        public let removed: [String]
    }

    private struct Provider {
        let urlPattern: NSRegularExpression
        let exceptions: [NSRegularExpression]
        let rules: [NSRegularExpression]
    }

    /// Parameter names that make a URL off limits (lowercase, exact).
    private static let protectedNames: Set<String> = [
        "signature", "sig", "hmac", "token", "access_token", "id_token", "refresh_token", "auth",
        "authorization", "code", "state", "nonce", "ticket", "otp", "sessionid", "session_id",
        "session_token", "expires", "policy", "key-pair-id", "response-content-disposition",
        "response-content-type", "download", "dl", "payment_intent", "payment_intent_client_secret",
        "setup_intent", "checkout_session_id", "payerid", "paymentid", "payment_id", "token_ws",
        // Azure shared access signatures.
        "sv", "se", "sp", "sr", "st", "skoid", "sktid",
    ]
    private static let protectedPrefixes = ["x-amz-", "x-goog-", "x-ms-", "oauth_", "saml"]
    /// Auth and payment endpoints (path, lowercase).
    private static let protectedPaths = [
        "/oauth", "/authorize", "/callback", "/saml", "/sso", "/checkout", "/payment", "/pay/", "/login", "/signin",
    ]

    private static let providers: [Provider] = loadProviders()

    private static func loadProviders() -> [Provider] {
        guard let url = Bundle.module.url(forResource: "clearurls-rules", withExtension: "json", subdirectory: "CleaningResources"),
              let data = try? Data(contentsOf: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let map = root["providers"] as? [String: [String: Any]]
        else { return [] }
        var out: [Provider] = []
        for p in map.values {
            // A provider whose own pattern doesn't compile is skipped whole.
            guard let pattern = (p["urlPattern"] as? String).flatMap(compile) else { continue }
            let exceptions = strings(p["exceptions"]).compactMap(compile)
            let rules = (strings(p["rules"]) + strings(p["referralMarketing"])).compactMap { compile("^\($0)$") }
            out.append(Provider(urlPattern: pattern, exceptions: exceptions, rules: rules))
        }
        return out
    }

    private static func compile(_ pattern: String) -> NSRegularExpression? {
        try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
    }

    private static func strings(_ value: Any?) -> [String] {
        (value as? [String]) ?? []
    }

    private static func matches(_ regex: NSRegularExpression, _ text: String) -> Bool {
        regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    /// Cleans `address`, a top-level page address. `host` is the URL's parsed host.
    public static func clean(_ address: String, host: String) -> Result {
        let unchanged = Result(url: nil, removed: [])
        let lower = address.lowercased()
        guard lower.hasPrefix("http://") || lower.hasPrefix("https://"), !isLocal(host) else { return unchanged }

        var beforeHash = address
        var fragment: String?
        if let hash = address.firstIndex(of: "#") {
            beforeHash = String(address[..<hash])
            fragment = String(address[address.index(after: hash)...])
        }
        guard let question = beforeHash.firstIndex(of: "?") else { return unchanged }
        let base = String(beforeHash[..<question])
        let query = String(beforeHash[beforeHash.index(after: question)...])

        // The path: everything after "scheme://host".
        let parts = base.lowercased().split(separator: "/", maxSplits: 3, omittingEmptySubsequences: false)
        let path = parts.count == 4 ? "/" + String(parts[3]) : ""
        if protectedPaths.contains(where: { path.contains($0) }) { return unchanged }

        let segments = query.components(separatedBy: "&")
        let names = segments.map { formDecode($0.components(separatedBy: "=").first ?? "") }
        for (segment, name) in zip(segments, names) where !segment.isEmpty && isProtected(name) {
            return unchanged
        }

        var keep = [Bool](repeating: true, count: segments.count)
        var removed: [String] = []
        for provider in providers {
            let urlRange = NSRange(address.startIndex..., in: address)
            guard provider.urlPattern.firstMatch(in: address, range: urlRange) != nil,
                  !provider.exceptions.contains(where: { matches($0, address) })
            else { continue }
            for (i, segment) in segments.enumerated() where keep[i] && !segment.isEmpty {
                if provider.rules.contains(where: { matches($0, names[i]) }) {
                    keep[i] = false
                    removed.append(names[i])
                }
            }
        }
        guard !removed.isEmpty else { return unchanged }

        let retained = zip(segments, keep).filter { $0.1 }.map { $0.0 }
        var out = base
        if !retained.isEmpty { out += "?" + retained.joined(separator: "&") }
        if let fragment { out += "#" + fragment }
        return Result(url: URL(string: out), removed: removed)
    }

    /// application/x-www-form-urlencoded name decoding, like URLSearchParams.
    static func formDecode(_ s: String) -> String {
        let b = Array(s.utf8)
        var out: [UInt8] = []
        var i = 0
        while i < b.count {
            switch b[i] {
            case UInt8(ascii: "+"):
                out.append(UInt8(ascii: " "))
            case UInt8(ascii: "%") where i + 2 < b.count:
                if let hi = hexValue(b[i + 1]), let lo = hexValue(b[i + 2]) {
                    out.append(hi << 4 | lo)
                    i += 3
                    continue
                }
                out.append(b[i])
            default:
                out.append(b[i])
            }
            i += 1
        }
        return String(decoding: out, as: UTF8.self)
    }

    private static func hexValue(_ c: UInt8) -> UInt8? {
        switch c {
        case UInt8(ascii: "0")...UInt8(ascii: "9"): return c - UInt8(ascii: "0")
        case UInt8(ascii: "a")...UInt8(ascii: "f"): return c - UInt8(ascii: "a") + 10
        case UInt8(ascii: "A")...UInt8(ascii: "F"): return c - UInt8(ascii: "A") + 10
        default: return nil
        }
    }

    static func isProtected(_ name: String) -> Bool {
        let n = name.lowercased()
        return protectedNames.contains(n) || protectedPrefixes.contains { n.hasPrefix($0) }
    }

    /// Localhost, private networks and link-local addresses are never cleaned.
    static func isLocal(_ host: String) -> Bool {
        let h = host.trimmingCharacters(in: CharacterSet(charactersIn: "[]")).lowercased()
        if h == "localhost" || h.hasSuffix(".localhost") || h.hasSuffix(".local") || h.hasSuffix(".internal") || h == "::1" {
            return true
        }
        let labels = h.split(separator: ".", omittingEmptySubsequences: false)
        let octets = labels.compactMap { UInt8($0) }
        if octets.count == 4 && labels.count == 4 {
            let (a, b) = (octets[0], octets[1])
            return a == 127 || a == 10 || a == 0 || (a == 192 && b == 168) || (a == 169 && b == 254) || (a == 172 && (16...31).contains(b))
        }
        return h.hasPrefix("fc") || h.hasPrefix("fd") || h.hasPrefix("fe80:")
    }
}
