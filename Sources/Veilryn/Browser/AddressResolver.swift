import Foundation

/// Search engines the address bar can use. Only DuckDuckGo for now;
/// add cases here when the engine becomes a setting.
enum SearchEngine: String, CaseIterable, Identifiable {
    case duckDuckGo

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .duckDuckGo: "DuckDuckGo"
        }
    }

    func searchURL(for query: String) -> URL? {
        switch self {
        case .duckDuckGo:
            return Self.url(base: "https://duckduckgo.com/", query: query)
        }
    }

    private static func url(base: String, query: String) -> URL? {
        // "+" "&" "=" "#" must be escaped, or "c++" would search for "c  ".
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "+&=#")
        guard let q = query.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
        return URL(string: base + "?q=" + q)
    }
}

/// Turns what the user typed into a URL to load: a web address if it
/// looks like one, otherwise a search.
enum AddressResolver {
    static func resolve(_ input: String, engine: SearchEngine) -> URL? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        return webAddress(text) ?? engine.searchURL(for: text)
    }

    /// Only http and https addresses are opened from the address bar.
    /// Anything else (javascript:, file:, data:, ...) becomes a search.
    static func webAddress(_ text: String) -> URL? {
        guard !text.contains(where: \.isWhitespace) else { return nil }

        let lower = text.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") {
            guard let url = URL(string: text), let host = url.host, !host.isEmpty else { return nil }
            return url
        }
        if text.contains("://") { return nil }

        // No scheme: treat as a site if the host part looks like one.
        // HTTPS by default.
        guard let url = URL(string: "https://" + text), let host = url.host else { return nil }
        return looksLikeHost(host) ? url : nil
    }

    static func looksLikeHost(_ host: String) -> Bool {
        let h = host.lowercased()
        if h == "localhost" { return true }
        if h.hasPrefix("[") || h.contains(":") { return true }  // IPv6 literal
        let labels = h.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2, labels.allSatisfy({ !$0.isEmpty }) else { return false }

        if labels.count == 4, labels.allSatisfy({ Int($0).map { (0...255).contains($0) } ?? false }) {
            return true  // IPv4
        }
        let validLabel: (Substring) -> Bool = { label in
            label.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" }
                && label.first != "-" && label.last != "-"
        }
        guard labels.allSatisfy(validLabel), let tld = labels.last else { return false }
        // Top-level domain: letters only (or punycode "xn--"), 2+ characters.
        return tld.count >= 2 && (tld.allSatisfy(\.isLetter) || tld.hasPrefix("xn--"))
    }
}
