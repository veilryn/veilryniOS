import Foundation

// Veilryn's filter-list parser. Written for Veilryn from uBlock Origin's
// documented filter syntax (github.com/gorhill/uBlock/wiki: "Static filter
// syntax", "Procedural cosmetic filters", "Resources library"); no code is
// taken from uBlock Origin. Pure Foundation, so it runs off the main thread.

// MARK: - Model

/// A uBO network filter, parsed.
struct NetworkFilter: Sendable, Hashable {
    enum Pattern: Sendable, Hashable {
        /// `||host^` or a hosts-file line: the whole hostname, nothing after.
        case hostname(String)
        /// An ABP-style pattern (`||`, `|`, `*`, `^`).
        case plain(String)
        /// `/regex/`
        case regex(String)
        /// `*` or empty: every URL (with options narrowing it down).
        case any
    }

    enum Party: Sendable, Hashable { case any, first, third }

    var isException = false
    var pattern: Pattern
    /// uBO resource types (`script`, `image`, `stylesheet`, `subdocument`,
    /// `xmlhttprequest`, ...). Empty means every type except the top document.
    var types: Set<String> = []
    /// True when the filter named `document`/`doc` (or only types negated with `~`).
    var party: Party = .any
    var includeDomains: [String] = []
    var excludeDomains: [String] = []
    var important = false
    var matchCase = false
    /// `redirect=` (blocks; WebKit can't substitute the resource).
    var redirect: String?
    /// Exception-only modifiers that switch off cosmetic filtering.
    var generichide = false
    var elemhide = false
    var specifichide = false
    /// `$removeparam=` (handled for page loads, not by content rules).
    var removeparam: String?
    /// `$to=`: request hostnames (with a `*` pattern).
    var toHosts: [String] = []
}

/// `hosts##selector` and friends.
struct CosmeticFilter: Sendable, Hashable {
    enum Kind: String, Sendable, Codable {
        /// Plain CSS selector: hide matching elements.
        case hide
        /// Procedural selector (`:has-text()`, `:upward()`, `:remove()`, `:style()`...).
        case procedural
        /// `##+js(...)`
        case scriptlet
        /// `##^` HTML filter (needs the raw response; approximated later).
        case html
    }

    var kind: Kind
    var isException: Bool
    var includeHosts: [String]
    var excludeHosts: [String]
    /// The selector, or the scriptlet call body for `.scriptlet`.
    var body: String
    /// From a list uBO trusts (its own, `ublock-*`): may use `trusted-*` scriptlets.
    var trusted = false
}

/// What came out of a set of lists.
struct ParsedFilters: Sendable {
    var network: [NetworkFilter] = []
    var cosmetic: [CosmeticFilter] = []
    /// Lines skipped because Veilryn can't apply them on iOS (by reason).
    var unsupported: [String: Int] = [:]
    var lineCount = 0

    mutating func skip(_ reason: String) {
        unsupported[reason, default: 0] += 1
    }
}

// MARK: - Preprocessor (`!#if`, `!#else`, `!#endif`, `!#include`)

enum FilterPreprocessor {
    /// The environment Veilryn presents to `!#if`. We emulate uBlock Origin
    /// (`ext_ublock`) inside WebKit on a phone (`env_safari`, `env_mobile`);
    /// lists use `env_safari` blocks for regexes rewritten for WebKit's
    /// content blockers.
    static let environment: [String: Bool] = [
        "ext_ublock": true, "ext_ubol": false, "ext_devbuild": false,
        "env_safari": true, "env_mobile": true,
        "env_chromium": false, "env_edge": false, "env_firefox": false, "env_opera": false, "env_mv3": false,
        "cap_html_filtering": false, "cap_user_stylesheet": true, "cap_ipaddress": false,
        "adguard": false, "adguard_app_windows": false, "adguard_app_mac": false, "adguard_app_android": false,
        "adguard_app_ios": false, "adguard_ext_safari": false, "adguard_ext_chromium": false,
        "adguard_ext_firefox": false, "adguard_ext_edge": false, "adguard_ext_opera": false,
        "false": false, "true": true,
    ]

    /// Lines that survive the `!#if` blocks. `!#include` lines are kept
    /// (the downloader resolves them before parsing).
    static func activeLines(_ text: String) -> [Substring] {
        var out: [Substring] = []
        // Stack of (this branch active, any enclosing inactive).
        var stack: [(active: Bool, parentActive: Bool)] = []
        var active = true
        text.enumerateLinesFast { line in
            if line.hasPrefix("!#") {
                if line.hasPrefix("!#if ") || line == "!#if" {
                    let cond = evaluate(line.dropFirst(4))
                    stack.append((cond, active))
                    active = active && cond
                    return
                }
                if line.hasPrefix("!#else") {
                    if let top = stack.popLast() {
                        stack.append((!top.active, top.parentActive))
                        active = top.parentActive && !top.active
                    }
                    return
                }
                if line.hasPrefix("!#endif") {
                    if let top = stack.popLast() { active = top.parentActive }
                    return
                }
            }
            if active { out.append(line) }
        }
        return out
    }

    /// Evaluates `!a && (b || !c)`. Unknown tokens are false, like uBO.
    static func evaluate<S: StringProtocol>(_ expression: S) -> Bool {
        var tokens: [String] = []
        var i = expression.startIndex
        while i < expression.endIndex {
            let c = expression[i]
            if c == " " || c == "\t" { i = expression.index(after: i); continue }
            if c == "(" || c == ")" || c == "!" {
                tokens.append(String(c)); i = expression.index(after: i); continue
            }
            if c == "&" || c == "|" {
                let next = expression.index(after: i)
                tokens.append(c == "&" ? "&&" : "||")
                i = next < expression.endIndex && expression[next] == c ? expression.index(after: next) : next
                continue
            }
            var j = i
            while j < expression.endIndex, !" \t()!&|".contains(expression[j]) { j = expression.index(after: j) }
            tokens.append(String(expression[i..<j]))
            i = j
        }
        var pos = 0
        func primary() -> Bool {
            guard pos < tokens.count else { return false }
            let t = tokens[pos]; pos += 1
            if t == "!" { return !primary() }
            if t == "(" { let v = or(); if pos < tokens.count, tokens[pos] == ")" { pos += 1 }; return v }
            return environment[t] ?? false
        }
        func and() -> Bool {
            var v = primary()
            while pos < tokens.count, tokens[pos] == "&&" { pos += 1; let r = primary(); v = v && r }
            return v
        }
        func or() -> Bool {
            var v = and()
            while pos < tokens.count, tokens[pos] == "||" { pos += 1; let r = and(); v = v || r }
            return v
        }
        return or()
    }
}

extension String {
    /// Line iteration over the whole text without bridging each line.
    func enumerateLinesFast(_ body: (Substring) -> Void) {
        var start = startIndex
        let end = endIndex
        var i = start
        while i < end {
            let c = self[i]
            if c == "\n" || c == "\r\n" || c == "\r" {
                body(self[start..<i].trimmingWhitespace)
                i = index(after: i)
                start = i
            } else {
                i = index(after: i)
            }
        }
        if start < end { body(self[start..<end].trimmingWhitespace) }
    }
}

extension Substring {
    var trimmingWhitespace: Substring {
        var s = self
        while let f = s.first, f == " " || f == "\t" { s = s.dropFirst() }
        while let l = s.last, l == " " || l == "\t" { s = s.dropLast() }
        return s
    }
}

// MARK: - Parser

enum FilterParser {
    /// Parses the active lines of every list into one set of filters,
    /// applying `$badfilter` and dropping duplicates.
    static func parse(lists: [(id: String, text: String)]) -> ParsedFilters {
        var result = ParsedFilters()
        var seen = Set<Substring>()
        var badfilters = Set<String>()
        var networkRaw: [(String, NetworkFilter)] = []

        for (id, text) in lists {
            // uBO trusts its own lists for trusted-* scriptlets.
            let trusted = id.hasPrefix("ublock-")
            for line in FilterPreprocessor.activeLines(text) {
                result.lineCount += 1
                guard !line.isEmpty, seen.insert(line).inserted else { continue }
                let first = line.first!
                if first == "!" || first == "[" { continue }  // comments, [Adblock Plus 2.0]
                if first == "#" && !line.hasPrefix("##") && !line.hasPrefix("#@#") && !line.hasPrefix("#?#")
                    && !line.hasPrefix("#$#") { continue }  // hosts-file comments

                if let cosmetic = parseCosmetic(line, into: &result) {
                    if var cosmetic {
                        cosmetic.trusted = trusted
                        result.cosmetic.append(cosmetic)
                    }
                    continue
                }
                if let hostsEntry = parseHostsLine(line) {
                    if let host = hostsEntry {
                        networkRaw.append((String(line), NetworkFilter(pattern: .hostname(host))))
                    }
                    continue
                }
                switch parseNetwork(line) {
                case .filter(let f, let isBadfilter):
                    if isBadfilter {
                        badfilters.insert(canonicalBadfilterTarget(line))
                    } else {
                        networkRaw.append((String(line), f))
                    }
                case .unsupported(let reason):
                    result.skip(reason)
                case .ignored:
                    break
                }
            }
        }
        for (raw, filter) in networkRaw where !badfilters.contains(raw) {
            result.network.append(filter)
        }
        return result
    }

    // MARK: Cosmetic

    private static let cosmeticSeparators = ["#@?#", "#@$#", "#@#", "#?#", "#$?#", "#$#", "#%#", "##"]

    /// Nil when the line isn't cosmetic. `.some(nil)` when it is but can't be used.
    static func parseCosmetic(_ line: Substring, into result: inout ParsedFilters) -> CosmeticFilter?? {
        guard let hashIndex = line.firstIndex(of: "#") else { return nil }
        let rest = line[hashIndex...]
        guard let sep = cosmeticSeparators.first(where: { rest.hasPrefix($0) }) else { return nil }
        // A network filter can contain "#" in its URL (e.g. "/#ad=").
        // Cosmetic separators are followed by something, and the host part
        // has no "/" unless it's a regex host.
        let hostPart = line[..<hashIndex]
        if hostPart.contains("/") && !hostPart.hasPrefix("/") { return nil }
        if hostPart.contains("$") || hostPart.hasPrefix("|") || hostPart.hasPrefix("@@") { return nil }
        var body = line[line.index(hashIndex, offsetBy: sep.count)...]
        guard !body.isEmpty else { return .some(nil) }

        if sep == "#%#" || sep == "#$?#" || sep == "#@$?#" {
            result.skip("AdGuard script or extended CSS rule")
            return .some(nil)
        }
        let isException = sep.contains("@")

        var includeHosts: [String] = []
        var excludeHosts: [String] = []
        for raw in hostPart.split(separator: ",") {
            var h = raw.trimmingWhitespace
            let negated = h.hasPrefix("~")
            if negated { h = h.dropFirst() }
            guard !h.isEmpty else { continue }
            if h.hasPrefix("/") {
                result.skip("Regular-expression hostname in cosmetic filter")
                return .some(nil)
            }
            let host = h.lowercased()
            guard host.allSatisfy({ $0.isASCII }) else {
                result.skip("Non-ASCII hostname")
                return .some(nil)
            }
            if negated { excludeHosts.append(host) } else { includeHosts.append(host) }
        }

        var kind: CosmeticFilter.Kind
        if body.hasPrefix("+js(") {
            kind = .scriptlet
            body = body.dropFirst(4)
            if body.hasSuffix(")") { body = body.dropLast() }
        } else if body.hasPrefix("^") {
            kind = .html
            body = body.dropFirst()
        } else if sep == "#$#" || sep == "#@$#" {
            // AdGuard CSS injection: "selector { declarations }" -> :style().
            guard let brace = body.firstIndex(of: "{"), body.hasSuffix("}") else {
                result.skip("Malformed CSS injection")
                return .some(nil)
            }
            let selector = body[..<brace].trimmingWhitespace
            let declarations = body[body.index(after: brace)..<body.index(before: body.endIndex)].trimmingWhitespace
            body = Substring("\(selector):style(\(declarations))")
            kind = .procedural
        } else {
            body = Substring(normalizedSelector(body))
            kind = isProcedural(body) ? .procedural : .hide
        }
        return .some(CosmeticFilter(kind: kind, isException: isException, includeHosts: includeHosts,
                                    excludeHosts: excludeHosts, body: String(body)))
    }

    /// ABP/AdGuard spellings of standard pseudo-classes.
    static func normalizedSelector(_ s: Substring) -> String {
        var t = String(s)
        if t.contains(":-abp-has(") { t = t.replacingOccurrences(of: ":-abp-has(", with: ":has(") }
        if t.contains(":-abp-contains(") { t = t.replacingOccurrences(of: ":-abp-contains(", with: ":has-text(") }
        if t.contains(":contains(") { t = t.replacingOccurrences(of: ":contains(", with: ":has-text(") }
        return t
    }

    /// uBO procedural operators: these need JavaScript, not a stylesheet.
    static let proceduralOperators = [
        ":has-text(", ":upward(", ":xpath(", ":matches-css(", ":matches-css-before(", ":matches-css-after(",
        ":matches-attr(", ":matches-path(", ":matches-prop(", ":min-text-length(", ":watch-attr(", ":others(",
        ":remove(", ":remove-attr(", ":remove-class(", ":style(", ":if(", ":if-not(", ":nth-ancestor(",
        ":shadow(", ":-abp-properties(",
    ]

    static func isProcedural<S: StringProtocol>(_ selector: S) -> Bool {
        guard selector.contains(":") else { return false }
        return proceduralOperators.contains { selector.contains($0) }
    }

    // MARK: Hosts files

    /// Nil when not a hosts-file line; `.some(nil)` for entries to ignore.
    static func parseHostsLine(_ line: Substring) -> String?? {
        var s = line
        if let hash = s.firstIndex(of: "#") { s = s[..<hash].trimmingWhitespace }
        let parts = s.split(whereSeparator: { $0 == " " || $0 == "\t" })
        let host: Substring
        if parts.count >= 2, ["0.0.0.0", "127.0.0.1", "::1", "::", "0"].contains(parts[0]) {
            host = parts[1]
        } else if parts.count == 1, looksLikeHostname(parts[0]) {
            host = parts[0]
        } else {
            return nil
        }
        let h = host.lowercased()
        if ["localhost", "localhost.localdomain", "local", "broadcasthost", "0.0.0.0", "ip6-localhost",
            "ip6-loopback"].contains(h) {
            return .some(nil)
        }
        return looksLikeHostname(Substring(h)) ? .some(h) : .some(nil)
    }

    static func looksLikeHostname(_ s: Substring) -> Bool {
        guard s.contains("."), !s.hasPrefix("."), !s.hasSuffix(".") else { return false }
        return s.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-" || $0 == "_") }
    }

    // MARK: Network

    enum NetworkResult {
        case filter(NetworkFilter, isBadfilter: Bool)
        case unsupported(String)
        case ignored
    }

    /// Types uBO knows, mapped to Veilryn's names (aliases folded in).
    static let typeAliases: [String: String] = [
        "script": "script", "image": "image", "stylesheet": "stylesheet", "css": "stylesheet",
        "font": "font", "media": "media", "object": "object", "object-subrequest": "object",
        "subdocument": "subdocument", "frame": "subdocument",
        "xmlhttprequest": "xmlhttprequest", "xhr": "xmlhttprequest",
        "websocket": "websocket", "ping": "ping", "beacon": "ping", "other": "other",
        "document": "document", "doc": "document", "popup": "popup", "popunder": "popup",
        "webrtc": "webrtc",
    ]

    static let allTypes: Set<String> = [
        "script", "image", "stylesheet", "font", "media", "object", "subdocument", "xmlhttprequest",
        "websocket", "ping", "other",
    ]

    static func parseNetwork(_ line: Substring) -> NetworkResult {
        var s = line
        var filter = NetworkFilter(pattern: .any)
        if s.hasPrefix("@@") {
            filter.isException = true
            s = s.dropFirst(2)
        }

        // Split pattern and options. Regex filters: options follow the closing "/".
        var patternPart = s
        var optionsPart: Substring = ""
        if s.hasPrefix("/"), let close = s.dropFirst().lastIndex(of: "/"),
           close > s.startIndex, s.index(after: close) == s.endIndex || s[s.index(after: close)] == "$" {
            patternPart = s[...close]
            let after = s.index(after: close)
            if after < s.endIndex { optionsPart = s[s.index(after: after)...] }
        } else if let dollar = s.lastIndex(of: "$") {
            let candidate = s[s.index(after: dollar)...]
            // "$" inside a URL is rare; real options start with a letter, "~" or "_".
            if let c = candidate.first, c.isLetter || c == "~" || c == "_" {
                patternPart = s[..<dollar]
                optionsPart = candidate
            }
        }

        var isBadfilter = false
        var negatedTypes = Set<String>()
        if !optionsPart.isEmpty {
            for rawOption in splitOptions(optionsPart) {
                var option = rawOption.trimmingWhitespace
                guard !option.isEmpty else { continue }
                let negated = option.hasPrefix("~")
                if negated { option = option.dropFirst() }
                var name = option
                var value: Substring?
                if let eq = option.firstIndex(of: "=") {
                    name = option[..<eq]
                    value = option[option.index(after: eq)...]
                }
                let key = name.lowercased()
                if let t = typeAliases[key] {
                    if t == "webrtc" { continue }  // no-op in uBO too
                    if negated { negatedTypes.insert(t) } else { filter.types.insert(t) }
                    continue
                }
                switch key {
                case "third-party", "3p":
                    filter.party = negated ? .first : .third
                case "first-party", "1p":
                    filter.party = negated ? .third : .first
                case "strict3p":
                    filter.party = .third
                case "strict1p":
                    filter.party = .first
                case "domain", "from":
                    guard let value else { return .unsupported("Malformed option") }
                    for d in value.split(separator: "|") {
                        let neg = d.hasPrefix("~")
                        let host = (neg ? d.dropFirst() : d).lowercased()
                        guard !host.isEmpty else { continue }
                        if host.hasPrefix("/") { return .unsupported("Regular-expression domain option") }
                        guard host.allSatisfy(\.isASCII) else { return .unsupported("Non-ASCII hostname") }
                        if neg { filter.excludeDomains.append(host) } else { filter.includeDomains.append(host) }
                    }
                case "to":
                    // Narrow by request hostname: only plain "*" patterns, rewritten as hostnames.
                    guard let value else { return .unsupported("Malformed option") }
                    let hosts = value.split(separator: "|").filter { !$0.hasPrefix("~") }.map { $0.lowercased() }
                    guard !hosts.isEmpty, patternPart.isEmpty || patternPart == "*",
                          hosts.allSatisfy({ $0.allSatisfy(\.isASCII) && !$0.hasPrefix("/") }) else {
                        return .unsupported("$to= with a pattern or negations only")
                    }
                    filter.toHosts = hosts
                case "all":
                    filter.types.formUnion(allTypes)
                    filter.types.insert("document")
                    filter.types.insert("popup")
                case "important":
                    filter.important = true
                case "badfilter":
                    isBadfilter = true
                case "match-case":
                    filter.matchCase = true
                case "redirect", "rewrite":
                    filter.redirect = value.map(String.init)
                case "redirect-rule":
                    // Only redirects requests that something else blocks; WebKit can't redirect.
                    return .unsupported("Redirect rule")
                case "empty", "mp4":
                    filter.redirect = key == "mp4" ? "noopmp4-1s" : "empty"
                    if key == "mp4" { filter.types.insert("media") }
                case "removeparam", "queryprune":
                    filter.removeparam = value.map(String.init) ?? ""
                case "generichide", "ghide":
                    filter.generichide = true
                case "elemhide", "ehide":
                    filter.elemhide = true
                case "specifichide", "shide":
                    filter.specifichide = true
                case "genericblock":
                    continue  // uBO doesn't support it either
                case "csp", "header", "permissions", "replace", "urltransform", "uritransform", "denyallow",
                     "method", "cname", "ipaddress", "inline-script", "inline-font", "reason", "urlskip":
                    return .unsupported("$\(key)")
                default:
                    return .unsupported("Unknown option")
                }
            }
        }

        if !negatedTypes.isEmpty {
            let base = filter.types.isEmpty ? allTypes : filter.types
            filter.types = base.subtracting(negatedTypes)
            if filter.types.isEmpty { return .ignored }
        }
        if filter.removeparam != nil { return .filter(filter, isBadfilter: isBadfilter) }

        let hasCosmeticException = filter.generichide || filter.elemhide || filter.specifichide
        if hasCosmeticException && !filter.isException { return .unsupported("Cosmetic modifier on a block filter") }

        // Pattern
        var p = patternPart
        if p.hasPrefix("/") && p.hasSuffix("/") && p.count > 2 {
            filter.pattern = .regex(String(p.dropFirst().dropLast()))
        } else {
            if p == "*" || p.isEmpty {
                filter.pattern = .any
            } else {
                // "||host^" alone, or "||host^|" / "||host|"
                if p.hasPrefix("||") {
                    var host = p.dropFirst(2)
                    if host.hasSuffix("^") { host = host.dropLast() } else if host.hasSuffix("^|") { host = host.dropLast(2) }
                    if !host.isEmpty, host.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-" || $0 == "_") }),
                       p.hasSuffix("^") || p.hasSuffix("^|") {
                        filter.pattern = .hostname(host.lowercased())
                        return .filter(filter, isBadfilter: isBadfilter)
                    }
                }
                // A bare hostname without anchors is a plain substring in uBO.
                while p.hasPrefix("*") && p.count > 1 && !p.hasPrefix("*^") { p = p.dropFirst() }
                guard p.allSatisfy(\.isASCII) else { return .unsupported("Non-ASCII pattern") }
                filter.pattern = .plain(String(p))
            }
        }
        if case .any = filter.pattern, filter.includeDomains.isEmpty, filter.types.isEmpty, !filter.isException,
           filter.party == .any, filter.toHosts.isEmpty {
            return .unsupported("Matches every request")
        }
        return .filter(filter, isBadfilter: isBadfilter)
    }

    /// Options are comma-separated, but regex values (removeparam=/a,b/) can contain commas.
    static func splitOptions(_ s: Substring) -> [Substring] {
        var out: [Substring] = []
        var start = s.startIndex
        var inRegex = false
        var i = s.startIndex
        while i < s.endIndex {
            let c = s[i]
            if c == "/" {
                let prev = i > s.startIndex ? s[s.index(before: i)] : ","
                if !inRegex && (prev == "=") { inRegex = true } else if inRegex && prev != "\\" { inRegex = false }
            } else if c == "," && !inRegex {
                out.append(s[start..<i])
                start = s.index(after: i)
            }
            i = s.index(after: i)
        }
        out.append(s[start..<s.endIndex])
        return out
    }

    /// The filter a `$badfilter` line cancels: the same line without "badfilter".
    static func canonicalBadfilterTarget(_ line: Substring) -> String {
        guard let dollar = line.lastIndex(of: "$") else { return String(line) }
        let options = splitOptions(line[line.index(after: dollar)...])
            .filter { $0.trimmingWhitespace.lowercased() != "badfilter" }
        let head = line[..<dollar]
        return options.isEmpty ? String(head) : head + "$" + options.joined(separator: ",")
    }
}
